"""Execute production SQL 02..09 on an isolated PostgreSQL compatibility database.

Prerequisite: running disposable local PostgreSQL. Extensions/Auth/Storage services
are NOT validated by this test. No hosted project is contacted.
"""
from pathlib import Path
import argparse
import concurrent.futures
import json
import os
import subprocess
import sys
import uuid

sys.stdout.reconfigure(encoding='utf-8')
root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--psql', default='psql')
parser.add_argument('--host', default='127.0.0.1')
parser.add_argument('--port', default='55432')
args = parser.parse_args()
if args.host not in ('127.0.0.1', 'localhost'):
    raise SystemExit('Local hosts only')
base = [args.psql, '-X', '-h', args.host, '-p', args.port, '-U', 'postgres', '-v', 'ON_ERROR_STOP=1', '-tA']
env = dict(os.environ, PGCLIENTENCODING='UTF8')
database = 'smart_stock_test_' + uuid.uuid4().hex[:10]
passed = []

def sql(text, *, db=database, ok=True):
    result = subprocess.run(base + ['-d', db], input=text, capture_output=True, encoding='utf-8', env=env)
    if ok and result.returncode:
        raise RuntimeError(result.stderr)
    if ok is False and result.returncode == 0:
        raise AssertionError('Expected rejection: ' + text[:180])
    return result

def check(name, expression, identity=None):
    command='select (' + expression + ')::text;'
    result = (sql(command) if identity is None else user(command,identity=identity)).stdout.strip().splitlines()[-1]
    assert result == 'true', (name, result)
    passed.append(name)
    print('PASS:', name)

owner = '00000000-0000-4000-8000-000000000001'
employee = '00000000-0000-4000-8000-000000000002'
outsider = '00000000-0000-4000-8000-000000000003'
def user(command, identity=owner, ok=True):
    return sql(f"set role authenticated; select set_config('request.jwt.claim.sub','{identity}',false); " + command, ok=ok)

sql("do $$begin if not exists(select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if; if not exists(select 1 from pg_roles where rolname='anon') then create role anon nologin; end if; if not exists(select 1 from pg_roles where rolname='service_role') then create role service_role nologin bypassrls; end if; end$$;", db='postgres')
sql('create database ' + database, db='postgres')
sql((root / 'supabase/tests/local_compatibility.sql').read_text(encoding='utf-8'))
for path in sorted((root / 'deployment/supabase/sql').glob('*.sql')):
    if int(path.name[:2]) > 9 or path.name.startswith('01_'):
        continue
    sql(path.read_text(encoding='utf-8'))
    passed.append('install ' + path.name)
    print('PASS: install', path.name)
