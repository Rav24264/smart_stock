"""Executed by test_database.py against its disposable local database only."""
prior_sales=sql('select count(*) from public.sales').stdout.strip()
prior_batches=int(sql('select count(*) from public.inventory_batches').stdout.strip())
sql('BEGIN;\n'+(root/'deployment/supabase/sql/12_expiry_workspace.sql').read_text(encoding='utf-8')+'\nCOMMIT;')
check('expiry upgrade preserves stock and sale history',f"(select count(*)={prior_batches} from public.inventory_batches) and (select count(*)={prior_sales} from public.sales)")
check('new tenant tables have RLS',"(select count(*)=23 and bool_and(relrowsecurity) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r')")

def json_arg(data):
    return "'"+json.dumps(data,ensure_ascii=False).replace("'","''")+"'::jsonb"

details={'barcode':'62800001','name':'Milk','selling_price':'4.25','minimum_stock':5,'details':{'ingredients':'حليب طبيعي','allergens':'الحليب'}}
user(f"select public.save_product_v2('{store}','{product}',{json_arg(details)});")
check('product contents persist through secure wrapper',f"(select details->>'allergens'='الحليب' from public.products where id='{product}')")
bad=dict(details,details={'unexpected':'not allowed'})
user(f"select public.save_product_v2('{store}','{product}',{json_arg(bad)});",ok=False)
passed.append('unknown product detail keys reject')
user(f"select public.add_batch_v2('{store}','{product}',2,current_date+30,null,current_date+31,'notes');",ok=False)
check('invalid production date rolls back stock',f"(select count(*)={prior_batches} from public.inventory_batches)")
new_batch=user(f"select public.add_batch_v2('{store}','{product}',2,current_date+30,'B-12',current_date,'مراجعة العبوة');").stdout.strip().splitlines()[-1]
check('production notes and inventory receipt committed together',f"exists(select 1 from public.inventory_batches where id='{new_batch}' and production_date=current_date and notes='مراجعة العبوة' and remaining_quantity=2) and exists(select 1 from public.inventory_movements where batch_id='{new_batch}' and quantity=2 and kind='received')")

eid=str(uuid.uuid4());operation=str(uuid.uuid4())
data={'barcode':'628-EXP','name':'متابعة الحليب','expiration_date':'2027-01-01','production_date':'2026-11-01','notes':'سجل دون كمية','details':{'storage':'مبرد'},'deleted':False}
command=f"select public.sync_expiry_entry('{store}','{eid}','{operation}',0,{json_arg(data)});"
first=user(command).stdout.strip().splitlines()[-1]
second=user(command).stdout.strip().splitlines()[-1]
assert first==second
check('sync retries idempotent with one audited operation',f"(select version=1 from public.expiry_entries where id='{eid}') and (select count(*)=1 from public.expiry_operations where operation='{operation}') and (select count(*)=1 from public.audit_logs where action='expiry.sync' and entity_id='{eid}')")
assert user('select count(*) from public.expiry_entries;',identity=outsider).stdout.strip().splitlines()[-1]=='0'
passed.append('expiry RLS prevents cross-store reads')
user(f"select public.sync_expiry_entry('{other_store}','{eid}','{uuid.uuid4()}',1,{json_arg(data)});",identity=outsider,ok=False)
passed.append('record UUID cannot move across stores')
user(f"select public.sync_expiry_entry('{store}','{eid}','{uuid.uuid4()}',0,{json_arg(data)});",ok=False)
check('stale version rejects without overwriting',f"(select version=1 from public.expiry_entries where id='{eid}')")
user(f"select public.sync_expiry_entry('{store}','{uuid.uuid4()}','{operation}',0,{json_arg(data)});",ok=False)
passed.append('operation key cannot be reused for another record')
user("delete from public.expiry_entries;",ok=False)
user("select * from public.expiry_operations;",ok=False)
passed.append('direct expiry writes and operation-log access denied')
data['deleted']=True
user(f"select public.sync_expiry_entry('{store}','{eid}','{uuid.uuid4()}',1,{json_arg(data)});")
check('archival is versioned tombstone',f"(select deleted and version=2 from public.expiry_entries where id='{eid}')")
check('expiry archival leaves sales untouched',f"(select count(*)={prior_sales} from public.sales)")

expiry_staff='00000000-0000-4000-8000-000000000100'
sql(f"insert into auth.users values('{expiry_staff}','expiry-staff@example.test'); insert into public.profiles(id,full_name,email) values('{expiry_staff}','Expiry Staff','expiry-staff@example.test');")
staff_member=sql(f"insert into public.store_memberships(store_id,user_id,role) values('{store}','{expiry_staff}','employee') returning id").stdout.strip().splitlines()[0]
sql(f"insert into public.member_permissions values('{staff_member}','products.view'),('{staff_member}','batches.add')")
staff_id=str(uuid.uuid4());staff_op=str(uuid.uuid4());data['deleted']=False
staff_command=f"select public.sync_expiry_entry('{store}','{staff_id}','{staff_op}',0,{json_arg(data)});"
user(staff_command,identity=expiry_staff);user(staff_command,identity=expiry_staff)
passed.append('batch-only staff can create and retry same operation')
user(f"select public.sync_expiry_entry('{store}','{staff_id}','{uuid.uuid4()}',1,{json_arg(data)});",identity=expiry_staff,ok=False)
passed.append('staff without edit permission cannot overwrite records')
sql(f"update public.store_memberships set active=false where id='{staff_member}'")
user(staff_command,identity=expiry_staff,ok=False)
user(f"select public.check_expiry_access('{store}');",identity=expiry_staff,ok=False)
passed.append('disabled staff cannot replay or pull even an empty queue')
check('new sync RPC not executable by anon',"not has_function_privilege('anon','public.sync_expiry_entry(uuid,uuid,uuid,bigint,jsonb)','EXECUTE')")
