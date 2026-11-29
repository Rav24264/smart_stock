"""Unified catalog migration, RLS, CAS, preserved quantities and alert pipeline."""
legacy_id=str(uuid.uuid4())
shared=dict(data,barcode='62800001',name='Legacy label',deleted=False)
user(f"select public.sync_expiry_entry('{store}','{legacy_id}','{uuid.uuid4()}',0,{json_arg(shared)});")
before=sql("select jsonb_build_object('sales',(select jsonb_agg(to_jsonb(s) order by id) from public.sales s),'batches',(select jsonb_agg(to_jsonb(b)-array['expiry_revision','expiry_hidden'] order by id) from public.inventory_batches b))").stdout.strip()
legacy=sql(f"select to_jsonb(e.*) from public.expiry_entries e where id='{legacy_id}'").stdout.strip()
sql((root/'deployment/supabase/UPGRADE_TO_1_4.sql').read_text(encoding='utf-8'))
after=sql("select jsonb_build_object('sales',(select jsonb_agg(to_jsonb(s) order by id) from public.sales s),'batches',(select jsonb_agg(to_jsonb(b)-array['expiry_revision','expiry_hidden'] order by id) from public.inventory_batches b))").stdout.strip()
assert before==after
passed.append('unified migration preserves all sales and original batch columns')
assert json.loads(sql(f"select legacy_snapshot-array['product_id','legacy_snapshot'] from public.expiry_entries where id='{legacy_id}'").stdout)==json.loads(legacy)
passed.append('legacy full metadata retained losslessly in migration snapshot')
check('same barcode automatically linked to original product',f"(select product_id='{product}' from public.expiry_entries where id='{legacy_id}') and (select count(*)=1 from public.products where store_id='{store}' and barcode='62800001')")
user(f"select public.sync_catalog_entry('{store}','{legacy_id}','{uuid.uuid4()}',1,{json_arg(shared)});",ok=False)
check('one product projects both batch types',f"exists(select 1 from public.catalog_expiry_entries where product_id='{product}' and origin='stock') and exists(select 1 from public.catalog_expiry_entries where product_id='{product}' and origin='expiry')")
for view in ['catalog_expiry_entries','catalog_product_index']:
    assert user(f"select count(*) from public.{view} where store_id='{store}'",identity=outsider).stdout.strip().splitlines()[-1]=='0'
    assert user(f"select count(*) from public.{view}",identity=expiry_staff).stdout.strip().splitlines()[-1]=='0'
passed.append('security invoker views protect tenant rows and disabled staff')
check('unified RPC closed to anonymous role',"not has_function_privilege('anon','public.sync_catalog_entry(uuid,uuid,uuid,bigint,jsonb)','EXECUTE')")
original=json.loads(user(f"select to_jsonb(v) from public.catalog_expiry_entries v where id='{new_batch}'").stdout.strip().splitlines()[-1])
edit=dict(original,notes='Unified metadata edit',name='Shared canonical name')
old_sibling=sql(f"select version from public.expiry_entries where id='{legacy_id}'").stdout.strip()
op=str(uuid.uuid4())
cmd=f"select public.sync_catalog_entry('{store}','{new_batch}','{op}',{original['version']},{json_arg(edit)});"
result=user(cmd).stdout.strip().splitlines()[-1]
assert user(cmd).stdout.strip().splitlines()[-1]==result
check('stock metadata edits preserve quantity and receipts',f"(select remaining_quantity=2 and received_quantity=2 and notes='Unified metadata edit' from public.inventory_batches where id='{new_batch}')")
check('canonical metadata propagates to every batch source',f"not exists(select 1 from public.catalog_expiry_entries where product_id='{product}' and name<>'Shared canonical name')")
user(f"select public.sync_catalog_entry('{store}','{legacy_id}','{uuid.uuid4()}',{old_sibling},{json_arg(shared)});",ok=False)
passed.append('shared product edit rejects stale sibling batch overwrite')
updated=json.loads(result)
user(f"select public.sync_catalog_entry('{store}','{new_batch}','{uuid.uuid4()}',{updated['version']},{json_arg(dict(edit,barcode='move-other'))});",ok=False)
passed.append('batch editor cannot move stock to another barcode')
new_id=str(uuid.uuid4());old_price=sql(f"select selling_price from public.products where id='{product}'").stdout.strip()
new_data=dict(shared,name='Stale add label',origin='expiry',expiration_date='2026-11-24')
user(f"select public.sync_catalog_entry('{store}','{new_id}','{uuid.uuid4()}',0,{json_arg(new_data)});")
check('new expiry batch reuses canonical product without overwriting name',f"(select product_id='{product}' from public.expiry_entries where id='{new_id}') and (select name='Shared canonical name' and selling_price={old_price} from public.products where id='{product}')")
new_product_id=str(uuid.uuid4());new_product_data=dict(new_data,barcode='UNIFIED-NEW',name='New product')
user(f"select public.sync_catalog_entry('{store}','{new_product_id}','{uuid.uuid4()}',0,{json_arg(new_product_data)});")
check('new simple product visible in original catalog',f"exists(select 1 from public.products where store_id='{store}' and barcode='UNIFIED-NEW' and expiry_only)")
user(f"select public.sync_catalog_entry('{other_store}','{new_id}','{uuid.uuid4()}',1,{json_arg(new_data)});",identity=outsider,ok=False)
passed.append('cross store unified write denied')
# Older in-flight 1.3 operations keep their exact cached response.
assert user(staff_command,identity=expiry_staff,ok=False).returncode!=0
user(f"select public.sync_expiry_entry('{store}','{legacy_id}','{uuid.uuid4()}',999,{json_arg(shared)});",ok=False)
passed.append('legacy RPC uses same conflict protection after upgrade')
user("select public.register_device('local-unified-notification-token-only');select public.set_push_preference(true);")
sql(f"update public.expiry_entries set expiration_date=public.store_today(store_id) where id='{new_id}';select public.enqueue_expiration_alerts();")
check('new simple batches enter existing cloud alert pipeline',f"exists(select 1 from public.expiration_alerts where expiry_entry_id='{new_id}' and batch_id is null and stage=0)")
check('new simple batch produces real delivery queue rows locally',f"exists(select 1 from public.notification_deliveries d join public.expiration_alerts a on a.id=d.alert_id where a.expiry_entry_id='{new_id}' and d.status='pending')")
check('stock cloud alerts still supported',"exists(select 1 from public.expiration_alerts where batch_id is not null and expiry_entry_id is null)")
sql(f"update public.expiry_entries set deleted=true where id='{new_id}';select public.claim_deliveries(100);")
check('archived unified batches cannot deliver pending alerts',f"not exists(select 1 from public.notification_deliveries d join public.expiration_alerts a on a.id=d.alert_id where a.expiry_entry_id='{new_id}' and d.status='sending')")
# Same one-file manual upgrade works when 12 was never applied.
sql((root/'deployment/supabase/UPGRADE_TO_1_4.sql').read_text(encoding='utf-8'),db=pre_expiry_database)
assert sql("select to_regclass('public.catalog_expiry_entries') is not null",db=pre_expiry_database).stdout.strip()=='t'
passed.append('one-file manual upgrade works from version 11 without version 12')
sql((root/'deployment/supabase/UPGRADE_TO_1_4.sql').read_text(encoding='utf-8'),ok=False)
passed.append('accidental repeated manual update rejects atomically')
