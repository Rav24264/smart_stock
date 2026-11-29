-- Existing database after 1.9. No prices or stock quantities are changed.
BEGIN;
DO $guard_stock_alerts$ BEGIN
if to_regprocedure('public.claim_notification_deliveries(integer)') is not null then raise exception 'Update 1.10 already applied. Do not repeat.';end if;
if to_regclass('public.notification_dispatch_state') is null then raise exception 'Apply UPGRADE_TO_1_8.sql first.';end if;
END $guard_stock_alerts$;
DO $install_prior_control$ BEGIN
if to_regclass('public.store_purge_jobs') is null then
if to_regprocedure('public.expiry_notification_message(text,date,date)') is null then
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

end if;
-- Additive tenant controls. Existing stores remain active; quantities/history are unchanged.
alter table public.stores add column lifecycle text not null default 'active'
 check(lifecycle in ('active','suspended','deleting'));
alter table public.store_memberships add column display_name text;
update public.store_memberships m set display_name=p.full_name from public.profiles p where p.id=m.user_id;
alter table public.store_memberships add constraint membership_display_name_valid
 check(display_name is null or length(trim(display_name)) between 2 and 120);

-- Shared transaction fence: lifecycle changes/deletion take the exclusive form.
create function public.store_access_enabled(p_store uuid) returns boolean
language plpgsql volatile security definer set search_path='' as $$
begin
 if p_store is null then return false;end if;
 perform pg_advisory_xact_lock_shared(hashtextextended(p_store::text,190029));
 return exists(select 1 from public.stores where id=p_store and lifecycle='active');
end $$;
revoke all on function public.store_access_enabled(uuid) from public,anon,authenticated,service_role;

create or replace function public.has_permission(p_store uuid,p_permission text) returns boolean
language plpgsql volatile security definer set search_path='' as $$
begin
 if not exists(
  select 1 from public.store_memberships m where m.store_id=p_store and m.user_id=auth.uid() and m.active and m.deleted_at is null
  and (m.role='owner' or exists(select 1 from public.member_permissions p where p.membership_id=m.id and p.permission_code=p_permission))) then return false;end if;
 return public.store_access_enabled(p_store);
end $$;
create or replace function public.is_owner(p_store uuid) returns boolean
language plpgsql volatile security definer set search_path='' as $$
begin
 if not exists(select 1 from public.store_memberships where store_id=p_store and user_id=auth.uid() and active and deleted_at is null and role='owner') then return false;end if;
 return public.store_access_enabled(p_store);
end $$;
create or replace function public.is_member(p_store uuid) returns boolean
language plpgsql volatile security definer set search_path='' as $$
begin
 if not exists(select 1 from public.store_memberships where store_id=p_store and user_id=auth.uid() and active and deleted_at is null) then return false;end if;
 return public.store_access_enabled(p_store);
end $$;

-- Per-membership names avoid editing another store's shared Auth identity/profile.
create or replace function public.update_employee(p_store uuid,p_member uuid,p_name text,p_active boolean,p_permissions text[]) returns void
language plpgsql security definer set search_path='' as $$
declare m public.store_memberships;
begin
 if not public.is_owner(p_store) then raise exception 'للمالك فقط' using errcode='42501';end if;
 select * into m from public.store_memberships where id=p_member and store_id=p_store and role='employee' for update;
 if not found then raise exception 'حساب الموظف غير موجود';end if;
 if p_name is null or length(trim(p_name)) not between 2 and 120 or p_active is null or p_permissions is null
  or cardinality(p_permissions)>11 or array_position(p_permissions,null) is not null
  or exists(select 1 from unnest(p_permissions) x where not exists(select 1 from public.permissions where code=x)) then
  raise exception 'تحقق من اسم الموظف وصلاحياته';end if;
 if m.deleted_at is not null and p_active then raise exception 'استعد الموظف أولًا قبل تفعيله';end if;
 update public.store_memberships set display_name=trim(p_name),active=p_active where id=m.id;
 delete from public.member_permissions where membership_id=m.id;
 insert into public.member_permissions select m.id,code from (select distinct unnest(p_permissions) code) p;
 insert into public.audit_logs(store_id,actor_id,action,entity_id,details)
 values(p_store,auth.uid(),'employee.update',m.id,jsonb_build_object('active',p_active,'permissions',p_permissions));
