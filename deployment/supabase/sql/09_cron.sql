-- No schedule is activated by installation. First configure Vault, FCM and test the function.
create function public.invoke_expiration_worker() returns bigint language plpgsql security definer set search_path='' as $$
declare v_secret text; v_url text; v_request bigint;
begin
 select decrypted_secret into v_secret from vault.decrypted_secrets where name='smart_stock_cron_secret';
 select decrypted_secret into v_url from vault.decrypted_secrets where name='smart_stock_worker_url';
 if v_secret is null or v_url is null then raise exception 'أكمل إعداد Vault أولًا'; end if;
 select net.http_post(url:=v_url,headers:=jsonb_build_object('Content-Type','application/json','x-cron-secret',v_secret),body:='{}'::jsonb,timeout_milliseconds:=30000) into v_request;
 return v_request;
end $$;
revoke execute on function public.invoke_expiration_worker() from public,anon,authenticated,service_role;
-- After manual verification, run once from SQL Editor (UTC, every 30 minutes):
-- select cron.schedule('smart-stock-expiration','*/30 * * * *','select public.invoke_expiration_worker();');
-- Inspect: select * from cron.job_run_details order by start_time desc limit 20;
-- Inspect HTTP: select id,status_code,error_msg from net._http_response order by created desc limit 20;
-- Stop: select cron.unschedule('smart-stock-expiration');

