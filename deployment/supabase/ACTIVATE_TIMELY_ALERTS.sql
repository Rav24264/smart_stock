-- Run once AFTER upgrade 1.8 and deploying the updated send-expiration-alerts function.
BEGIN;
DO $schedule$ declare j record;begin
 if to_regclass('public.notification_dispatch_state') is null then raise exception 'Apply UPGRADE_TO_1_8.sql first.';end if;
 if not exists(select 1 from vault.decrypted_secrets where name='smart_stock_cron_secret' and nullif(decrypted_secret,'') is not null) or not exists(select 1 from vault.decrypted_secrets where name='smart_stock_worker_url' and nullif(decrypted_secret,'') is not null) then raise exception 'Complete existing Vault configuration first.';end if;
 for j in select jobid from cron.job where jobname='smart-stock-expiration' or command ~ '^\s*select\s+public\.invoke_expiration_worker\(\);?\s*$' loop perform cron.unschedule(j.jobid);end loop;
 perform cron.schedule('smart-stock-expiration','* * * * *','select public.invoke_expiration_worker();');
END $schedule$;
COMMIT;
select public.invoke_expiration_worker() as request_id;
