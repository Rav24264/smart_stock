"""System controls and tenant isolation on disposable local PostgreSQL only."""
import time
before_upgrade=sql("select jsonb_agg(to_jsonb(s) order by id) from public.sales s").stdout
sql((root/'deployment/supabase/UPGRADE_TO_1_9.sql').read_text(encoding='utf-8'))
assert before_upgrade==sql("select jsonb_agg(to_jsonb(s) order by id) from public.sales s").stdout
passed.append('additive store control upgrade installs after existing sales and notifications')
check('existing stores active without changing historical prices or quantities',"(select bool_and(lifecycle='active') from public.stores)")
sql((root/'deployment/supabase/UPGRADE_TO_1_9.sql').read_text(encoding='utf-8'),ok=False)
passed.append('repeated store upgrade rejects without partial installation')
sql((root/'deployment/supabase/UPGRADE_TO_1_9.sql').read_text(encoding='utf-8'),db=pre_store_details_database)
assert sql("select to_regprocedure('public.expiry_notification_message(text,date,date)') is not null and to_regclass('public.store_purge_jobs') is not null",db=pre_store_details_database).stdout.strip()=='t'
passed.append('single store upgrade supports 1.8 without requiring separate 1.8.1 replay')

def last_value(result):
    return result.stdout.strip().splitlines()[-1]

def admin_user(command,ok=True):
    return user(command,identity=admin,ok=ok)

def service(command,ok=True):
    return sql('set role service_role; '+command,ok=ok)

def service_rpc(name,job,lease,extra='',ok=True):
    return service(f"select public.{name}('{job}','{admin}','{lease}'{extra});",ok=ok)

identities={k:str(uuid.uuid4()) for k in ['owner_a','owner_b','employee_a','employee_b','shared','former_a','fk_protected']}
for label,identity in identities.items():
    sql(f"insert into auth.users values('{identity}','{label}@isolation.test');insert into public.profiles(id,full_name,email) values('{identity}','{label} name','{label}@isolation.test');")
a_owner=identities['owner_a'];b_owner=identities['owner_b']
tenant_a=sql("insert into public.stores(name) values('Store A DELETE') returning id;").stdout.strip().splitlines()[0]
tenant_b=sql("insert into public.stores(name) values('Store B KEEP') returning id;").stdout.strip().splitlines()[0]
sql(f"insert into public.store_settings(store_id) values('{tenant_a}'),('{tenant_b}');insert into public.store_memberships(store_id,user_id,role) values('{tenant_a}','{a_owner}','owner'),('{tenant_b}','{b_owner}','owner'),('{tenant_a}','{admin}','employee');")
members={}
for tenant,label in [(tenant_a,'employee_a'),(tenant_b,'employee_b'),(tenant_a,'shared'),(tenant_b,'shared'),(tenant_a,'fk_protected')]:
    identity=identities[label];actor=a_owner if tenant==tenant_a else b_owner
    members[(tenant,label)]=sql(f"select public.attach_employee('{actor}','{tenant}','{identity}','{label} name','{label}@isolation.test',array['products.view','sales.create','sales.view','alerts.view']);").stdout.strip()

products_by_store={};batches_by_store={};sales_by_store={}
for tenant,actor in [(tenant_a,a_owner),(tenant_b,b_owner)]:
    p=last_value(user(f"select public.save_product_v3('{tenant}',null,{json_arg({'barcode':'SAME-BARCODE','name':'Tenant product','selling_price':'1200','selling_currency':'YER','confirm_price':True,'minimum_stock':3})});",identity=actor))
    batch=last_value(user(f"select public.add_batch('{tenant}','{p}',20,public.store_today('{tenant}')+2,null);",identity=actor))
    receipt=last_value(user(f"select public.submit_sale_v2('{tenant}','{uuid.uuid4()}',{json_arg([{'product_id':p,'quantity':2}])},'YER');",identity=actor))
    products_by_store[tenant]=p;batches_by_store[tenant]=batch;sales_by_store[tenant]=receipt
    entry=str(uuid.uuid4())
    payload={'barcode':'TRACKED-ONLY','name':'Tracking only','expiration_date':sql(f"select public.store_today('{tenant}')+5").stdout.strip(),'details':{},'notes':'Tenant private note'}
    user(f"select public.sync_catalog_entry('{tenant}','{entry}','{uuid.uuid4()}',0,{json_arg(payload)});",identity=actor)
    sql(f"insert into public.categories(store_id,name) values('{tenant}','Private category');insert into public.device_tokens(user_id,token) values('{actor}','local-isolation-token-{actor}');insert into public.notification_preferences(user_id) values('{actor}');insert into storage.objects(bucket_id,name) values('product-images','{tenant}/nested/orphan.jpg');")