end $$;
create or replace function public.attach_employee(p_actor uuid,p_store uuid,p_user uuid,p_name text,p_email text,p_permissions text[]) returns uuid
language plpgsql security definer set search_path='' as $$
declare v_id uuid;
begin
 if not public.store_access_enabled(p_store) then raise exception 'المتجر غير متاح' using errcode='42501';end if;
 perform 1 from public.store_memberships where store_id=p_store and user_id=p_actor and role='owner' and active and deleted_at is null for update;
 if not found then raise exception 'للمالك فقط' using errcode='42501';end if;
 if p_name is null or length(trim(p_name)) not between 2 and 120 or p_permissions is null or cardinality(p_permissions)>11
  or array_position(p_permissions,null) is not null or exists(select 1 from unnest(p_permissions) x where not exists(select 1 from public.permissions where code=x)) then
  raise exception 'بيانات الموظف غير صالحة';end if;
 insert into public.profiles(id,full_name,email) values(p_user,trim(p_name),lower(p_email)) on conflict(id) do nothing;
 insert into public.store_memberships(store_id,user_id,role,display_name) values(p_store,p_user,'employee',trim(p_name)) returning id into v_id;
 insert into public.member_permissions select v_id,code from (select distinct unnest(p_permissions) code) p;
 insert into public.audit_logs(store_id,actor_id,action,entity_id) values(p_store,p_actor,'employee.invite',v_id);
 return v_id;
end $$;

create function public.get_my_store_membership() returns setof jsonb
language sql stable security definer set search_path='' as $$
 select to_jsonb(m)||jsonb_build_object(
  'active',m.active and m.deleted_at is null and s.lifecycle='active','store_status',s.lifecycle,
  'profiles',to_jsonb(p),'member_permissions',coalesce((select jsonb_agg(jsonb_build_object('permission_code',permission_code)) from public.member_permissions where membership_id=m.id),'[]'::jsonb))
 from public.store_memberships m join public.profiles p on p.id=m.user_id join public.stores s on s.id=m.store_id
 where m.user_id=auth.uid() order by m.created_at,m.id limit 1;
$$;
revoke all on function public.get_my_store_membership() from public,anon,authenticated,service_role;
grant execute on function public.get_my_store_membership() to authenticated;

create or replace function public.register_device(p_token text) returns void
language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null or not exists(select 1 from public.store_memberships m where m.user_id=auth.uid() and public.is_member(m.store_id)) then
  raise exception 'جلسة غير صالحة' using errcode='42501';end if;
 insert into public.device_tokens(user_id,token) values(auth.uid(),p_token)
 on conflict(token) do update set user_id=excluded.user_id,updated_at=now();
end $$;

-- Even an idempotent receipt lookup requires current tenant access. A suspended or
-- removed employee must not keep using an old request key to inspect receipts.
create or replace function public.lookup_sale(p_store uuid,p_key uuid,p_items jsonb) returns uuid
language plpgsql security definer set search_path='' as $$
declare s public.sales;
begin
 perform public.require_permission(p_store,'sales.create');
 if p_key is null or p_items is null or jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items) not between 1 and 100 then
  raise exception 'سلة غير صالحة';end if;
 perform pg_advisory_xact_lock(hashtextextended(p_store::text||p_key::text,0));
 select * into s from public.sales where store_id=p_store and idempotency_key=p_key;
 if found then
  if s.created_by<>auth.uid() or s.request_payload<>p_items then raise exception 'مفتاح البيع مستخدم لطلب مختلف' using errcode='42501';end if;
  if s.voided_at is not null then raise exception 'أُلغيت هذه العملية. ابدأ عملية بيع جديدة.';end if;
  return s.id;
 end if;
 return null;
end $$;

