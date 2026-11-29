"""Actual calendar countdown and immutable delivery identity for detailed notifications."""
pre_store_details_database=database+'_upgrade18'
sql('create database '+pre_store_details_database+' template '+database,db='postgres')
pre_details=sql("select jsonb_agg(to_jsonb(d) order by id) from public.notification_deliveries d").stdout
sql((root/'deployment/supabase/UPGRADE_TO_1_8_1.sql').read_text(encoding='utf-8'))
assert json.loads(pre_details)==json.loads(sql("select jsonb_agg(to_jsonb(d) order by id) from public.notification_deliveries d").stdout)
passed.append('detailed notification upgrade preserves delivery IDs status attempts and sent history')
for days,phrase in [(5,'متبقٍ 5 أيام على انتهاء الصلاحية.'),(1,'متبقٍ يوم واحد على انتهاء الصلاحية.'),(2,'تنتهي الصلاحية بعد يومين.'),(0,'تنتهي الصلاحية اليوم.'),(-1,'انتهت الصلاحية منذ يوم واحد.'),(-2,'انتهت الصلاحية منذ يومين.'),(-5,'انتهت الصلاحية منذ 5 أيام.'),(11,'متبقٍ 11 يومًا على انتهاء الصلاحية.')]:
 message=json.loads(sql(f"select public.expiry_notification_message('حليب','2026-11-26'::date+{days},'2026-11-26'::date)").stdout)
 assert message['remaining_days']==days and message['summary']==phrase and 'حليب' in message['title'] and 'المنتج: حليب' in message['body']
passed.append('cloud wording covers five days single dual today expired and larger counts')
old=json.loads(sql("select public.expiry_notification_message('حليب','2026-12-01','2026-11-26')").stdout)
new=json.loads(sql("select public.expiry_notification_message('حليب','2026-12-01','2026-11-27')").stdout)
assert old['remaining_days']==5 and new['remaining_days']==4 and '2026/12/01' in new['body']
passed.append('delayed send wording uses actual store day rather than original threshold')
# Five days remaining must never be described as seven because the stage is seven.
detail_id=str(uuid.uuid4());detail_data=dict(notify_data,barcode='DETAIL-FIVE-DAYS',name='Milk detailed alert',expiration_date=sql(f"select public.store_today('{store}')+5").stdout.strip())
user(f"select public.sync_catalog_entry('{store}','{detail_id}','{uuid.uuid4()}',0,{json_arg(detail_data)});")
sql('select public.enqueue_expiration_alerts();')
alert=sql(f"select id from public.expiration_alerts where expiry_entry_id='{detail_id}' and stage=7").stdout.strip()
check('stored cloud notification includes actual five days product and date',f"(select body like 'متبقٍ 5 أيام%' and body like '%المنتج: Milk detailed alert%' and title like '%Milk detailed alert%' from public.expiration_alerts where id='{alert}')")
# The final claim is freshly formatted even if stored text is stale or malformed.
sql(f"update public.expiration_alerts set body='Old cached text' where id='{alert}';")
jobs=json.loads(sql("select coalesce(jsonb_agg(to_jsonb(x)),'[]') from public.claim_deliveries(100)x").stdout)
matching=[j for j in jobs if j['alert_id']==alert];assert matching and all(j['body'].startswith('متبقٍ 5 أيام') for j in matching)
passed.append('claim formats current countdown instead of forwarding stale stored body')
for job in matching:sql(f"select public.finish_delivery('{job['delivery_id']}',{job['attempt']},true,null,false);")
count_before=sql(f"select jsonb_agg(to_jsonb(d) order by id) from public.notification_deliveries d where alert_id='{alert}'").stdout
sql('select public.enqueue_expiration_alerts();')
assert json.loads(count_before)==json.loads(sql(f"select jsonb_agg(to_jsonb(d) order by id) from public.notification_deliveries d where alert_id='{alert}'").stdout)
passed.append('format refresh does not resend or reset delivered notification attempts')
check('message formatter does not expose another public RPC',"not has_function_privilege('anon','public.expiry_notification_message(text,date,date)','EXECUTE') and not has_function_privilege('authenticated','public.expiry_notification_message(text,date,date)','EXECUTE')")
sql((root/'deployment/supabase/UPGRADE_TO_1_8_1.sql').read_text(encoding='utf-8'),ok=False)
passed.append('detailed notification upgrade rejects accidental repetition')
# Also exercise the complete one-file path from the current user's prior confirmed 1.7.
sql((root/'deployment/supabase/UPGRADE_TO_1_7.sql').read_text(encoding='utf-8'),db=pre_currency_database)
sql((root/'deployment/supabase/UPGRADE_TO_1_8_1.sql').read_text(encoding='utf-8'),db=pre_currency_database)
assert sql("select to_regclass('public.notification_dispatch_state') is not null and to_regprocedure('public.expiry_notification_message(text,date,date)') is not null",db=pre_currency_database).stdout.strip()=='t'
passed.append('one-file detailed upgrade works directly from 1.7 without replaying earlier migrations')

# Validate the exact read-only handoff query against the local compatibility schema.
sql("alter table cron.job add column active boolean not null default true;")
readiness=json.loads(sql((root/'deployment/supabase/DELIVERY_READINESS.sql').read_text(encoding='utf-8')).stdout)
assert readiness['active_minute_job_count']==1 and readiness['detailed_notifications_ready'] and readiness['sales_rpc_ready'] and readiness['void_sale_ready'] and readiness['deletion_rpc_ready'] and readiness['yemeni_currency_only'] and readiness['app_tables_with_rls'] and readiness['anonymous_sale_execute_blocked'] and readiness['anonymous_notification_execute_blocked']
assert readiness['five_day_wording_preview']['remaining_days']==5
passed.append('read-only customer handoff query verifies readiness without changing application data')