sql(f"insert into public.audit_logs(store_id,actor_id,action) values('{tenant_a}','{identities['former_a']}','former.employee.history');")
sql('select public.enqueue_expiration_alerts();')
check('same barcode can exist independently in two stores',f"(select count(*)=2 from public.products where barcode='SAME-BARCODE' and store_id in ('{tenant_a}','{tenant_b}'))")
b_replay=sql(f"select idempotency_key,request_payload from public.sales where id='{sales_by_store[tenant_b]}'").stdout.strip().split('|',1)
assert last_value(user(f"select public.lookup_sale('{tenant_b}','{b_replay[0]}',{json_arg(json.loads(b_replay[1]))});",identity=b_owner))==sales_by_store[tenant_b]
passed.append('existing sale replay stays idempotent after new isolation checks')

tenant_tables=['stores','store_memberships','categories','products','inventory_batches','sales','sale_items','sale_batch_allocations','inventory_movements','store_settings','expiration_alerts','audit_logs','expiry_entries','expiry_operations','record_hides','notification_dispatch_state']
for actor,own,other in [(a_owner,tenant_a,tenant_b),(b_owner,tenant_b,tenant_a),(identities['employee_a'],tenant_a,tenant_b)]:
    for table in tenant_tables:
        field='id' if table=='stores' else 'store_id'
        can_read=sql(f"select has_table_privilege('authenticated','public.{table}','SELECT');").stdout.strip()=='t'
        expression=f"not exists(select 1 from public.{table} where {field}='{other}')" if can_read else f"not has_table_privilege('authenticated','public.{table}','SELECT')"
        check(f'RLS/grants {table} reject other tenant for {actor[-6:]}',expression,identity=actor)
    check('private Storage objects reject foreign prefix',f"not exists(select 1 from storage.objects where starts_with(name,'{other}/'))",identity=actor)
for actor,own,other in [(a_owner,tenant_a,tenant_b),(b_owner,tenant_b,tenant_a)]:
    user(f"select public.save_settings('{other}','Forged setting',array[2,0]);",identity=actor,ok=False)
    user(f"select public.add_batch('{own}','{products_by_store[other]}',1,current_date+2,null);",identity=actor,ok=False)
    user(f"select public.void_sale('{own}','{sales_by_store[other]}','Forged tenant receipt');",identity=actor,ok=False)
    user(f"select public.set_record_deleted('{own}','product','{products_by_store[other]}',true,'');",identity=actor,ok=False)
    user(f"select public.update_employee('{own}','{members[(other,'shared')]}','Forged name',true,array['sales.create']);",identity=actor,ok=False)
passed.append('forged settings batch sale product and employee IDs rejected in both directions')
check('system administrator has no implicit tenant product RLS bypass',f"not exists(select 1 from public.products where store_id='{tenant_b}')",identity=admin)
foreign_read=user(f"begin;select count(*) from public.products where store_id='{tenant_a}';select (not exists(select 1 from pg_locks where pid=pg_backend_pid() and locktype='advisory'))::text;rollback;",identity=b_owner)
assert 'true' in foreign_read.stdout.splitlines()
passed.append('unauthorized RLS reads do not acquire other stores lifecycle locks')
user(f"select public.update_employee('{tenant_a}','{members[(tenant_a,'shared')]}','A custom staff name',true,array['products.view']);",identity=a_owner)
check('employee name and permissions edits affect only selected membership',f"(select display_name='A custom staff name' from public.store_memberships where id='{members[(tenant_a,'shared')]}') and (select display_name='shared name' from public.store_memberships where id='{members[(tenant_b,'shared')]}') and (select full_name='shared name' from public.profiles where id='{identities['shared']}') and exists(select 1 from public.member_permissions where membership_id='{members[(tenant_b,'shared')]}' and permission_code='sales.create')")
check('member bootstrap returns only authenticated identity',f"not exists(select 1 from public.get_my_store_membership() m where m->>'user_id'<>'{a_owner}')",identity=a_owner)

for actor in [a_owner,b_owner,identities['employee_a']]:
    user('select * from public.platform_stores();',identity=actor,ok=False)
    user(f"select public.set_store_active('{tenant_b}',false);",identity=actor,ok=False)
    user(f"select public.begin_store_purge('{tenant_b}','Store B KEEP');",identity=actor,ok=False)