-- Also fence Storage's final metadata INSERT (including previously issued signed uploads).
-- Files are still deleted via Storage API, never by deleting metadata in this migration.
create function public.guard_tenant_image_write() returns trigger
language plpgsql security definer set search_path='' as $$
declare v_store uuid;
begin
 if new.bucket_id<>'product-images' then return new;end if;
 begin v_store:=split_part(new.name,'/',1)::uuid;
 exception when invalid_text_representation then raise exception 'مسار الصورة غير صالح' using errcode='42501';end;
 if split_part(new.name,'/',1)<>v_store::text or position('/' in new.name)=0 then raise exception 'مسار الصورة غير صالح' using errcode='42501';end if;
 if not public.store_access_enabled(v_store) then raise exception 'المتجر غير متاح لرفع الصور' using errcode='42501';end if;
 return new;
end $$;
revoke all on function public.guard_tenant_image_write() from public,anon,authenticated,service_role;
create trigger tenant_image_write_guard before insert or update on storage.objects
for each row execute function public.guard_tenant_image_write();

create or replace view public.current_expiration_alerts with(security_invoker=true) as
 select a.* from public.expiration_alerts a
 join public.catalog_expiry_entries v on v.id=coalesce(a.batch_id,a.expiry_entry_id) and v.store_id=a.store_id and v.origin=case when a.batch_id is not null then 'stock' else 'expiry' end
 join public.store_settings s on s.store_id=a.store_id join public.stores st on st.id=a.store_id and st.lifecycle='active'
 where not v.deleted and a.expiration_date_snapshot=v.expiration_date
 and a.stage=(select min(d) from unnest(s.expiration_days) d where v.expiration_date-public.store_today(v.store_id)<=d);

create or replace function public.enqueue_expiration_alerts() returns integer language plpgsql security definer set search_path='' as $$
declare v_count integer;v_more integer;
begin
 insert into public.expiration_alerts(store_id,batch_id,stage,expiration_date_snapshot,title,body)
 select v.store_id,v.id,stage.days,v.expiration_date,public.expiry_notification_message(v.name,v.expiration_date,public.store_today(v.store_id))->>'title',public.expiry_notification_message(v.name,v.expiration_date,public.store_today(v.store_id))->>'body'
 from public.catalog_expiry_entries v join public.store_settings s on s.store_id=v.store_id join public.stores st on st.id=v.store_id and st.lifecycle='active'
 cross join lateral(select min(d) days from unnest(s.expiration_days) d where v.expiration_date-public.store_today(v.store_id)<=d) stage
 where v.origin='stock' and not v.deleted and stage.days is not null on conflict(batch_id,stage,expiration_date_snapshot) do nothing;
 get diagnostics v_count=row_count;
 insert into public.expiration_alerts(store_id,expiry_entry_id,stage,expiration_date_snapshot,title,body)
 select v.store_id,v.id,stage.days,v.expiration_date,public.expiry_notification_message(v.name,v.expiration_date,public.store_today(v.store_id))->>'title',public.expiry_notification_message(v.name,v.expiration_date,public.store_today(v.store_id))->>'body'
 from public.catalog_expiry_entries v join public.store_settings s on s.store_id=v.store_id join public.stores st on st.id=v.store_id and st.lifecycle='active'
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

-- Permanent deletion is a separate, SYSTEM-owner-only operation. Ordinary archive/void
-- functions retain their history. Jobs deliberately have no FK to the deleted store.
create table public.store_purge_jobs (
 id uuid primary key default gen_random_uuid(),store_id uuid not null unique,
 store_name text,requested_by uuid not null references public.profiles,
 stage text not null default 'storage' check(stage in ('storage','database','accounts','complete')),
 lease_token uuid,lease_until timestamptz,last_error text,
 objects_removed bigint not null default 0,accounts_removed integer not null default 0,accounts_retained integer not null default 0,
 created_at timestamptz not null default now(),completed_at timestamptz,
 check((lease_token is null)=(lease_until is null))
);
create table public.store_purge_accounts (
 job_id uuid not null references public.store_purge_jobs on delete cascade,user_id uuid not null,
 state text not null default 'pending' check(state in ('pending','deleting','removed','retained')),
 primary key(job_id,user_id)
);
create index store_purge_accounts_user_idx on public.store_purge_accounts(user_id);
alter table public.store_purge_jobs enable row level security;
alter table public.store_purge_accounts enable row level security;
revoke all on public.store_purge_jobs,public.store_purge_accounts from public,anon,authenticated,service_role;
grant select on public.store_purge_jobs to authenticated;
create policy purge_job_admin_read on public.store_purge_jobs for select to authenticated using(public.is_platform_admin());

