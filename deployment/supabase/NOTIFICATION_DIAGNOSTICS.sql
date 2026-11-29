-- READ ONLY. No secrets, device tokens or passwords are returned.
select jsonb_pretty(jsonb_build_object(
 'checked_at',now(),
 'store_today', (now() at time zone 'Asia/Riyadh')::date,
 'cron_jobs',(select coalesce(jsonb_agg(jsonb_build_object('job_id',j.jobid,'active',j.active,'schedule',j.schedule,'name',j.jobname)),'[]') from cron.job j where j.command like '%invoke_expiration_worker%'),
 'cron_recent',(select coalesce(jsonb_agg(to_jsonb(x)),'[]') from (select r.jobid,r.status,r.start_time,r.end_time from cron.job_run_details r join cron.job j on j.jobid=r.jobid where j.command like '%invoke_expiration_worker%' order by r.start_time desc limit 8) x),
 'http_recent',(select coalesce(jsonb_agg(to_jsonb(x)),'[]') from (select id,status_code,timed_out,error_msg is not null as has_error,
 substring(content from '"sent"\s*:\s*([0-9]+)')::integer as sent,
 substring(content from '"failed"\s*:\s*([0-9]+)')::integer as failed,
 substring(content from '"claimed"\s*:\s*([0-9]+)')::integer as claimed from net._http_response order by created desc limit 5)x),
 'vault_ready',exists(select 1 from vault.decrypted_secrets where name='smart_stock_cron_secret') and exists(select 1 from vault.decrypted_secrets where name='smart_stock_worker_url'),
 'stores',(select coalesce(jsonb_agg(to_jsonb(x)),'[]') from (select s.name,
  (select expiration_days from public.store_settings where store_id=s.id) as configured_days,
  (select count(*) from public.catalog_expiry_entries v where v.store_id=s.id and not v.deleted and v.expiration_date-public.store_today(s.id)<= (select max(d) from public.store_settings st cross join lateral unnest(st.expiration_days) d where st.store_id=s.id)) as due_batches,
  (select count(*) from public.store_memberships m join public.device_tokens t on t.user_id=m.user_id left join public.notification_preferences n on n.user_id=m.user_id where m.store_id=s.id and m.active and coalesce(n.push_enabled,true) and (m.role='owner' or exists(select 1 from public.member_permissions mp where mp.membership_id=m.id and mp.permission_code='alerts.view'))) as eligible_devices,
  (select count(*) from public.notification_deliveries d join public.expiration_alerts a on a.id=d.alert_id where a.store_id=s.id and d.status in ('pending','failed','sending')) as queued,
  (select max(d.sent_at) from public.notification_deliveries d join public.expiration_alerts a on a.id=d.alert_id where a.store_id=s.id) as last_sent_at
 from public.stores s)x),
 'new_notification_update_applied',to_regclass('public.notification_dispatch_state') is not null
)) as diagnostics;