passed.append('store owners and employees cannot list suspend or permanently delete other stores')
admin_stores=[json.loads(line) for line in admin_user('select * from public.platform_stores();').stdout.splitlines() if line.startswith('{')]
assert {tenant_a,tenant_b,store}.issubset({r['id'] for r in admin_stores})
passed.append('system owner management includes legacy stores without registration applications')
sql(f"update public.store_memberships set active=false where id='{members[(tenant_a,'employee_a')]}';")
admin_user(f"select public.set_store_active('{tenant_a}',false);")
check('suspension revokes tenant read and business permissions',f"not public.is_member('{tenant_a}') and not exists(select 1 from public.products where store_id='{tenant_a}')",identity=a_owner)
status=json.loads(last_value(user('select * from public.get_my_store_membership();',identity=a_owner)))
assert status['store_status']=='suspended' and status['active'] is False
passed.append('suspended login can explain actual store state without exposing tenant data')
user(f"select public.save_settings('{tenant_a}','Frozen write',array[2,0]);",identity=a_owner,ok=False)
a_replay=sql(f"select idempotency_key,request_payload from public.sales where id='{sales_by_store[tenant_a]}'").stdout.strip().split('|',1)
user(f"select public.lookup_sale('{tenant_a}','{a_replay[0]}',{json_arg(json.loads(a_replay[1]))});",identity=a_owner,ok=False)
passed.append('suspended users cannot bypass revocation by replaying a saved receipt key')
service(f"select public.attach_employee('{a_owner}','{tenant_a}','{identities['former_a']}','Frozen employee','former@local.test',array[]::text[]);",ok=False)
sql(f"insert into storage.objects(bucket_id,name) values('product-images','{tenant_a}/late-upload.jpg');",ok=False)
check('suspension cancels only that stores unsent deliveries',f"not exists(select 1 from public.notification_deliveries d join public.expiration_alerts a on a.id=d.alert_id where a.store_id='{tenant_a}' and d.status in ('pending','sending','failed')) and exists(select 1 from public.notification_deliveries d join public.expiration_alerts a on a.id=d.alert_id where a.store_id='{tenant_b}' and d.status='pending')")
sql('select public.enqueue_expiration_alerts();')
check('minute worker cannot requeue suspended tenant',f"not exists(select 1 from public.notification_deliveries d join public.expiration_alerts a on a.id=d.alert_id where a.store_id='{tenant_a}' and d.status='pending')")
admin_user(f"select public.set_store_active('{tenant_a}',true);")
check('reactivation restores owner but keeps deliberately disabled employee disabled',f"public.is_owner('{tenant_a}') and (select not active from public.store_memberships where id='{members[(tenant_a,'employee_a')]}')",identity=a_owner)

# Rich snapshots of ALL other stores, including metadata, sales lines, allocations,
# devices and shared identities. No network service is involved in these SQL checks.
snapshot_tables=[t for t in tenant_tables if t!='stores']
def others_snapshot():
    result={}
    for table in ['stores']+snapshot_tables:
        field='id' if table=='stores' else 'store_id'
        result[table]=sql(f"select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)::text),'[]') from public.{table} t where {field}<>'{tenant_a}'").stdout
    result['permissions']=sql(f"select coalesce(jsonb_agg(to_jsonb(p) order by to_jsonb(p)::text),'[]') from public.member_permissions p join public.store_memberships m on m.id=p.membership_id where m.store_id<>'{tenant_a}'").stdout
    result['storage']=sql(f"select jsonb_agg(to_jsonb(o) order by name) from storage.objects o where not starts_with(lower(name),'{tenant_a}/')").stdout
    result['deliveries']=sql(f"select jsonb_agg(to_jsonb(d) order by d.id) from public.notification_deliveries d join public.expiration_alerts a on a.id=d.alert_id where a.store_id<>'{tenant_a}'").stdout
    for label,identity in [('system',admin),('shared',identities['shared']),('owner_b',b_owner),('employee_b',identities['employee_b'])]:
        for table,key in [('profiles','id'),('auth.users','id'),('device_tokens','user_id'),('notification_preferences','user_id')]:
            qualified=table if '.' in table else 'public.'+table
            result[label+table]=sql(f"select coalesce(jsonb_agg(to_jsonb(x) order by to_jsonb(x)::text),'[]') from {qualified} x where {key}='{identity}'").stdout
    return result

