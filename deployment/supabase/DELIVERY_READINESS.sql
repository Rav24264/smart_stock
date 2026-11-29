-- READ ONLY. Current 1.9 readiness; older fields also work before 1.9. No credentials or device tokens.
select jsonb_pretty(jsonb_build_object(
 'checked_at',now(),
 'detailed_notifications_ready',to_regprocedure('public.expiry_notification_message(text,date,date)') is not null,
 'sales_rpc_ready',to_regprocedure('public.submit_sale_v2(uuid,uuid,jsonb,text)') is not null,
 'void_sale_ready',to_regprocedure('public.void_sale(uuid,uuid,text)') is not null,
 'deletion_rpc_ready',to_regprocedure('public.set_record_deleted(uuid,text,uuid,boolean,text)') is not null,
 'store_control_ready',to_regprocedure('public.begin_store_purge(uuid,text)') is not null,
 'permanent_delete_client_execute_blocked',case when to_regprocedure('public.purge_store_database(uuid,uuid,uuid)') is null then false
   else not has_function_privilege('authenticated','public.purge_store_database(uuid,uuid,uuid)','EXECUTE') end,
 'yemeni_currency_only',(select bool_and(currency='YER') from public.stores),
 'app_tables_with_rls',(select bool_and(c.relrowsecurity) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r' and c.relname in('stores','profiles','store_memberships','permissions','member_permissions','categories','products','inventory_batches','sales','sale_items','sale_batch_allocations','inventory_movements','store_settings','expiration_alerts','notification_preferences','device_tokens','notification_deliveries','audit_logs','platform_admins','store_applications','registration_rate_limits','expiry_entries','expiry_operations','record_hides','notification_dispatch_state','store_purge_jobs','store_purge_accounts')),
 'anonymous_sale_execute_blocked',not has_function_privilege('anon','public.submit_sale_v2(uuid,uuid,jsonb,text)','EXECUTE'),
 'anonymous_notification_execute_blocked',not has_function_privilege('anon','public.claim_deliveries(integer)','EXECUTE'),
 'active_minute_job_count',(select count(*) from cron.job where jobname='smart-stock-expiration' and active and schedule='* * * * *'),
 'five_day_wording_preview',public.expiry_notification_message('حليب',(now() at time zone 'Asia/Riyadh')::date+5,(now() at time zone 'Asia/Riyadh')::date)
)) as readiness;
