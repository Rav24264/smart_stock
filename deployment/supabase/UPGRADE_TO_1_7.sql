-- Existing project after the YER upgrade 1.6. Audited deletion and cancellation.
BEGIN;
DO $guard_actions$ BEGIN
if to_regprocedure('public.set_record_deleted(uuid,text,uuid,boolean,text)') is not null then raise exception 'Update 1.7 already applied. Do not repeat.';end if;
if to_regprocedure('public.submit_sale_v2(uuid,uuid,jsonb,text)') is null then raise exception 'Apply UPGRADE_TO_1_6.sql first.';end if;
END $guard_actions$;
-- Reversible visibility and audited stock/sale cancellation. Never erase financial history.
alter table public.stores add column actions_revision integer not null default 1;
alter table public.store_memberships add column deleted_at timestamptz;
alter table public.store_memberships add constraint deleted_member_inactive check(deleted_at is null or not active);
alter table public.inventory_batches add column deleted_at timestamptz;
alter table public.inventory_batches add constraint deleted_batch_empty check(deleted_at is null or remaining_quantity=0);
alter table public.sales add column voided_at timestamptz;
alter table public.sales add column voided_by uuid references public.profiles;
alter table public.sales add column void_reason text;
insert into public.permissions(code) values('sales.void') on conflict do nothing;
create table public.record_hides (
 store_id uuid not null references public.stores,user_id uuid not null references public.profiles,
 kind text not null check(kind in ('alert','movement','audit')),record_id uuid not null,created_at timestamptz not null default now(),
 primary key(store_id,user_id,kind,record_id)
);
alter table public.record_hides enable row level security;
grant select on public.record_hides to authenticated;
create policy record_hides_read on public.record_hides for select to authenticated using(user_id=auth.uid() and public.is_member(store_id));

create function public.void_sale(p_store uuid,p_sale uuid,p_reason text) returns void language plpgsql security definer set search_path='' as $$
declare s public.sales;a record;
begin
 perform public.require_permission(p_store,'sales.void');
 if p_reason is null or length(trim(p_reason)) not between 3 and 300 then raise exception 'اكتب سبب إلغاء البيع';end if;
 select * into s from public.sales where id=p_sale and store_id=p_store for update;
 if not found then raise exception 'عملية البيع غير متاحة' using errcode='42501';end if;
 if s.voided_at is not null then return;end if;
 perform 1 from public.products p where p.store_id=p_store and p.id in(select product_id from public.sale_items where sale_id=s.id) order by p.id for update;
 perform 1 from public.inventory_batches b where b.store_id=p_store and b.id in(select batch_id from public.sale_batch_allocations x join public.sale_items i on i.id=x.sale_item_id where i.sale_id=s.id) order by b.id for update;
 for a in select x.batch_id,x.product_id,sum(x.quantity)::integer as quantity from public.sale_batch_allocations x join public.sale_items i on i.id=x.sale_item_id where i.sale_id=s.id group by x.batch_id,x.product_id loop
  update public.inventory_batches set remaining_quantity=remaining_quantity+a.quantity,deleted_at=null,expiry_hidden=false where id=a.batch_id and store_id=p_store;
  insert into public.inventory_movements(store_id,product_id,batch_id,kind,quantity,reason,sale_id,created_by) values(p_store,a.product_id,a.batch_id,'correction',a.quantity,'إلغاء بيع: '||trim(p_reason),s.id,auth.uid());
 end loop;
 update public.sales set voided_at=now(),voided_by=auth.uid(),void_reason=trim(p_reason) where id=s.id;
 insert into public.audit_logs(store_id,actor_id,action,entity_id,details) values(p_store,auth.uid(),'sale.void',s.id,jsonb_build_object('reason',trim(p_reason),'original_total',s.total,'currency',s.currency_code));
end $$;

