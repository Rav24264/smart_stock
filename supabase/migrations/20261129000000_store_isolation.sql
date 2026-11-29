BEGIN;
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

COMMIT;
