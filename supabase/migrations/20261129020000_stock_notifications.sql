BEGIN;
-- Extend the existing audited alert/delivery pipeline; no new tenant tables.
alter table public.expiration_alerts add column kind text not null default 'expiry'
 check(kind in ('expiry','low_stock','out_of_stock'));
alter table public.expiration_alerts add column product_id uuid;
alter table public.expiration_alerts add column resolved_at timestamptz;
alter table public.expiration_alerts add constraint alert_product_tenant_fk
 foreign key(product_id,store_id) references public.products(id,store_id);
alter table public.expiration_alerts alter column expiration_date_snapshot drop not null;
alter table public.expiration_alerts drop constraint alert_one_source;
alter table public.expiration_alerts add constraint alert_one_source check(
 (kind='expiry' and product_id is null and (batch_id is null)<>(expiry_entry_id is null) and expiration_date_snapshot is not null)
 or (kind in ('low_stock','out_of_stock') and product_id is not null and batch_id is null and expiry_entry_id is null and expiration_date_snapshot is null));
create unique index stock_alert_current_unique on public.expiration_alerts(product_id,kind)
 where kind<>'expiry' and resolved_at is null;

create view public.current_stock_levels with(security_invoker=true) as
 select p.id,p.store_id,p.name,p.minimum_stock,p.status,
 coalesce((select sum(b.remaining_quantity) from public.inventory_batches b
  where b.product_id=p.id and b.store_id=p.store_id and b.deleted_at is null
   and b.expiration_date>=public.store_today(p.store_id)),0)::bigint as quantity,
 exists(select 1 from public.inventory_batches b where b.product_id=p.id and b.store_id=p.store_id) as received
 from public.products p join public.stores s on s.id=p.store_id and s.lifecycle='active';
revoke all on public.current_stock_levels from public,anon,authenticated;
grant select on public.current_stock_levels to service_role;

create function public.stock_notification_message(p_name text,p_quantity bigint,p_minimum integer) returns jsonb
language sql immutable set search_path='' as $$
 select jsonb_build_object('title',case when p_quantity=0 then 'نفد المخزون: ' else 'انخفاض المخزون: ' end||p_name,
  'body','المنتج: '||p_name||E'\nالكمية المتاحة للبيع: '||p_quantity::text||E' وحدة\nحد التنبيه: '||p_minimum::text||' وحدات');
$$;
create function public.refresh_stock_alert(p_store uuid,p_product uuid) returns void
language plpgsql security definer set search_path='' as $$
declare v record;v_kind text;v_id uuid;v_message jsonb;
begin
 if not public.store_access_enabled(p_store) then return;end if;
 perform pg_advisory_xact_lock(hashtextextended(p_product::text,190110));
 select * into v from public.current_stock_levels where id=p_product and store_id=p_store;
 if found and v.status='active' and v.received and v.quantity<=v.minimum_stock then
  v_kind:=case when v.quantity=0 then 'out_of_stock' else 'low_stock' end;
 end if;
 update public.expiration_alerts set resolved_at=now() where product_id=p_product and store_id=p_store
  and kind<>'expiry' and resolved_at is null and kind is distinct from v_kind;
 if v_kind is null then return;end if;
 v_message:=public.stock_notification_message(v.name,v.quantity,v.minimum_stock);
 insert into public.expiration_alerts(store_id,product_id,kind,stage,title,body)
 values(p_store,p_product,v_kind,0,v_message->>'title',v_message->>'body')
 on conflict(product_id,kind) where kind<>'expiry' and resolved_at is null do nothing returning id into v_id;
 update public.expiration_alerts set title=v_message->>'title',body=v_message->>'body'
  where product_id=p_product and store_id=p_store and kind=v_kind and resolved_at is null
  and row(title,body) is distinct from row(v_message->>'title',v_message->>'body');
 if v_id is not null then perform public.request_expiration_dispatch(p_store);end if;
end $$;

create function public.stock_alert_changed() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if tg_table_name='products' then perform public.refresh_stock_alert(new.store_id,new.id);
 else perform public.refresh_stock_alert(new.store_id,new.product_id);end if;
 return new;
end $$;
create trigger stock_low_dispatch after insert or update of remaining_quantity,expiration_date,deleted_at
 on public.inventory_batches for each row execute function public.stock_alert_changed();
create trigger product_stock_alert_changed after update of minimum_stock,status,name on public.products
 for each row execute function public.stock_alert_changed();

