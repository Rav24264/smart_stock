-- Existing project after 1.7. Includes 1.8 timing only if missing; preserves sent delivery IDs.
BEGIN;
DO $guard_details$ BEGIN
if to_regprocedure('public.expiry_notification_message(text,date,date)') is not null then raise exception 'Update 1.8.1 already applied. Do not repeat.';end if;
if to_regprocedure('public.set_record_deleted(uuid,text,uuid,boolean,text)') is null then raise exception 'Apply UPGRADE_TO_1_7.sql first.';end if;
if to_regclass('public.notification_dispatch_state') is null then
-- Date-aware alert events, prompt dispatch and observable configuration failures.
alter table public.expiration_alerts add column expiration_date_snapshot date;
update public.expiration_alerts a set expiration_date_snapshot=coalesce(substring(a.body from '([0-9]{4}-[0-9]{2}-[0-9]{2})')::date,v.expiration_date)
from public.catalog_expiry_entries v where v.id=coalesce(a.batch_id,a.expiry_entry_id) and v.store_id=a.store_id and v.origin=case when a.batch_id is not null then 'stock' else 'expiry' end;
update public.expiration_alerts set expiration_date_snapshot=(created_at at time zone 'Asia/Riyadh')::date where expiration_date_snapshot is null;
alter table public.expiration_alerts alter column expiration_date_snapshot set not null;
alter table public.expiration_alerts drop constraint expiration_alerts_batch_id_stage_key;
alter table public.expiration_alerts drop constraint alert_expiry_stage;
alter table public.expiration_alerts add constraint alert_stock_date_stage unique(batch_id,stage,expiration_date_snapshot);
alter table public.expiration_alerts add constraint alert_entry_date_stage unique(expiry_entry_id,stage,expiration_date_snapshot);
alter table public.notification_deliveries add column queued_at timestamptz not null default now();
create view public.current_expiration_alerts with(security_invoker=true) as
 select a.* from public.expiration_alerts a join public.catalog_expiry_entries v on v.id=coalesce(a.batch_id,a.expiry_entry_id) and v.store_id=a.store_id and v.origin=case when a.batch_id is not null then 'stock' else 'expiry' end
 join public.store_settings s on s.store_id=a.store_id
 where not v.deleted and a.expiration_date_snapshot=v.expiration_date
 and a.stage=(select min(d) from unnest(s.expiration_days) d where v.expiration_date-public.store_today(v.store_id)<=d);
revoke all on public.current_expiration_alerts from public,anon,authenticated;
grant select on public.current_expiration_alerts to service_role;
create or replace function public.enqueue_expiration_alerts() returns integer language plpgsql security definer set search_path='' as $$
declare v_count integer;v_more integer;
begin
 insert into public.expiration_alerts(store_id,batch_id,stage,expiration_date_snapshot,title,body)
 select v.store_id,v.id,stage.days,v.expiration_date,case when v.expiration_date<public.store_today(v.store_id) then 'منتج منتهي الصلاحية: ' else 'تنبيه صلاحية: ' end||v.name,'انتهاء '||v.expiration_date::text
 from public.catalog_expiry_entries v join public.store_settings s on s.store_id=v.store_id
 cross join lateral(select min(d) days from unnest(s.expiration_days) d where v.expiration_date-public.store_today(v.store_id)<=d) stage
 where v.origin='stock' and not v.deleted and stage.days is not null on conflict(batch_id,stage,expiration_date_snapshot) do nothing;
 get diagnostics v_count=row_count;
 insert into public.expiration_alerts(store_id,expiry_entry_id,stage,expiration_date_snapshot,title,body)
 select v.store_id,v.id,stage.days,v.expiration_date,case when v.expiration_date<public.store_today(v.store_id) then 'منتج منتهي الصلاحية: ' else 'تنبيه صلاحية: ' end||v.name,'انتهاء '||v.expiration_date::text
 from public.catalog_expiry_entries v join public.store_settings s on s.store_id=v.store_id
 cross join lateral(select min(d) days from unnest(s.expiration_days) d where v.expiration_date-public.store_today(v.store_id)<=d) stage
 where v.origin='expiry' and not v.deleted and stage.days is not null on conflict(expiry_entry_id,stage,expiration_date_snapshot) do nothing;
 get diagnostics v_more=row_count;
 insert into public.notification_deliveries(alert_id,device_id)
 select a.id,t.id from public.current_expiration_alerts a
 join public.store_memberships m on m.store_id=a.store_id and m.active
 join public.device_tokens t on t.user_id=m.user_id left join public.notification_preferences n on n.user_id=m.user_id
 where coalesce(n.push_enabled,true) and (m.role='owner' or exists(select 1 from public.member_permissions mp where mp.membership_id=m.id and mp.permission_code='alerts.view'))
 and not exists(select 1 from public.record_hides h where h.store_id=a.store_id and h.user_id=m.user_id and h.kind='alert' and h.record_id=a.id)
 on conflict(alert_id,device_id) do update set status='pending',attempts=0,next_attempt_at=now(),lease_until=null,last_error=null,queued_at=now()
 where public.notification_deliveries.status='cancelled' and public.notification_deliveries.sent_at is null;
 return v_count+v_more;