create function public.platform_stores() returns setof jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if not public.is_platform_admin() then raise exception 'لمالك النظام فقط' using errcode='42501';end if;
 return query select listing.data from (
 select jsonb_build_object('id',s.id,'name',s.name,'lifecycle',s.lifecycle,'created_at',s.created_at,
  'owner_name',p.full_name,'owner_email',p.email,
  'employees',(select count(*) from public.store_memberships where store_id=s.id and role='employee' and deleted_at is null),
  'products',(select count(*) from public.products where store_id=s.id),
  'sales',(select count(*) from public.sales where store_id=s.id),
  'job_id',j.id,'stage',j.stage,'last_error',j.last_error) as data
 from public.stores s left join public.store_purge_jobs j on j.store_id=s.id
 left join lateral(select pr.full_name,pr.email from public.store_memberships m join public.profiles pr on pr.id=m.user_id
  where m.store_id=s.id and m.role='owner' order by m.created_at,m.id limit 1) p on true
 union all
 select jsonb_build_object('id',j.store_id,'name',j.store_name,'lifecycle','deleting','created_at',j.created_at,
  'employees',0,'products',0,'sales',0,'job_id',j.id,'stage',j.stage,'last_error',j.last_error)
 from public.store_purge_jobs j where j.stage<>'complete' and not exists(select 1 from public.stores where id=j.store_id)
 ) listing order by listing.data->>'id';
end $$;

create function public.set_store_active(p_store uuid,p_active boolean) returns void
language plpgsql security definer set search_path='' as $$
declare v_status text;
begin
 perform 1 from public.platform_admins where user_id=auth.uid() and active for share;
 if not found then raise exception 'لمالك النظام فقط' using errcode='42501';end if;
 if p_active is null then raise exception 'اختر حالة المتجر';end if;
 perform pg_advisory_xact_lock(hashtextextended(p_store::text,190029));
 select lifecycle into v_status from public.stores where id=p_store for update;
 if not found then raise exception 'المتجر غير موجود';end if;
 if v_status='deleting' then raise exception 'المتجر قيد الحذف النهائي ولا يمكن تفعيله';end if;
 update public.stores set lifecycle=case when p_active then 'active' else 'suspended' end where id=p_store;
 if not p_active then
  update public.notification_deliveries d set status='cancelled',lease_until=null
   from public.expiration_alerts a where a.id=d.alert_id and a.store_id=p_store and d.status in ('pending','failed','sending');
 end if;
 insert into public.audit_logs(store_id,actor_id,action,entity_id) values(p_store,auth.uid(),case when p_active then 'store.resume' else 'store.suspend' end,p_store);
end $$;

-- Snapshot candidate identities before tenant rows disappear, including former staff actors.
create function public.collect_store_purge_accounts(p_job uuid,p_store uuid) returns void
language sql security definer set search_path='' as $$
 insert into public.store_purge_accounts(job_id,user_id)
 select p_job,u from (
  select user_id u from public.store_memberships where store_id=p_store
  union select user_id from public.store_applications where store_id=p_store
  union select created_by from public.inventory_batches where store_id=p_store
  union select created_by from public.sales where store_id=p_store
  union select voided_by from public.sales where store_id=p_store
  union select created_by from public.inventory_movements where store_id=p_store
  union select actor_id from public.audit_logs where store_id=p_store
  union select updated_by from public.expiry_entries where store_id=p_store
  union select actor_id from public.expiry_operations where store_id=p_store
  union select user_id from public.record_hides where store_id=p_store
 ) candidates where u is not null on conflict do nothing;
$$;

