BEGIN;
-- Upgrade after 20261121000000_initial. Existing approved memberships are preserved.
create table public.platform_admins (
 user_id uuid primary key references public.profiles(id),
 active boolean not null default true, created_at timestamptz not null default now()
);
create table public.store_applications (
 id uuid primary key default gen_random_uuid(), user_id uuid not null unique references public.profiles(id),
 full_name text not null check(length(trim(full_name)) between 2 and 120),
 email text not null, store_name text not null check(length(trim(store_name)) between 2 and 120),
 status text not null default 'pending' check(status in ('pending','approved','rejected')),
 store_id uuid unique references public.stores(id), decided_by uuid references public.profiles(id),
 decided_at timestamptz, rejection_reason text, created_at timestamptz not null default now(),
 check((status='pending' and store_id is null and decided_by is null and decided_at is null)
 or (status='approved' and store_id is not null and decided_by is not null and decided_at is not null)
 or (status='rejected' and store_id is null and decided_by is not null and decided_at is not null))
);
create index store_applications_status_idx on public.store_applications(status,created_at,id);
create table public.registration_rate_limits (
 scope text primary key check(length(scope) between 1 and 100),
 window_start timestamptz not null default now(), attempts integer not null check(attempts>0)
);
create index registration_window_idx on public.registration_rate_limits(window_start);
alter table public.platform_admins enable row level security;
alter table public.store_applications enable row level security;
alter table public.registration_rate_limits enable row level security;
revoke all on public.platform_admins,public.store_applications,public.registration_rate_limits from public,anon,authenticated;
grant select on public.platform_admins,public.store_applications to authenticated;

create function public.is_platform_admin() returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.platform_admins where user_id=auth.uid() and active);
$$;
create policy platform_admin_self_read on public.platform_admins for select to authenticated using(user_id=auth.uid());
create policy application_read on public.store_applications for select to authenticated using(user_id=auth.uid() or public.is_platform_admin());

-- Only SQL administrators may appoint the first SYSTEM owner. Never callable by the app.
create function public.bootstrap_platform_admin(p_user uuid,p_name text) returns void language plpgsql security definer set search_path='' as $$
declare v_email text;
begin
 perform pg_advisory_xact_lock(71892022);
 if exists(select 1 from public.platform_admins) then raise exception 'تم تأسيس مالك النظام مسبقًا'; end if;
 select email into strict v_email from auth.users where id=p_user;
 insert into public.profiles(id,full_name,email) values(p_user,trim(p_name),v_email) on conflict(id) do nothing;
 insert into public.platform_admins(user_id) values(p_user);
end $$;
-- Retain the legacy signature without allowing the old onboarding flow.
create or replace function public.bootstrap_owner(p_user uuid,p_name text,p_store_name text) returns uuid language plpgsql security definer set search_path='' as $$
begin raise exception 'سجّل المتجر من التطبيق ثم وافق عليه بحساب مالك النظام'; end $$;

create function public.create_store_application(p_user uuid,p_name text,p_store_name text,p_email text) returns uuid language plpgsql security definer set search_path='' as $$
declare v_email text; v_id uuid;
begin
 select email into strict v_email from auth.users where id=p_user;
 if lower(v_email)<>lower(trim(p_email)) then raise exception 'البريد لا يطابق الحساب'; end if;
 if exists(select 1 from public.store_memberships where user_id=p_user) or exists(select 1 from public.platform_admins where user_id=p_user) then raise exception 'الحساب مرتبط بعضوية بالفعل'; end if;
 insert into public.profiles(id,full_name,email) values(p_user,trim(p_name),lower(v_email));
 insert into public.store_applications(user_id,full_name,email,store_name) values(p_user,trim(p_name),lower(v_email),trim(p_store_name)) returning id into v_id;
 return v_id;
end $$;

create function public.review_store_application(p_application uuid,p_approve boolean,p_reason text default null) returns uuid language plpgsql security definer set search_path='' as $$
declare a public.store_applications; v_store uuid;
begin
 perform 1 from public.platform_admins where user_id=auth.uid() and active for share;
 if not found then raise exception 'هذه العملية لمالك النظام فقط' using errcode='42501'; end if;
 if p_approve is null then raise exception 'اختر قرار الطلب'; end if;
 select * into a from public.store_applications where id=p_application for update;
 if not found then raise exception 'الطلب غير موجود'; end if;
 if a.status='approved' and p_approve then return a.store_id; end if;
 if a.status='rejected' and not p_approve then return null; end if;
 if a.status<>'pending' then raise exception 'اتُخذ قرار لهذا الطلب مسبقًا'; end if;
 if p_approve then
  insert into public.stores(name) values(a.store_name) returning id into v_store;
  insert into public.store_settings(store_id) values(v_store);
  insert into public.store_memberships(store_id,user_id,role) values(v_store,a.user_id,'owner');
  update public.store_applications set status='approved',store_id=v_store,decided_by=auth.uid(),decided_at=now() where id=a.id;
  insert into public.audit_logs(store_id,actor_id,action,entity_id,details)
   values(v_store,auth.uid(),'store.approve',a.id,jsonb_build_object('owner_id',a.user_id));
 else
  update public.store_applications set status='rejected',decided_by=auth.uid(),decided_at=now(),rejection_reason=nullif(left(trim(p_reason),500),'') where id=a.id;
 end if;
 return v_store;
end $$;

-- Service-only atomic rate limiter: the public Edge endpoint applies global, IP and email budgets.
create function public.allow_store_registration(p_scope text,p_limit integer,p_minutes integer) returns boolean language plpgsql security definer set search_path='' as $$
declare v_attempts integer;
begin
 if p_limit not between 1 and 1000 or p_minutes not between 1 and 1440 then raise exception 'Invalid registration budget'; end if;
 delete from public.registration_rate_limits where window_start<now()-interval '1 day';
 insert into public.registration_rate_limits(scope,window_start,attempts) values(p_scope,now(),1)
 on conflict(scope) do update set
 attempts=case when registration_rate_limits.window_start<now()-make_interval(mins=>p_minutes) then 1 else registration_rate_limits.attempts+1 end,
 window_start=case when registration_rate_limits.window_start<now()-make_interval(mins=>p_minutes) then now() else registration_rate_limits.window_start end
 returning attempts into v_attempts;
 return v_attempts<=p_limit;
end $$;

revoke execute on function public.is_platform_admin(),public.bootstrap_platform_admin(uuid,text),public.create_store_application(uuid,text,text,text),public.review_store_application(uuid,boolean,text),public.allow_store_registration(text,integer,integer) from public,anon,authenticated,service_role;
grant execute on function public.is_platform_admin(),public.review_store_application(uuid,boolean,text) to authenticated;
grant execute on function public.create_store_application(uuid,text,text,text),public.allow_store_registration(text,integer,integer) to service_role;

COMMIT;