end $$;
create or replace function public.claim_deliveries(p_limit integer default 50) returns table(delivery_id uuid,token text,title text,body text,alert_id uuid,attempt integer) language plpgsql security definer set search_path='' as $$
begin
 update public.notification_deliveries d set status='cancelled',lease_until=null
 where d.status in ('pending','failed','sending') and not exists(
  select 1 from public.current_expiration_alerts a join public.device_tokens t on t.id=d.device_id
  join public.store_memberships m on m.user_id=t.user_id and m.store_id=a.store_id and m.active
  left join public.notification_preferences n on n.user_id=m.user_id
  where a.id=d.alert_id and coalesce(n.push_enabled,true)
  and (m.role='owner' or exists(select 1 from public.member_permissions p where p.membership_id=m.id and p.permission_code='alerts.view'))
  and not exists(select 1 from public.record_hides h where h.store_id=a.store_id and h.user_id=m.user_id and h.kind='alert' and h.record_id=a.id)
 );
 return query with picked as (
  select d.id from public.notification_deliveries d where d.attempts<20 and d.next_attempt_at<=now()
  and (d.status in ('pending','failed') or (d.status='sending' and d.lease_until<now()))
  order by d.queued_at,d.id for update skip locked limit least(greatest(p_limit,1),100)
 ),claimed as (
  update public.notification_deliveries d set status='sending',attempts=attempts+1,lease_until=now()+interval '5 minutes' from picked p where d.id=p.id returning d.*
 ) select d.id,t.token,a.title,a.body,a.id,d.attempts from claimed d join public.device_tokens t on t.id=d.device_id join public.expiration_alerts a on a.id=d.alert_id;
end $$;

-- Server-only dispatch state; missing configuration never aborts inventory saving.
create table public.notification_dispatch_state (
 store_id uuid primary key references public.stores,last_attempt_at timestamptz,last_requested_at timestamptz,last_request_id bigint,
 state text not null default 'idle' check(state in ('idle','queued','missing_config','error')),last_error_code text
);
alter table public.notification_dispatch_state enable row level security;
revoke all on public.notification_dispatch_state from public,anon,authenticated;
revoke all on public.record_hides from public,anon,authenticated;
grant select on public.record_hides to authenticated;
grant select on public.notification_dispatch_state to authenticated;
create policy dispatch_state_read on public.notification_dispatch_state for select to authenticated using(public.is_owner(store_id));
create or replace function public.invoke_expiration_worker() returns bigint language plpgsql security definer set search_path='' as $$
declare v_secret text;v_url text;v_request bigint;
begin
 select decrypted_secret into v_secret from vault.decrypted_secrets where name='smart_stock_cron_secret';
 select decrypted_secret into v_url from vault.decrypted_secrets where name='smart_stock_worker_url';
 if nullif(v_secret,'') is null or nullif(v_url,'') is null then raise exception 'أكمل إعداد Vault أولًا';end if;
 select net.http_post(url:=v_url,headers:=jsonb_build_object('Content-Type','application/json','x-cron-secret',v_secret),body:='{}'::jsonb,timeout_milliseconds:=120000) into v_request;
 return v_request;
