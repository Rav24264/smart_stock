"""Stock alert boundaries and lifecycle on disposable local PostgreSQL."""
pre_stock_sales=sql('select jsonb_agg(to_jsonb(s) order by id) from public.sales s').stdout
sql((root/'deployment/supabase/UPGRADE_TO_1_10.sql').read_text(encoding='utf-8'))
assert pre_stock_sales==sql('select jsonb_agg(to_jsonb(s) order by id) from public.sales s').stdout
passed.append('stock notification upgrade preserves every historical sale')
sql((root/'deployment/supabase/UPGRADE_TO_1_10.sql').read_text(encoding='utf-8'),ok=False)
passed.append('repeated stock notification migration rolls back safely')
sql((root/'deployment/supabase/UPGRADE_TO_1_10.sql').read_text(encoding='utf-8'),db=pre_stock_database)
assert sql("select to_regclass('public.store_purge_jobs') is not null and to_regprocedure('public.claim_notification_deliveries(integer)') is not null",db=pre_stock_database).stdout.strip()=='t'
passed.append('single stock upgrade installs missing 1.9 safely on existing 1.8 database')
t=sql("insert into public.stores(name) values('Stock alerts test') returning id;").stdout.splitlines()[0]
u=str(uuid.uuid4())
sql(f"insert into auth.users values('{u}','stock@local.test');insert into public.profiles(id,full_name,email) values('{u}','Stock Owner','stock@local.test');insert into public.store_memberships(store_id,user_id,role) values('{t}','{u}','owner');insert into public.store_settings(store_id) values('{t}');insert into public.device_tokens(user_id,token) values('{u}','local-stock-token-only-12345');")
p=last_value(user(f"select public.save_product_v3('{t}',null,{json_arg({'name':'Milk stock','barcode':'STOCK-TEST','selling_price':'100','selling_currency':'YER','confirm_price':True,'minimum_stock':5})});",identity=u))
check('new product without received inventory does not emit a false out of stock alert',f"not exists(select 1 from public.expiration_alerts where product_id='{p}')")
b=last_value(user(f"select public.add_batch('{t}','{p}',10,public.store_today('{t}')+60,null);",identity=u))
check('healthy stock above threshold has no shortage event',f"not exists(select 1 from public.expiration_alerts where product_id='{p}')")
sale_key=str(uuid.uuid4());items=[{'product_id':p,'quantity':5}]
cmd=f"select public.submit_sale_v2('{t}','{sale_key}',{json_arg(items)},'YER');"
sale_id=last_value(user(cmd,identity=u))
event=sql(f"select id from public.expiration_alerts where product_id='{p}' and kind='low_stock' and resolved_at is null;").stdout.strip()
assert event
check('sale to exactly five creates detailed low stock event in the same transaction',f"exists(select 1 from public.expiration_alerts where id='{event}' and title like '%Milk stock%' and body like '%5 وحدة%' and body like '%5 وحدات%')")
assert last_value(user(cmd,identity=u))==sale_id
sql('select public.enqueue_expiration_alerts();select public.enqueue_expiration_alerts();')
check('sale replay and minute polling deduplicate stock delivery',f"(select count(*)=1 from public.expiration_alerts where product_id='{p}' and kind='low_stock') and (select count(*)=1 from public.notification_deliveries where alert_id='{event}')")
jobs=[json.loads(x) for x in sql('select row_to_json(j) from public.claim_notification_deliveries(100) j;').stdout.splitlines() if x.startswith('{')]
mine=[j for j in jobs if j['alert_id']==event];assert len(mine)==1 and mine[0]['kind']=='low_stock' and '5 وحدة' in mine[0]['body']
sql(f"select public.finish_delivery('{mine[0]['delivery_id']}',{mine[0]['attempt']},true,null,false);")
passed.append('typed delivery claim includes actual stock kind and current remaining quantity')
user(f"select public.submit_sale_v2('{t}','{uuid.uuid4()}',{json_arg([{'product_id':p,'quantity':1}])},'YER');",identity=u)
sql('select public.enqueue_expiration_alerts();')
check('falling further within same shortage updates text without resending',f"(select count(*)=1 from public.expiration_alerts where product_id='{p}') and (select body like '%4 وحدة%' from public.expiration_alerts where id='{event}') and (select status='sent' from public.notification_deliveries where alert_id='{event}')")
user(f"select public.submit_sale_v2('{t}','{uuid.uuid4()}',{json_arg([{'product_id':p,'quantity':4}])},'YER');",identity=u)
out=sql(f"select id from public.expiration_alerts where product_id='{p}' and kind='out_of_stock' and resolved_at is null;").stdout.strip()
assert out
check('zero stock closes low event and opens a separate out of stock event',f"(select resolved_at is not null from public.expiration_alerts where id='{event}') and (select body like '%0 وحدة%' from public.expiration_alerts where id='{out}')")
sql('select public.enqueue_expiration_alerts();')
user(f"select public.add_batch('{t}','{p}',8,public.store_today('{t}')+60,null);",identity=u)
sql('select public.enqueue_expiration_alerts();select * from public.claim_notification_deliveries(100);')
check('replenishment resolves shortage and cancels unsent stale push',f"not exists(select 1 from public.expiration_alerts where product_id='{p}' and resolved_at is null) and not exists(select 1 from public.notification_deliveries where alert_id='{out}' and status in ('pending','sending','failed'))")
user(f"select public.submit_sale_v2('{t}','{uuid.uuid4()}',{json_arg([{'product_id':p,'quantity':3}])},'YER');",identity=u)
check('new shortage after replenishment gets a fresh notification identity',f"(select count(*)=2 from public.expiration_alerts where product_id='{p}' and kind='low_stock')")
user(f"select public.set_push_preference(false);",identity=u)
sql('select public.enqueue_expiration_alerts();select * from public.claim_notification_deliveries(100);')
check('stock notifications respect user push opt out',f"not exists(select 1 from public.notification_deliveries d join public.expiration_alerts a on a.id=d.alert_id where a.product_id='{p}' and d.status in ('pending','sending','failed'))")
check('stock alerts are inaccessible to another store owner',f"not exists(select 1 from public.expiration_alerts where store_id='{t}')",identity=owner)
for signature in ['refresh_stock_alert(uuid,uuid)','claim_notification_deliveries(integer)','stock_notification_message(text,bigint,integer)']:
 check('stock worker helpers reject anonymous and authenticated execution',f"not has_function_privilege('authenticated','public.{signature}','EXECUTE') and not has_function_privilege('anon','public.{signature}','EXECUTE')")