sql('grant all on all tables in schema public to service_role;')
sql(f"insert into auth.users values ('{owner}','owner@example.test'),('{employee}','employee@example.test'),('{outsider}','outsider@example.test');")
store = sql(f"select public.bootstrap_owner('{owner}','Test Owner','Test Store');").stdout.strip()
sql(f"insert into public.profiles(id,full_name,email) values('{outsider}','Other User','other@example.test');")
user(f"select public.bootstrap_owner('{employee}','Untrusted','Hijack');", identity=employee, ok=False)
passed.append('owner bootstrap inaccessible to client')
member = sql(f"select public.attach_employee('{owner}','{store}','{employee}','Employee','employee@example.test',array['products.view','sales.create','alerts.view']);").stdout.strip()
product = user(f"select public.save_product('{store}',null,'{{\"barcode\":\"62800001\",\"name\":\"Milk\",\"selling_price\":\"4.25\",\"minimum_stock\":5}}');").stdout.strip().splitlines()[-1]
user(f"select public.save_product('{store}',null,'{{\"barcode\":\"2\",\"name\":\"Forbidden\",\"selling_price\":1,\"minimum_stock\":0}}');", identity=employee, ok=False)
passed.append('employee product permission enforced')
b1 = user(f"select public.add_batch('{store}','{product}',10,current_date+3,null);").stdout.strip().splitlines()[-1]
b2 = user(f"select public.add_batch('{store}','{product}',10,current_date+20,null);").stdout.strip().splitlines()[-1]
expired = sql(f"insert into public.inventory_batches(store_id,product_id,expiration_date,received_quantity,remaining_quantity,created_by) values('{store}','{product}',current_date-1,50,50,'{owner}') returning id;").stdout.strip().splitlines()[0]
payload = json.dumps([{'product_id': product, 'quantity': 12}])
key = str(uuid.uuid4())
sale_cmd = f"select public.submit_sale('{store}','{key}','{payload}');"
sale = user(sale_cmd, identity=employee).stdout.strip().splitlines()[-1]
check('FEFO first batch exhausted',f"(select remaining_quantity=0 from public.inventory_batches where id='{b1}')")
check('FEFO second batch partially consumed',f"(select remaining_quantity=8 from public.inventory_batches where id='{b2}')")
check('expired stock never sold',f"(select remaining_quantity=50 from public.inventory_batches where id='{expired}')")
check('exact money total',f"(select total=51.00 from public.sales where id='{sale}')")
check('allocation conservation',f"(select sum(quantity)=12 from public.sale_batch_allocations where sale_item_id in(select id from public.sale_items where sale_id='{sale}'))")
check('dashboard RPC executable',f"(select public.dashboard('{store}') is not null from (select set_config('request.jwt.claim.sub','{owner}',false)) x)")
assert user(sale_cmd,identity=employee).stdout.strip().splitlines()[-1] == sale
check('idempotent replay produces one sale',f"(select count(*)=1 from public.sales)")
user(f"select public.submit_sale('{store}','{key}','{json.dumps([{'product_id':product,'quantity':1}])}');",identity=employee,ok=False)
passed.append('idempotency payload mismatch rejected')
user(f"select public.submit_sale('{store}','{uuid.uuid4()}','{json.dumps([{'product_id':product,'quantity':99}])}');",identity=employee,ok=False)
check('failed sale rolls back header and stock',f"(select count(*)=1 from public.sales) and (select remaining_quantity=8 from public.inventory_batches where id='{b2}')")
user(f"select public.submit_sale('{store}','{uuid.uuid4()}','{json.dumps([{'product_id':product,'quantity':1,'batch_id':expired}])}');",identity=employee,ok=False)
passed.append('explicit expired batch rejected')
check('client cannot write inventory directly',"not has_table_privilege('authenticated','public.inventory_batches','UPDATE')")
check('client cannot bootstrap or invoke queue',"not has_function_privilege('authenticated','public.bootstrap_owner(uuid,text,text)','EXECUTE') and not has_function_privilege('authenticated','public.claim_deliveries(integer)','EXECUTE')")
foreign_count = user('select count(*) from public.products;', identity=outsider).stdout.strip().splitlines()[-1]
assert foreign_count == '0'
passed.append('RLS rejects unrelated user')
sql(f"insert into public.device_tokens(user_id,token) values('{employee}','test-token-local-only-12345'); select public.enqueue_expiration_alerts(); select public.enqueue_expiration_alerts();")
check('expiry alerts deduplicated',"not exists(select 1 from public.expiration_alerts group by batch_id,stage having count(*)>1)")
check('zero stock excluded from alerts',f"not exists(select 1 from public.expiration_alerts where batch_id='{b1}')")
check('delivery deduplicated',"not exists(select 1 from public.notification_deliveries group by alert_id,device_id having count(*)>1)")
claim = sql('select row_to_json(t) from public.claim_deliveries(1) t;').stdout.strip()
assert claim
job = json.loads(claim)
sql(f"select public.finish_delivery('{job['delivery_id']}',{job['attempt']},false,'test retry',false);")
check('failed delivery schedules retry',f"(select status='failed' and next_attempt_at>now() from public.notification_deliveries where id='{job['delivery_id']}')")
sql(f"update public.notification_deliveries set next_attempt_at=now()-interval '1 second';")
retry = json.loads(sql('select row_to_json(t) from public.claim_deliveries(1) t;').stdout.strip())
sql(f"select public.finish_delivery('{retry['delivery_id']}',{retry['attempt']-1},true,null,false);")
check('stale worker cannot finish new lease',f"(select status='sending' from public.notification_deliveries where id='{retry['delivery_id']}')")
sql(f"select public.finish_delivery('{retry['delivery_id']}',{retry['attempt']},true,null,false);")
check('valid worker records delivery',f"(select status='sent' from public.notification_deliveries where id='{retry['delivery_id']}')")
user(f"select public.update_employee('{store}','{member}','Employee',false,array['products.view','sales.create']);")
assert user(sale_cmd,identity=employee).stdout.strip().splitlines()[-1]==sale
passed.append('disabled user can resolve own committed idempotent receipt without mutation')
user(f"select public.submit_sale('{store}','{uuid.uuid4()}','{json.dumps([{'product_id':product,'quantity':1}])}');",identity=employee,ok=False)
passed.append('disabled employee cannot sell')
user(f"select public.update_employee('{store}','{member}','Employee',true,array['products.view','sales.create']);")
sql(f"update public.inventory_batches set remaining_quantity=5 where id='{b2}';")
commands = [f"select public.submit_sale('{store}','{uuid.uuid4()}','{json.dumps([{'product_id':product,'quantity':4}])}');" for _ in range(2)]
with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
    outcomes = list(pool.map(lambda c: user(c,identity=employee,ok=None), commands))