end $$;
create function public.request_expiration_dispatch(p_store uuid) returns void language plpgsql security definer set search_path='' as $$
declare d public.notification_dispatch_state;v_request bigint;
begin
 insert into public.notification_dispatch_state(store_id) values(p_store) on conflict do nothing;
 select * into d from public.notification_dispatch_state where store_id=p_store for update;
 if d.last_attempt_at>now()-interval '15 seconds' then return;end if;
 if not exists(select 1 from vault.decrypted_secrets where name='smart_stock_cron_secret' and nullif(decrypted_secret,'') is not null) or not exists(select 1 from vault.decrypted_secrets where name='smart_stock_worker_url' and nullif(decrypted_secret,'') is not null) then
  update public.notification_dispatch_state set state='missing_config',last_attempt_at=now(),last_error_code='VAULT_NOT_CONFIGURED' where store_id=p_store;return;
 end if;
 begin
  v_request:=public.invoke_expiration_worker();
  update public.notification_dispatch_state set state='queued',last_attempt_at=now(),last_requested_at=now(),last_request_id=v_request,last_error_code=null where store_id=p_store;
 exception when others then
  update public.notification_dispatch_state set state='error',last_attempt_at=now(),last_error_code=sqlstate where store_id=p_store;
 end;
end $$;
create function public.expiration_dispatch_changed() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if tg_table_name='inventory_batches' then
  if tg_op='UPDATE' and new.expiration_date is not distinct from old.expiration_date and new.expiry_hidden is not distinct from old.expiry_hidden and not(old.remaining_quantity=0 and new.remaining_quantity>0) then return new;end if;
  if new.remaining_quantity>0 and not new.expiry_hidden and new.expiration_date-public.store_today(new.store_id)<=(select max(d) from public.store_settings s cross join lateral unnest(s.expiration_days) d where s.store_id=new.store_id) then perform public.request_expiration_dispatch(new.store_id);end if;
 elsif tg_table_name='expiry_entries' then
  if tg_op='UPDATE' and new.expiration_date is not distinct from old.expiration_date and new.deleted is not distinct from old.deleted then return new;end if;
  if not new.deleted and new.expiration_date-public.store_today(new.store_id)<=(select max(d) from public.store_settings s cross join lateral unnest(s.expiration_days) d where s.store_id=new.store_id) then perform public.request_expiration_dispatch(new.store_id);end if;
 elsif tg_table_name='store_settings' then
  if new.expiration_days is not distinct from old.expiration_days then return new;end if;
  perform public.request_expiration_dispatch(new.store_id);
 elsif tg_table_name='device_tokens' then
  if tg_op='UPDATE' and new.user_id is not distinct from old.user_id and new.token is not distinct from old.token then return new;end if;
  perform public.request_expiration_dispatch(m.store_id) from public.store_memberships m where m.user_id=new.user_id and m.active and (m.role='owner' or exists(select 1 from public.member_permissions mp where mp.membership_id=m.id and mp.permission_code='alerts.view')) order by m.store_id;
 end if;
 return new;