create view public.current_notification_alerts with(security_invoker=true) as
 select a.* from public.expiration_alerts a where a.kind='expiry'
  and exists(select 1 from public.current_expiration_alerts e where e.id=a.id)
 union all
 select a.* from public.expiration_alerts a join public.current_stock_levels s on s.id=a.product_id and s.store_id=a.store_id
 where a.kind<>'expiry' and a.resolved_at is null and s.status='active' and s.received
  and a.kind=case when s.quantity=0 then 'out_of_stock' when s.quantity<=s.minimum_stock then 'low_stock' else '' end;
revoke all on public.current_notification_alerts from public,anon,authenticated;
grant select on public.current_notification_alerts to service_role;

alter function public.enqueue_expiration_alerts() rename to enqueue_expiration_only;
revoke all on function public.enqueue_expiration_only() from public,anon,authenticated,service_role;
create function public.enqueue_expiration_alerts() returns integer
language plpgsql security definer set search_path='' as $$
declare v_count integer;p record;
begin
 v_count:=public.enqueue_expiration_only();
 -- Minute polling also detects batches that expired without a write.
 for p in select s.id,s.store_id from public.current_stock_levels s
  where (s.received and s.status='active' and s.quantity<=s.minimum_stock)
   or exists(select 1 from public.expiration_alerts a where a.product_id=s.id and a.store_id=s.store_id and a.kind<>'expiry' and a.resolved_at is null)
  order by s.id loop
  perform public.refresh_stock_alert(p.store_id,p.id);
 end loop;
 insert into public.notification_deliveries(alert_id,device_id)
 select a.id,t.id from public.current_notification_alerts a
 join public.store_memberships m on m.store_id=a.store_id and m.active and m.deleted_at is null
 join public.device_tokens t on t.user_id=m.user_id left join public.notification_preferences n on n.user_id=m.user_id
 where a.kind<>'expiry' and coalesce(n.push_enabled,true) and (m.role='owner' or exists(
  select 1 from public.member_permissions mp where mp.membership_id=m.id and mp.permission_code='alerts.view'))
 and not exists(select 1 from public.record_hides h where h.store_id=a.store_id and h.user_id=m.user_id and h.kind='alert' and h.record_id=a.id)
 on conflict(alert_id,device_id) do update set status='pending',attempts=0,next_attempt_at=now(),lease_until=null,last_error=null,queued_at=now()
 where public.notification_deliveries.status='cancelled' and public.notification_deliveries.sent_at is null;
 return v_count;
end $$;
revoke all on function public.stock_notification_message(text,bigint,integer),public.refresh_stock_alert(uuid,uuid),
 public.stock_alert_changed(),public.enqueue_expiration_alerts() from public,anon,authenticated,service_role;
grant execute on function public.enqueue_expiration_alerts() to service_role;

create or replace function public.claim_deliveries(p_limit integer default 50) returns table(delivery_id uuid,token text,title text,body text,alert_id uuid,attempt integer) language plpgsql security definer set search_path='' as $$
begin
 update public.notification_deliveries d set status='cancelled',lease_until=null
 where d.status in ('pending','failed','sending') and not exists(
  select 1 from public.current_notification_alerts a join public.device_tokens t on t.id=d.device_id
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
 left join public.catalog_expiry_entries v on v.id=coalesce(a.batch_id,a.expiry_entry_id) and v.store_id=a.store_id and v.origin=case when a.batch_id is not null then 'stock' else 'expiry' end
 left join public.current_stock_levels s on s.id=a.product_id and s.store_id=a.store_id
 cross join lateral(select case when a.kind='expiry' then public.expiry_notification_message(v.name,a.expiration_date_snapshot,public.store_today(a.store_id)) else public.stock_notification_message(s.name,s.quantity,s.minimum_stock) end as data) msg;
end $$;



create function public.claim_notification_deliveries(p_limit integer default 50)
returns table(delivery_id uuid,token text,title text,body text,alert_id uuid,attempt integer,kind text)
language sql security definer set search_path='' as $$
 select c.*,a.kind from public.claim_deliveries(p_limit)c join public.expiration_alerts a on a.id=c.alert_id;
$$;
revoke all on function public.claim_notification_deliveries(integer) from public,anon,authenticated;
grant execute on function public.claim_notification_deliveries(integer) to service_role;
notify pgrst,'reload schema';

COMMIT;