assert sorted(r.returncode==0 for r in outcomes)==[False,True]
check('concurrent sales prevent oversell',f"(select remaining_quantity=1 from public.inventory_batches where id='{b2}')")
same_key=str(uuid.uuid4())
same_cmd=f"select public.submit_sale('{store}','{same_key}','{json.dumps([{'product_id':product,'quantity':1}])}');"
with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
    outcomes=list(pool.map(lambda _:user(same_cmd,identity=employee), range(2)))
assert outcomes[0].stdout.strip().splitlines()[-1]==outcomes[1].stdout.strip().splitlines()[-1]
check('concurrent identical request creates one sale',f"(select count(*)=1 from public.sales where idempotency_key='{same_key}')")
user(f"select public.add_batch('{store}','{product}',0,current_date+5,null);",ok=False)
passed.append('zero received quantity rejected')
user(f"select public.adjust_inventory('{store}','{expired}',-51,'expired','Dispose expired');",ok=False)
check('excess waste fully rejected',f"(select remaining_quantity=50 from public.inventory_batches where id='{expired}')")
user(f"select public.adjust_inventory('{store}','{expired}',-2,'expired','Dispose expired');")
check('waste recorded with actor reason and exact batch',f"(select remaining_quantity=48 from public.inventory_batches where id='{expired}') and exists(select 1 from public.inventory_movements where batch_id='{expired}' and quantity=-2 and kind='expired' and created_by='{owner}' and reason='Dispose expired')")
user(f"select public.adjust_inventory('{store}','{expired}',1,'expired','Invalid positive waste');",ok=False)
user(f"select public.adjust_inventory('{store}','{expired}',1,'correction','Counting correction');",identity=employee,ok=False)
passed.append('waste sign and employee adjustment permissions enforced')
user(f"select public.adjust_inventory('{store}','{expired}',2,'correction','Counting correction');")
check('positive correction stays constrained',f"(select remaining_quantity=50 and received_quantity=52 from public.inventory_batches where id='{expired}')")
user(f"select public.save_settings('{store}','Not Owner',array[10,0]);",identity=employee,ok=False)
passed.append('settings restricted to owner')
other_store=sql("insert into public.stores(name) values('Other store') returning id;").stdout.strip().splitlines()[0]
sql(f"insert into public.store_memberships(store_id,user_id,role) values('{other_store}','{outsider}','owner');")
user(f"select public.add_batch('{other_store}','{product}',1,current_date+10,null);",identity=outsider,ok=False)
passed.append('cross tenant product batch rejected')
check('all app tables have RLS',"(select count(*)=18 and bool_and(relrowsecurity) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r')")
sql(f"insert into public.device_tokens(user_id,token) values('{employee}','second-token-local-only-12345'); select public.enqueue_expiration_alerts();")
user(f"select public.set_push_preference(false);",identity=employee)
sql('select * from public.claim_deliveries(100);')
check('opted out recipient delivery cancelled',"not exists(select 1 from public.notification_deliveries d join public.device_tokens t on t.id=d.device_id where t.token='second-token-local-only-12345' and d.status in ('pending','sending'))")
user(f"insert into storage.objects(bucket_id,name) values('product-images','{store}/denied.jpg');",identity=employee,ok=False)
user(f"insert into storage.objects(bucket_id,name) values('product-images','{store}/allowed.jpg');")
user(f"insert into storage.objects(bucket_id,name) values('product-images','{other_store}/denied.jpg');",ok=False)
passed.append('private image upload policies enforce tenant and permission')
visible=user("select count(*) from storage.objects;",identity=outsider).stdout.strip().splitlines()[-1]
assert visible=='0'
passed.append('private image inaccessible across tenant')
sql('BEGIN;\n'+(root/'deployment/supabase/sql/11_registration_approval.sql').read_text(encoding='utf-8')+'\nCOMMIT;')
passed.append('upgrade existing database preserves initial migration and data')
admin='00000000-0000-4000-8000-000000000004'
applicant='00000000-0000-4000-8000-000000000005'
rejected='00000000-0000-4000-8000-000000000006'
sql(f"insert into auth.users values('{admin}','system@example.test'),('{applicant}','newowner@example.test'),('{rejected}','rejected@example.test');")
user(f"select public.bootstrap_platform_admin('{owner}','Escalation');",ok=False)
sql(f"select public.bootstrap_platform_admin('{admin}','System Owner');")
sql(f"select public.bootstrap_platform_admin('{owner}','Second System Owner');",ok=False)
passed.append('system owner bootstrap SQL-only and single-use')
app=sql(f"select public.create_store_application('{applicant}','Applicant','New supermarket','newowner@example.test');").stdout.strip()
app2=sql(f"select public.create_store_application('{rejected}','Rejected','Other applicant','rejected@example.test');").stdout.strip()
assert user('select count(*) from public.store_applications;',identity=applicant).stdout.strip().splitlines()[-1]=='1'
assert user('select count(*) from public.store_applications;',identity=owner).stdout.strip().splitlines()[-1]=='0'
assert user('select count(*) from public.store_applications;',identity=admin).stdout.strip().splitlines()[-1]=='2'
passed.append('application RLS self-only or system owner')
assert user('select count(*) from public.products;',identity=applicant).stdout.strip().splitlines()[-1]=='0'
user(f"select public.submit_sale('{store}','{uuid.uuid4()}','{json.dumps([{'product_id':product,'quantity':1}])}');",identity=applicant,ok=False)
user(f"update public.store_applications set status='approved' where id='{app}';",identity=applicant,ok=False)
user(f"select public.review_store_application('{app}',true,null);",identity=applicant,ok=False)
user(f"select public.review_store_application('{app}',true,null);",identity=owner,ok=False)
user(f"select public.create_store_application('{applicant}','Bypass','Store','newowner@example.test');",identity=applicant,ok=False)
user("insert into public.platform_admins(user_id) values(auth.uid());",identity=applicant,ok=False)
passed.append('pending user cannot access stock approve self or become system owner')
with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
    outcomes=list(pool.map(lambda _:user(f"select public.review_store_application('{app}',true,null);",identity=admin),range(2)))