end $$;
create trigger stock_expiry_dispatch after insert or update of expiration_date,remaining_quantity,expiry_hidden on public.inventory_batches for each row execute function public.expiration_dispatch_changed();
create trigger entry_expiry_dispatch after insert or update of expiration_date,deleted on public.expiry_entries for each row execute function public.expiration_dispatch_changed();
create trigger settings_expiry_dispatch after update of expiration_days on public.store_settings for each row execute function public.expiration_dispatch_changed();
create trigger device_expiry_dispatch after insert or update on public.device_tokens for each row execute function public.expiration_dispatch_changed();
revoke all on function public.request_expiration_dispatch(uuid),public.expiration_dispatch_changed() from public,anon,authenticated,service_role;
notify pgrst,'reload schema';

end if;END $guard_details$;
-- Detailed text is calculated at claim time, not from the threshold number.
create function public.expiry_notification_message(p_name text,p_expiration date,p_today date) returns jsonb language plpgsql immutable set search_path='' as $$
declare v_days integer:=p_expiration-p_today;v_count integer;v_period text;v_summary text;v_title text;v_date text;
begin
 if p_name is null or p_expiration is null or p_today is null then raise exception 'Notification fields are required' using errcode='22004';end if;
 v_count:=abs(v_days);
 v_period:=case when v_count=1 then 'يوم واحد' when v_count=2 then 'يومين' when v_count between 3 and 10 then v_count||' أيام' else v_count||' يومًا' end;
 v_summary:=case when v_days=0 then 'تنتهي الصلاحية اليوم.' when v_days=2 then 'تنتهي الصلاحية بعد يومين.' when v_days>0 then 'متبقٍ '||v_period||' على انتهاء الصلاحية.' else 'انتهت الصلاحية منذ '||v_period||'.' end;
 v_title:=case when v_days<0 then 'منتهي الصلاحية: ' when v_days=0 then 'تنتهي اليوم: ' else 'تنبيه صلاحية: ' end||trim(p_name);
 v_date:=to_char(p_expiration,'YYYY/MM/DD');
 return jsonb_build_object('title',v_title,'body',v_summary||E'\nالمنتج: '||trim(p_name)||E'\nتاريخ الانتهاء: '||v_date,'summary',v_summary,'line',trim(p_name)||' — '||v_summary||' — '||v_date,'remaining_days',v_days);
end $$;
revoke all on function public.expiry_notification_message(text,date,date) from public,anon,authenticated,service_role;