create function public.begin_store_purge(p_store uuid,p_confirmation text) returns uuid
language plpgsql security definer set search_path='' as $$
declare v_name text;v_job uuid;
begin
 perform 1 from public.platform_admins where user_id=auth.uid() and active for share;
 if not found then raise exception 'لمالك النظام فقط' using errcode='42501';end if;
 perform pg_advisory_xact_lock(hashtextextended(p_store::text,190029));
 select name into v_name from public.stores where id=p_store for update;
 if not found then raise exception 'المتجر غير موجود؛ حدّث القائمة لمتابعة عملية سابقة';end if;
 if p_confirmation is distinct from v_name then raise exception 'اكتب اسم المتجر كما يظهر لتأكيد الحذف النهائي';end if;
 insert into public.store_purge_jobs(store_id,store_name,requested_by) values(p_store,v_name,auth.uid())
  on conflict(store_id) do nothing;
 select id into strict v_job from public.store_purge_jobs where store_id=p_store;
 update public.stores set lifecycle='deleting' where id=p_store;
 update public.notification_deliveries d set status='cancelled',lease_until=null
  from public.expiration_alerts a where a.id=d.alert_id and a.store_id=p_store and d.status in ('pending','failed','sending');
 perform public.collect_store_purge_accounts(v_job,p_store);
 return v_job;
end $$;