approved_store=outcomes[0].stdout.strip().splitlines()[-1]
assert approved_store==outcomes[1].stdout.strip().splitlines()[-1]
check('concurrent approval creates one store membership and settings',f"(select count(*)=1 from public.store_memberships where user_id='{applicant}' and store_id='{approved_store}' and role='owner' and active) and (select count(*)=1 from public.store_settings where store_id='{approved_store}')")
check('approval records deciding system owner',f"(select status='approved' and decided_by='{admin}' and decided_at is not null from public.store_applications where id='{app}') and exists(select 1 from public.audit_logs where store_id='{approved_store}' and actor_id='{admin}' and action='store.approve')")
assert user(f"select public.has_permission('{approved_store}','sales.create');",identity=applicant).stdout.strip().splitlines()[-1]=='t'
assert user(f"select public.has_permission('{store}','sales.create');",identity=applicant).stdout.strip().splitlines()[-1]=='f'
passed.append('approved owner permissions restricted to own store')
user(f"select public.review_store_application('{app2}',false,'Contact support');",identity=admin)
check('rejected application has no membership',f"not exists(select 1 from public.store_memberships where user_id='{rejected}') and (select status='rejected' from public.store_applications where id='{app2}')")
user(f"select public.review_store_application('{app2}',true,null);",identity=admin,ok=False)
sql(f"select public.bootstrap_owner('{rejected}','Legacy bypass','Store');",ok=False)
passed.append('decided requests and legacy owner bypass rejected')
check('registration rate limit allows first attempt',"public.allow_store_registration('local-test-rate',1,60)")
check('registration rate limit rejects second attempt',"not public.allow_store_registration('local-test-rate',1,60)")
user("select public.allow_store_registration('bypass',100,60);",identity=applicant,ok=False)
check('all upgraded app tables have RLS',"(select count(*)=21 and bool_and(relrowsecurity) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r')")
assert user(f"select public.is_owner('{store}');",identity=owner).stdout.strip().splitlines()[-1]=='t'
passed.append('existing store owner survives upgrade')
sql((root/'deployment/supabase/sql/10_verification.sql').read_text(encoding='utf-8'))
pre_expiry_database=database+'_upgrade11'
sql('create database '+pre_expiry_database+' template '+database,db='postgres')
pre_sales_database=database+'_upgrade15'
sql('create database '+pre_sales_database+' template '+database,db='postgres')
pre_currency_database=database+'_upgrade16'
sql('create database '+pre_currency_database+' template '+database,db='postgres')
exec((root/'tools/expiry_database_checks.py').read_text(encoding='utf-8'))
exec((root/'tools/unified_database_checks.py').read_text(encoding='utf-8'))
exec((root/'tools/sales_restore_database_checks.py').read_text(encoding='utf-8'))
exec((root/'tools/currency_database_checks.py').read_text(encoding='utf-8'))
exec((root/'tools/record_actions_database_checks.py').read_text(encoding='utf-8'))
exec((root/'tools/notification_database_checks.py').read_text(encoding='utf-8'))
exec((root/'tools/detailed_notification_database_checks.py').read_text(encoding='utf-8'))
pre_stock_database=database+'_stock_from18'
sql('create database '+pre_stock_database+' template '+pre_store_details_database,db='postgres')
exec((root/'tools/store_control_database_checks.py').read_text(encoding='utf-8'))
exec((root/'tools/stock_notification_database_checks.py').read_text(encoding='utf-8'))
report={'database':database,'passed':passed,'count':len(passed),'scope':'PostgreSQL 17 local with Auth/Storage/pg_net/Cron shims; no hosted database, FCM delivery or Android scheduling verification'}
(root/'docs/database_test_results.json').write_text(json.dumps(report,indent=2,ensure_ascii=False),encoding='utf-8')
print(f'{len(passed)} checks passed. Disposable database retained: {database}')
