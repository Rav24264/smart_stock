BEGIN;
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

COMMIT;