-- Only the Edge Function receives these leases. Each service phase rechecks the actor
-- against platform_admins; a caller-supplied user ID is never trusted by the endpoint.
create function public.claim_store_purge(p_job uuid,p_actor uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare j public.store_purge_jobs;v_token uuid;
begin
 perform 1 from public.platform_admins where user_id=p_actor and active for share;
 if not found then raise exception 'لمالك النظام فقط' using errcode='42501';end if;
 select * into j from public.store_purge_jobs where id=p_job for update;
 if not found then raise exception 'عملية الحذف غير موجودة';end if;
 if j.stage='complete' then return jsonb_build_object('stage','complete','store_id',j.store_id);end if;
 if j.lease_until>clock_timestamp() then return jsonb_build_object('stage',j.stage,'busy',true);end if;
 v_token:=gen_random_uuid();
 update public.store_purge_jobs set lease_token=v_token,lease_until=clock_timestamp()+interval '90 seconds',last_error=null where id=p_job;
 return jsonb_build_object('stage',j.stage,'store_id',j.store_id,'lease',v_token);
end $$;

create function public.lock_store_purge(p_job uuid,p_actor uuid,p_lease uuid) returns public.store_purge_jobs
language plpgsql security definer set search_path='' as $$
declare j public.store_purge_jobs;
begin
 perform 1 from public.platform_admins where user_id=p_actor and active for share;
 if not found then raise exception 'لمالك النظام فقط' using errcode='42501';end if;
 select * into j from public.store_purge_jobs where id=p_job for update;
 if not found or p_lease is null or j.lease_token is distinct from p_lease or j.lease_until<=clock_timestamp() then
  raise exception 'انتهت مهلة عملية الحذف؛ أعد المتابعة' using errcode='40001';end if;
 return j;
end $$;

create function public.store_purge_objects(p_job uuid,p_actor uuid,p_lease uuid) returns setof text
language plpgsql security definer set search_path='' as $$
declare j public.store_purge_jobs;
begin
 j:=public.lock_store_purge(p_job,p_actor,p_lease);
 if j.stage<>'storage' then raise exception 'مرحلة الحذف غير صالحة';end if;
 return query select o.name from storage.objects o where o.bucket_id='product-images'
  and starts_with(lower(o.name),j.store_id::text||'/') order by o.name limit 100;
end $$;
create function public.advance_store_purge_storage(p_job uuid,p_actor uuid,p_lease uuid,p_removed integer) returns text
language plpgsql security definer set search_path='' as $$
declare j public.store_purge_jobs;
begin
 j:=public.lock_store_purge(p_job,p_actor,p_lease);
 if j.stage<>'storage' or p_removed is null or p_removed not between 0 and 100 then raise exception 'مرحلة الحذف غير صالحة';end if;
 update public.store_purge_jobs set objects_removed=objects_removed+p_removed where id=p_job;
 if not exists(select 1 from storage.objects where bucket_id='product-images' and starts_with(lower(name),j.store_id::text||'/')) then
  update public.store_purge_jobs set stage='database' where id=p_job;return 'database';
 end if;
 return 'storage';
end $$;

create function public.purge_store_database(p_job uuid,p_actor uuid,p_lease uuid) returns void
language plpgsql security definer set search_path='' as $$
declare j public.store_purge_jobs;v_store uuid;
begin
 j:=public.lock_store_purge(p_job,p_actor,p_lease);v_store:=j.store_id;
 if j.stage<>'database' then raise exception 'مرحلة الحذف غير صالحة';end if;
 perform pg_advisory_xact_lock(hashtextextended(v_store::text,190029));
 if not exists(select 1 from public.stores where id=v_store and lifecycle='deleting')
  or exists(select 1 from storage.objects where bucket_id='product-images' and starts_with(lower(name),v_store::text||'/')) then
  raise exception 'يجب إتمام حذف ملفات المتجر أولًا';end if;
 perform public.collect_store_purge_accounts(p_job,v_store);
 -- Explicit dependency order. An unknown future FK aborts this whole transaction.
 delete from public.notification_deliveries where alert_id in(select id from public.expiration_alerts where store_id=v_store);
 delete from public.expiration_alerts where store_id=v_store;
 delete from public.sale_batch_allocations where store_id=v_store;
 delete from public.inventory_movements where store_id=v_store;
 delete from public.sale_items where store_id=v_store;
 delete from public.sales where store_id=v_store;
 delete from public.expiry_operations where store_id=v_store;
 delete from public.expiry_entries where store_id=v_store;
 delete from public.inventory_batches where store_id=v_store;
 delete from public.products where store_id=v_store;
 delete from public.categories where store_id=v_store;
 delete from public.record_hides where store_id=v_store;
 delete from public.member_permissions where membership_id in(select id from public.store_memberships where store_id=v_store);
 delete from public.store_memberships where store_id=v_store;
 delete from public.store_settings where store_id=v_store;
 delete from public.notification_dispatch_state where store_id=v_store;
 delete from public.store_applications where store_id=v_store;
 delete from public.audit_logs where store_id=v_store;
 delete from public.stores where id=v_store;
 update public.store_purge_jobs set stage='accounts' where id=p_job;
end $$;

-- Block assignment while an exclusive Auth identity is being purged. Shared users
-- are retained; their memberships, credentials, preferences and devices are untouched.
create function public.guard_purging_identity() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if exists(select 1 from public.store_purge_accounts a join public.store_purge_jobs j on j.id=a.job_id
  where a.user_id=new.user_id and a.state in ('pending','deleting') and j.stage<>'complete') then
  raise exception 'الحساب قيد المراجعة ضمن حذف متجر؛ أعد المحاولة بعد اكتمال العملية' using errcode='42501';end if;
 return new;
end $$;
create trigger membership_purge_guard before insert or update of user_id,store_id on public.store_memberships
 for each row execute function public.guard_purging_identity();

create function public.prepare_store_purge_accounts(p_job uuid,p_actor uuid,p_lease uuid) returns setof uuid
language plpgsql security definer set search_path='' as $$
declare j public.store_purge_jobs;a record;v_shared boolean;
begin
 j:=public.lock_store_purge(p_job,p_actor,p_lease);
 if j.stage<>'accounts' then raise exception 'مرحلة الحذف غير صالحة';end if;
 for a in select * from public.store_purge_accounts where job_id=p_job and state in ('pending','deleting') order by user_id limit 4 for update loop
  -- Lock the profile before checking references. A concurrent FK writer must wait,
  -- and then fails if the profile was removed (no check-then-delete race).
  perform 1 from public.profiles where id=a.user_id for update;
  v_shared:=exists(select 1 from public.platform_admins where user_id=a.user_id)
   or exists(select 1 from public.store_memberships where user_id=a.user_id)
   or exists(select 1 from public.store_applications where user_id=a.user_id or decided_by=a.user_id)
   or exists(select 1 from public.store_purge_jobs where requested_by=a.user_id)
   or exists(select 1 from public.notification_deliveries d join public.device_tokens t on t.id=d.device_id where t.user_id=a.user_id)
   or exists(select 1 from storage.objects o where coalesce(to_jsonb(o)->>'owner_id',to_jsonb(o)->>'owner')=a.user_id::text);
  if v_shared then
   update public.store_purge_accounts set state='retained' where job_id=p_job and user_id=a.user_id;
  else
   begin
    delete from public.notification_preferences where user_id=a.user_id;
    delete from public.device_tokens where user_id=a.user_id;
    delete from public.profiles where id=a.user_id;
    update public.store_purge_accounts set state='deleting' where job_id=p_job and user_id=a.user_id;
    return next a.user_id;
   exception when foreign_key_violation then
    -- Existing references in any other tenant, including future app tables, win.
    update public.store_purge_accounts set state='retained' where job_id=p_job and user_id=a.user_id;
   end;
  end if;
 end loop;
end $$;
create function public.finish_store_purge_account(p_job uuid,p_actor uuid,p_lease uuid,p_user uuid) returns void
language plpgsql security definer set search_path='' as $$
declare j public.store_purge_jobs;
begin
 j:=public.lock_store_purge(p_job,p_actor,p_lease);
 if j.stage<>'accounts' or not exists(select 1 from public.store_purge_accounts where job_id=p_job and user_id=p_user and state='deleting') then
  raise exception 'الحساب خارج عملية الحذف';end if;
 if exists(select 1 from auth.users where id=p_user) then raise exception 'لم يُحذف حساب الدخول بعد';end if;
 update public.store_purge_accounts set state='removed' where job_id=p_job and user_id=p_user;
end $$;
create function public.complete_store_purge(p_job uuid,p_actor uuid,p_lease uuid) returns boolean
language plpgsql security definer set search_path='' as $$
declare j public.store_purge_jobs;
begin
 j:=public.lock_store_purge(p_job,p_actor,p_lease);
 if j.stage<>'accounts' then raise exception 'مرحلة الحذف غير صالحة';end if;
 if exists(select 1 from public.store_purge_accounts where job_id=p_job and state in ('pending','deleting')) then return false;end if;
 if exists(select 1 from public.stores where id=j.store_id)
  or exists(select 1 from storage.objects where bucket_id='product-images' and starts_with(lower(name),j.store_id::text||'/')) then
  raise exception 'لم يكتمل حذف بيانات المتجر';end if;
 update public.store_purge_jobs set stage='complete',completed_at=now(),store_name=null,last_error=null,
  accounts_removed=(select count(*) from public.store_purge_accounts where job_id=p_job and state='removed'),
  accounts_retained=(select count(*) from public.store_purge_accounts where job_id=p_job and state='retained') where id=p_job;
 delete from public.store_purge_accounts where job_id=p_job;
 return true;
end $$;
create function public.release_store_purge(p_job uuid,p_actor uuid,p_lease uuid,p_failed boolean) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform public.lock_store_purge(p_job,p_actor,p_lease);
 update public.store_purge_jobs set lease_token=null,lease_until=null,
  last_error=case when p_failed then 'توقفت العملية قبل اكتمالها. اضغط متابعة الحذف لإعادة المحاولة.' else null end where id=p_job;
end $$;

-- Revoke PostgreSQL's default PUBLIC EXECUTE, including every internal helper.
revoke all on function public.platform_stores(),public.set_store_active(uuid,boolean),public.begin_store_purge(uuid,text),
 public.collect_store_purge_accounts(uuid,uuid),public.claim_store_purge(uuid,uuid),public.lock_store_purge(uuid,uuid,uuid),
 public.store_purge_objects(uuid,uuid,uuid),public.advance_store_purge_storage(uuid,uuid,uuid,integer),
 public.purge_store_database(uuid,uuid,uuid),public.guard_purging_identity(),
 public.prepare_store_purge_accounts(uuid,uuid,uuid),public.finish_store_purge_account(uuid,uuid,uuid,uuid),
 public.complete_store_purge(uuid,uuid,uuid),public.release_store_purge(uuid,uuid,uuid,boolean)
 from public,anon,authenticated,service_role;
grant execute on function public.platform_stores(),public.set_store_active(uuid,boolean),public.begin_store_purge(uuid,text) to authenticated;
grant execute on function public.claim_store_purge(uuid,uuid),public.store_purge_objects(uuid,uuid,uuid),
 public.advance_store_purge_storage(uuid,uuid,uuid,integer),public.purge_store_database(uuid,uuid,uuid),
 public.prepare_store_purge_accounts(uuid,uuid,uuid),public.finish_store_purge_account(uuid,uuid,uuid,uuid),
 public.complete_store_purge(uuid,uuid,uuid),public.release_store_purge(uuid,uuid,uuid,boolean) to service_role;

notify pgrst,'reload schema';

end if;END $install_prior_control$;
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
