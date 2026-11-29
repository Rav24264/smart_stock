-- Read-only checks. Every required table must have rowsecurity=true.
select to_regclass('public.store_applications') is not null as registration_upgrade_applied,
 to_regprocedure('public.bootstrap_platform_admin(uuid,text)') is not null as system_owner_bootstrap_ready;
select tablename,rowsecurity from pg_tables where schemaname='public' order by tablename;
select tablename,policyname,cmd from pg_policies where schemaname in ('public','storage') order by tablename,policyname;
select proname,prosecdef,proconfig from pg_proc join pg_namespace n on n.oid=pronamespace where n.nspname='public' order by proname;
select conrelid::regclass,conname,pg_get_constraintdef(oid) from pg_constraint where connamespace='public'::regnamespace order by conrelid::regclass::text;
select count(*) as invalid_batches from public.inventory_batches where remaining_quantity<0 or remaining_quantity>received_quantity;
select batch_id,stage,count(*) from public.expiration_alerts group by batch_id,stage having count(*)>1;
select store_id,idempotency_key,count(*) from public.sales group by store_id,idempotency_key having count(*)>1;
select has_function_privilege('authenticated','public.bootstrap_owner(uuid,text,text)','EXECUTE') as must_be_false,
 has_function_privilege('authenticated','public.enqueue_expiration_alerts()','EXECUTE') as must_be_false;