snapshot=others_snapshot()
admin_user(f"select public.begin_store_purge('{tenant_a}','Wrong name');",ok=False)
check('incorrect typed confirmation does not change store state',f"(select lifecycle='active' from public.stores where id='{tenant_a}')")
with concurrent.futures.ThreadPoolExecutor(max_workers=1) as pool:
    active_read=pool.submit(user,f"begin;select public.is_member('{tenant_a}');select pg_sleep(1);commit;",identity=a_owner)
    for _ in range(30):
        held=sql("select exists(select 1 from pg_locks where locktype='advisory' and mode='ShareLock' and granted);").stdout.strip()=='t'
        if held:break
        time.sleep(0.01)
    assert held
    assert sql(f"select pg_try_advisory_xact_lock(hashtextextended('{tenant_a}',190029));").stdout.strip()=='f'
    job=last_value(admin_user(f"select public.begin_store_purge('{tenant_a}','Store A DELETE');"))
    active_read.result()
passed.append('store deletion serializes against in-flight authorized tenant transactions')
assert job==last_value(admin_user(f"select public.begin_store_purge('{tenant_a}','Store A DELETE');"))
passed.append('permanent deletion confirmation creates one durable resumable job')
admin_user(f"select public.set_store_active('{tenant_a}',true);",ok=False)
user(f"select public.save_settings('{tenant_a}','No late write',array[0]);",identity=a_owner,ok=False)
sql(f"insert into storage.objects(bucket_id,name) values('product-images','{tenant_a}/signed-upload-late.jpg');",ok=False)
passed.append('deleting tenant cannot reactivate write or recreate Storage objects')
for name,sig in [('claim_store_purge','uuid,uuid'),('purge_store_database','uuid,uuid,uuid'),('prepare_store_purge_accounts','uuid,uuid,uuid'),('collect_store_purge_accounts','uuid,uuid')]:
    check(f'{name} unavailable to application and anonymous roles',f"not has_function_privilege('authenticated','public.{name}({sig})','EXECUTE') and not has_function_privilege('anon','public.{name}({sig})','EXECUTE')")
service(f"select public.claim_store_purge('{job}','{a_owner}');",ok=False)
check('purge identity queue cannot be read by ordinary users',"not has_table_privilege('authenticated','public.store_purge_accounts','SELECT')")
check('ordinary owner cannot inspect another tenants purge job',f"not exists(select 1 from public.store_purge_jobs where id='{job}')",identity=b_owner)
with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
    claims=list(pool.map(lambda _:json.loads(last_value(service(f"select public.claim_store_purge('{job}','{admin}');"))),range(2)))
assert sum(c.get('busy',False) for c in claims)==1
lease=next(c['lease'] for c in claims if not c.get('busy'))
passed.append('two simultaneous deletion workers obtain only one lease')
sql(f"update public.platform_admins set active=false where user_id='{admin}';")
service_rpc('store_purge_objects',job,lease,ok=False)
sql(f"update public.platform_admins set active=true where user_id='{admin}';")
passed.append('revoking system role stops an already leased destructive phase')
paths=[line for line in service_rpc('store_purge_objects',job,lease).stdout.splitlines() if '/' in line]
assert paths==[tenant_a+'/nested/orphan.jpg']
service_rpc('advance_store_purge_storage',job,lease,',0')
check('Storage phase cannot advance while a real metadata row remains',f"(select stage='storage' from public.store_purge_jobs where id='{job}')")
service_rpc('purge_store_database',job,lease,ok=False)
service_rpc('release_store_purge',job,lease,',false')
new_claim=json.loads(last_value(service(f"select public.claim_store_purge('{job}','{admin}');")))
new_lease=new_claim['lease']
service_rpc('advance_store_purge_storage',job,lease,',0',ok=False)
passed.append('old worker lease cannot mutate a resumed job')
sql(f"update public.store_purge_jobs set lease_until=clock_timestamp()-interval '1 second' where id='{job}';")
service_rpc('store_purge_objects',job,new_lease,ok=False)
new_claim=json.loads(last_value(service(f"select public.claim_store_purge('{job}','{admin}');")))
assert new_claim['lease']!=new_lease
new_lease=new_claim['lease']
passed.append('expired worker is fenced and abandoned job can be reclaimed')
# Simulate the Storage API's completed physical deletion in this LOCAL shim only.
sql(f"delete from storage.objects where bucket_id='product-images' and starts_with(lower(name),'{tenant_a}/');")
service_rpc('advance_store_purge_storage',job,new_lease,',1')
# An unknown future dependency must abort every tenant-table delete in one transaction.
sql(f"create table public.local_future_dependency(product_id uuid references public.products);insert into public.local_future_dependency values('{products_by_store[tenant_a]}');")
service_rpc('purge_store_database',job,new_lease,ok=False)
check('failed database purge rolls back sale history inventory and job stage',f"exists(select 1 from public.sales where id='{sales_by_store[tenant_a]}') and (select remaining_quantity=18 from public.inventory_batches where id='{batches_by_store[tenant_a]}') and (select stage='database' from public.store_purge_jobs where id='{job}')")
sql('drop table public.local_future_dependency;')
# Future cross-tenant FK protection must restore preference/device deletes too.
sql(f"create table public.local_profile_dependency(user_id uuid references public.profiles);insert into public.local_profile_dependency values('{identities['fk_protected']}');insert into public.device_tokens(user_id,token) values('{identities['fk_protected']}','fk-retained-local-token');insert into public.notification_preferences values('{identities['fk_protected']}',false);")
service_rpc('purge_store_database',job,new_lease)
for table in ['stores']+snapshot_tables:
    field='id' if table=='stores' else 'store_id'
    check(f'permanent purge clears selected store {table}',f"not exists(select 1 from public.{table} where {field}='{tenant_a}')")