# Existing sale idempotency/quantity contracts remain unchanged at threshold transitions.
q=sql(f"select remaining_quantity from public.inventory_batches where product_id='{p}' order by created_at").stdout.strip().splitlines()
assert sorted(map(int,q))==[0,5]
passed.append('stock alerts never mutate sold quantities or receipts')
p2=last_value(user(f"select public.save_product_v3('{t}',null,{json_arg({'name':'Zero threshold','barcode':'ZERO-LIMIT','selling_price':'100','selling_currency':'YER','confirm_price':True,'minimum_stock':0})});",identity=u))
user(f"select public.add_batch('{t}','{p2}',2,public.store_today('{t}')+60,null);",identity=u)
sql(f"insert into public.inventory_batches(store_id,product_id,expiration_date,received_quantity,remaining_quantity,created_by) values('{t}','{p2}',public.store_today('{t}')-1,9,9,'{u}');")
check('expired inventory excluded from sellable stock total',f"(select quantity=2 from public.current_stock_levels where id='{p2}')")
user(f"select public.submit_sale_v2('{t}','{uuid.uuid4()}',{json_arg([{'product_id':p2,'quantity':2}])},'YER');",identity=u)
check('threshold zero still emits out of stock and never sells expired units',f"exists(select 1 from public.expiration_alerts where product_id='{p2}' and kind='out_of_stock' and resolved_at is null) and (select sum(remaining_quantity)=9 from public.inventory_batches where product_id='{p2}')")
before_alerts=sql(f"select jsonb_agg(to_jsonb(a) order by id) from public.expiration_alerts a where product_id='{p}'").stdout
user(f"select public.submit_sale_v2('{t}','{uuid.uuid4()}',{json_arg([{'product_id':p,'quantity':1},{'product_id':p2,'quantity':1}])},'YER');",identity=u,ok=False)
assert before_alerts==sql(f"select jsonb_agg(to_jsonb(a) order by id) from public.expiration_alerts a where product_id='{p}'").stdout
check('failed mixed basket rolls back stock and alert state together',f"(select quantity=5 from public.current_stock_levels where id='{p}')")
sql(f"update public.products set minimum_stock=0 where id='{p}';")
check('lowering threshold resolves an obsolete shortage event',f"not exists(select 1 from public.expiration_alerts where product_id='{p}' and resolved_at is null)")
sql(f"update public.products set minimum_stock=5 where id='{p}';")
with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
 list(pool.map(lambda _:sql('select public.enqueue_expiration_alerts();'),range(2)))
check('concurrent worker polls keep exactly one active event and unique device deliveries',f"(select count(*)=1 from public.expiration_alerts where product_id='{p}' and resolved_at is null) and not exists(select 1 from public.notification_deliveries group by alert_id,device_id having count(*)>1)")
user(f"select public.set_record_deleted('{t}','product','{p}',true,'');",identity=u)
check('archiving product resolves current shortage',f"not exists(select 1 from public.expiration_alerts where product_id='{p}' and resolved_at is null)")
# Permanent store purge still includes stock events and their new product FK.
job=last_value(admin_user(f"select public.begin_store_purge('{t}','Stock alerts test');"))
lease=json.loads(last_value(service(f"select public.claim_store_purge('{job}','{admin}');")))['lease']
service_rpc('advance_store_purge_storage',job,lease,',0')
service_rpc('purge_store_database',job,lease)
check('permanent tenant purge deletes both alert categories without FK failures',f"not exists(select 1 from public.expiration_alerts where store_id='{t}') and not exists(select 1 from public.products where store_id='{t}')")