create or replace function public.enqueue_expiration_alerts() returns integer language plpgsql security definer set search_path='' as $$
declare v_count integer;v_more integer;
begin
 insert into public.expiration_alerts(store_id,batch_id,stage,expiration_date_snapshot,title,body)
 select v.store_id,v.id,stage.days,v.expiration_date,public.expiry_notification_message(v.name,v.expiration_date,public.store_today(v.store_id))->>'title',public.expiry_notification_message(v.name,v.expiration_date,public.store_today(v.store_id))->>'body'
 from public.catalog_expiry_entries v join public.store_settings s on s.store_id=v.store_id
 cross join lateral(select min(d) days from unnest(s.expiration_days) d where v.expiration_date-public.store_today(v.store_id)<=d) stage
 where v.origin='stock' and not v.deleted and stage.days is not null on conflict(batch_id,stage,expiration_date_snapshot) do nothing;
 get diagnostics v_count=row_count;
 insert into public.expiration_alerts(store_id,expiry_entry_id,stage,expiration_date_snapshot,title,body)
 select v.store_id,v.id,stage.days,v.expiration_date,public.expiry_notification_message(v.name,v.expiration_date,public.store_today(v.store_id))->>'title',public.expiry_notification_message(v.name,v.expiration_date,public.store_today(v.store_id))->>'body'
 from public.catalog_expiry_entries v join public.store_settings s on s.store_id=v.store_id
 cross join lateral(select min(d) days from unnest(s.expiration_days) d where v.expiration_date-public.store_today(v.store_id)<=d) stage
 where v.origin='expiry' and not v.deleted and stage.days is not null on conflict(expiry_entry_id,stage,expiration_date_snapshot) do nothing;
 get diagnostics v_more=row_count;
 insert into public.notification_deliveries(alert_id,device_id)
 select a.id,t.id from public.current_expiration_alerts a
 join public.store_memberships m on m.store_id=a.store_id and m.active
 join public.device_tokens t on t.user_id=m.user_id left join public.notification_preferences n on n.user_id=m.user_id
 where coalesce(n.push_enabled,true) and (m.role='owner' or exists(select 1 from public.member_permissions mp where mp.membership_id=m.id and mp.permission_code='alerts.view'))
 and not exists(select 1 from public.record_hides h where h.store_id=a.store_id and h.user_id=m.user_id and h.kind='alert' and h.record_id=a.id)
 on conflict(alert_id,device_id) do update set status='pending',attempts=0,next_attempt_at=now(),lease_until=null,last_error=null,queued_at=now()
 where public.notification_deliveries.status='cancelled' and public.notification_deliveries.sent_at is null;
 -- Refresh text for current events without changing identity or requeueing sent deliveries.
 update public.expiration_alerts a set title=msg.data->>'title',body=msg.data->>'body'
 from public.current_expiration_alerts current_alert
 join public.catalog_expiry_entries v on v.id=coalesce(current_alert.batch_id,current_alert.expiry_entry_id) and v.store_id=current_alert.store_id and v.origin=case when current_alert.batch_id is not null then 'stock' else 'expiry' end
 cross join lateral(select public.expiry_notification_message(v.name,v.expiration_date,public.store_today(v.store_id)) as data) msg
 where a.id=current_alert.id and row(a.title,a.body) is distinct from row(msg.data->>'title',msg.data->>'body');
 return v_count+v_more;
end $$;
create or replace function public.claim_deliveries(p_limit integer default 50) returns table(delivery_id uuid,token text,title text,body text,alert_id uuid,attempt integer) language plpgsql security definer set search_path='' as $$
begin
 update public.notification_deliveries d set status='cancelled',lease_until=null
 where d.status in ('pending','failed','sending') and not exists(
  select 1 from public.current_expiration_alerts a join public.device_tokens t on t.id=d.device_id
  join public.store_memberships m on m.user_id=t.user_id and m.store_id=a.store_id and m.active
  left join public.notification_preferences n on n.user_id=m.user_id
  where a.id=d.alert_id and coalesce(n.push_enabled,true)
  and (m.role='owner' or exists(select 1 from public.member_permissions p where p.membership_id=m.id and p.permission_code='alerts.view'))
  and not exists(select 1 from public.record_hides h where h.store_id=a.store_id and h.user_id=m.user_id and h.kind='alert' and h.record_id=a.id)
 );
 return query with picked as (
  select d.id from public.notification_deliveries d where d.attempts<20 and d.next_attempt_at<=now()
  and (d.status in ('pending','failed') or (d.status='sending' and d.lease_until<now()))
  order by d.queued_at,d.id for update skip locked limit least(greatest(p_limit,1),100)
 ),claimed as (
  update public.notification_deliveries d set status='sending',attempts=attempts+1,lease_until=now()+interval '5 minutes' from picked p where d.id=p.id returning d.*
 ) select d.id,t.token,msg.data->>'title',msg.data->>'body',a.id,d.attempts
 from claimed d join public.device_tokens t on t.id=d.device_id join public.expiration_alerts a on a.id=d.alert_id
 join public.catalog_expiry_entries v on v.id=coalesce(a.batch_id,a.expiry_entry_id) and v.store_id=a.store_id and v.origin=case when a.batch_id is not null then 'stock' else 'expiry' end
 cross join lateral(select public.expiry_notification_message(v.name,a.expiration_date_snapshot,public.store_today(a.store_id)) as data) msg;
end $$;


notify pgrst,'reload schema';

COMMIT;