assert snapshot==others_snapshot()
passed.append('all other stores rows sales quantities allocations files identities and settings remain byte-equivalent')
pending=[json.loads(line) for line in admin_user('select * from public.platform_stores();').stdout.splitlines() if line.startswith('{')]
assert any(r['id']==tenant_a and r['job_id']==job and r['stage']=='accounts' for r in pending)
passed.append('partially purged store remains visible to system owner for resumption')
service_rpc('complete_store_purge',job,new_lease)
check('job cannot report complete before exclusive Auth identities are removed',f"(select stage='accounts' from public.store_purge_jobs where id='{job}')")
# The account guard prevents an identity being moved to another store mid-delete.
sql(f"insert into public.store_memberships(store_id,user_id,role) values('{tenant_b}','{identities['employee_a']}','employee');",ok=False)
removed=[]
for _ in range(12):
    accounts=service_rpc('prepare_store_purge_accounts',job,new_lease).stdout.strip().splitlines()
    accounts=[v for v in accounts if len(v)==36]
    for identity in accounts:
        service_rpc('finish_store_purge_account',job,new_lease,f",'{identity}'",ok=False)
        # Simulate successful Auth Admin hard-delete; production uses Auth API.
        sql(f"delete from auth.users where id='{identity}';")
        service_rpc('finish_store_purge_account',job,new_lease,f",'{identity}'")
        removed.append(identity)
    complete=last_value(service_rpc('complete_store_purge',job,new_lease))
    if complete=='t':break
else:raise AssertionError('purge never completed')
assert {a_owner,identities['employee_a'],identities['former_a']}.issubset(set(removed))
assert not {admin,identities['shared'],identities['fk_protected'],b_owner}.intersection(removed)
passed.append('exclusive owner staff and former actors removed; system shared and foreign-referenced users retained')
check('unknown profile FK retains device and preference atomically',f"exists(select 1 from public.profiles where id='{identities['fk_protected']}') and exists(select 1 from public.device_tokens where user_id='{identities['fk_protected']}') and exists(select 1 from public.notification_preferences where user_id='{identities['fk_protected']}' and not push_enabled)")
check('completed deletion scrubs store name candidate identities and keeps minimal audit',f"(select stage='complete' and store_name is null and completed_at is not null and accounts_removed>=3 and accounts_retained>=2 from public.store_purge_jobs where id='{job}') and not exists(select 1 from public.store_purge_accounts where job_id='{job}')")
assert snapshot==others_snapshot()
passed.append('Auth cleanup leaves every other store and protected identity unchanged')
assert json.loads(last_value(service(f"select public.claim_store_purge('{job}','{admin}');")))['stage']=='complete'
passed.append('completed job replay returns completion without deleting anything else')
check('every new platform table is RLS protected',"(select bool_and(relrowsecurity) from pg_class where oid in ('public.store_purge_jobs'::regclass,'public.store_purge_accounts'::regclass))")
readiness=json.loads(sql((root/'deployment/supabase/DELIVERY_READINESS.sql').read_text(encoding='utf-8')).stdout)
assert readiness['store_control_ready'] and readiness['permanent_delete_client_execute_blocked'] and readiness['app_tables_with_rls']
passed.append('read-only delivery readiness confirms new store controls and RLS')
