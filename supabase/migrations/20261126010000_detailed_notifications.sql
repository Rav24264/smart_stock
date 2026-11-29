BEGIN;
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