create function public.set_record_deleted(p_store uuid,p_kind text,p_id uuid,p_deleted boolean,p_reason text default '') returns void language plpgsql security definer set search_path='' as $$
declare b public.inventory_batches;v_product uuid;v_exists boolean;
begin
 if p_id is null or p_deleted is null then raise exception 'طلب غير صالح';end if;
 if p_kind='product' then
  perform public.require_permission(p_store,'products.edit');
  update public.products set status=case when p_deleted then 'archived' else 'active' end where id=p_id and store_id=p_store;
  if not found then raise exception 'المنتج غير متاح' using errcode='42501';end if;
 elsif p_kind='employee' then
  if not public.is_owner(p_store) then raise exception 'للمالك فقط' using errcode='42501';end if;
  update public.store_memberships set active=false,deleted_at=case when p_deleted then coalesce(deleted_at,now()) else null end where id=p_id and store_id=p_store and role='employee' and user_id<>auth.uid();
  if not found then raise exception 'لا يمكن حذف المالك أو هذا الحساب' using errcode='42501';end if;
 elsif p_kind='batch' then
  perform public.require_permission(p_store,'inventory.adjust');
  if not p_deleted then raise exception 'سجل الكمية الفعلية باستلام دفعة جديدة';end if;
  if length(trim(p_reason)) not between 3 and 300 then raise exception 'اكتب سبب حذف الدفعة';end if;
  select product_id into v_product from public.inventory_batches where id=p_id and store_id=p_store;
  perform 1 from public.products where id=v_product and store_id=p_store for update;
  select * into b from public.inventory_batches where id=p_id and store_id=p_store for update;
  if not found then raise exception 'الدفعة غير متاحة' using errcode='42501';end if;
  if b.deleted_at is not null then return;end if;
  if b.remaining_quantity>0 then
   insert into public.inventory_movements(store_id,product_id,batch_id,kind,quantity,reason,created_by) values(p_store,b.product_id,b.id,'loss',-b.remaining_quantity,'حذف دفعة: '||trim(p_reason),auth.uid());
  end if;
  update public.inventory_batches set remaining_quantity=0,deleted_at=now(),expiry_hidden=true where id=b.id;
 elsif p_kind in ('alert','movement','audit') then
  if p_kind='alert' then
   perform public.require_permission(p_store,'alerts.view');select exists(select 1 from public.expiration_alerts where id=p_id and store_id=p_store) into v_exists;
  elsif p_kind='movement' then
   if not(public.has_permission(p_store,'reports.view') or public.has_permission(p_store,'waste.manage') or public.has_permission(p_store,'inventory.adjust')) then raise exception 'ليس لديك صلاحية' using errcode='42501';end if;
   select exists(select 1 from public.inventory_movements where id=p_id and store_id=p_store) into v_exists;
  else
   if not public.is_owner(p_store) then raise exception 'للمالك فقط' using errcode='42501';end if;
   select exists(select 1 from public.audit_logs where id=p_id and store_id=p_store) into v_exists;
  end if;
  if not v_exists then raise exception 'السجل غير متاح' using errcode='42501';end if;
  if p_deleted then
   insert into public.record_hides(store_id,user_id,kind,record_id) values(p_store,auth.uid(),p_kind,p_id) on conflict do nothing;
   if p_kind='alert' then
    update public.notification_deliveries d set status='cancelled',lease_until=null from public.device_tokens t where d.alert_id=p_id and d.device_id=t.id and t.user_id=auth.uid() and d.status in ('pending','failed');
   end if;
  else delete from public.record_hides where store_id=p_store and user_id=auth.uid() and kind=p_kind and record_id=p_id;end if;
 else raise exception 'نوع السجل غير صالح';end if;
 insert into public.audit_logs(store_id,actor_id,action,entity_id,details) values(p_store,auth.uid(),p_kind||case when p_deleted then '.delete' else '.restore' end,p_id,jsonb_build_object('reason',p_reason));
end $$;
revoke all on function public.void_sale(uuid,uuid,text),public.set_record_deleted(uuid,text,uuid,boolean,text) from public,anon,authenticated;
grant execute on function public.void_sale(uuid,uuid,text),public.set_record_deleted(uuid,text,uuid,boolean,text) to authenticated;

create or replace function public.dashboard(p_store uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_result jsonb;v_day date:=public.store_today(p_store);v_currency text;
begin
 perform public.require_permission(p_store,'reports.view');select currency into v_currency from public.stores where id=p_store;
 select jsonb_build_object(
 'currency',v_currency,
 'products',(select count(*) from public.products where store_id=p_store and status='active'),
 'stock',(select coalesce(sum(remaining_quantity),0) from public.inventory_batches where store_id=p_store),
 'near_expiry',(select count(*) from public.inventory_batches where store_id=p_store and remaining_quantity>0 and expiration_date between v_day and v_day+30),
 'expired',(select count(*) from public.inventory_batches where store_id=p_store and remaining_quantity>0 and expiration_date<v_day),
 'low_stock',(select count(*) from public.products p where store_id=p_store and status='active' and (select coalesce(sum(remaining_quantity),0) from public.inventory_batches b where b.product_id=p.id and expiration_date>=v_day)<=p.minimum_stock),
 'out_of_stock',(select count(*) from public.products p where store_id=p_store and status='active' and not exists(select 1 from public.inventory_batches b where b.product_id=p.id and remaining_quantity>0 and expiration_date>=v_day)),
 'today_sales',(select coalesce(sum(total),0) from public.sales where store_id=p_store and currency_code=v_currency and voided_at is null and created_at>=(v_day::timestamp at time zone 'Asia/Riyadh')),
 'week_sales',(select coalesce(sum(total),0) from public.sales where store_id=p_store and currency_code=v_currency and voided_at is null and created_at>=((v_day-6)::timestamp at time zone 'Asia/Riyadh')),
 'month_sales',(select coalesce(sum(total),0) from public.sales where store_id=p_store and currency_code=v_currency and voided_at is null and created_at>=(date_trunc('month',v_day::timestamp) at time zone 'Asia/Riyadh')),
 'daily_sales',(select coalesce(jsonb_agg(x order by x.day),'[]') from (select d::date as day,coalesce(sum(s.total),0) as total from generate_series(v_day-6,v_day,'1 day') d left join public.sales s on s.store_id=p_store and s.currency_code=v_currency and s.voided_at is null and voided_at is null and (s.created_at at time zone 'Asia/Riyadh')::date=d::date group by d) x)
 ) into v_result;return v_result;
end $$;

create or replace function public.lookup_sale(p_store uuid,p_key uuid,p_items jsonb) returns uuid language plpgsql security definer set search_path='' as $$
declare s public.sales;
begin
 if auth.uid() is null or p_store is null or p_key is null or p_items is null or jsonb_typeof(p_items)<>'array' then raise exception 'جلسة غير صالحة' using errcode='42501';end if;
 perform pg_advisory_xact_lock(hashtextextended(p_store::text||p_key::text,0));
 select * into s from public.sales where store_id=p_store and idempotency_key=p_key;
 if found then
  if s.created_by is distinct from auth.uid() or s.request_payload is distinct from p_items then raise exception 'مفتاح البيع مستخدم لطلب مختلف' using errcode='42501';end if;
  if s.voided_at is not null then raise exception 'هذه العملية ملغاة، وقد أُعيدت كمياتها. ابدأ بيعًا جديدًا إذا لزم.' using errcode='P0002';end if;
  return s.id;
 end if;
 perform public.require_permission(p_store,'sales.create');return null;
end $$;

notify pgrst,'reload schema';

COMMIT;
