create function public.has_permission(p_store uuid,p_permission text) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.store_memberships m where m.store_id=p_store and m.user_id=auth.uid() and m.active
 and (m.role='owner' or exists(select 1 from public.member_permissions mp where mp.membership_id=m.id and mp.permission_code=p_permission)));
$$;
create function public.is_owner(p_store uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.store_memberships where store_id=p_store and user_id=auth.uid() and active and role='owner');
$$;
create function public.is_member(p_store uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.store_memberships where store_id=p_store and user_id=auth.uid() and active);
$$;
create function public.store_today(p_store uuid) returns date language sql stable security definer set search_path='' as $$
 select (now() at time zone timezone)::date from public.stores where id=p_store;
$$;
-- Secure default: no client writes; mutations go through explicitly granted RPCs.
revoke all on all tables in schema public from anon, authenticated;
grant usage on schema public to authenticated,service_role;
grant select on public.store_memberships,public.permissions to service_role;
do $$ declare t text; begin
 foreach t in array array['stores','profiles','store_memberships','permissions','member_permissions','categories','products','inventory_batches','sales','sale_items','sale_batch_allocations','inventory_movements','store_settings','expiration_alerts','notification_preferences','device_tokens','notification_deliveries','audit_logs'] loop
 execute format('alter table public.%I enable row level security',t);
 execute format('grant select on public.%I to authenticated',t);
 end loop;
end $$;
create policy store_read on public.stores for select to authenticated using(public.is_member(id));
create policy profile_read on public.profiles for select to authenticated using(id=auth.uid() or exists(
 select 1 from public.store_memberships m where m.user_id=profiles.id and public.is_owner(m.store_id)));
create policy membership_read on public.store_memberships for select to authenticated using(user_id=auth.uid() or public.is_owner(store_id));
create policy permissions_read on public.permissions for select to authenticated using(true);
create policy member_permissions_read on public.member_permissions for select to authenticated using(exists(
 select 1 from public.store_memberships m where m.id=membership_id and (m.user_id=auth.uid() or public.is_owner(m.store_id))));
create policy category_read on public.categories for select to authenticated using(public.has_permission(store_id,'products.view'));
create policy product_read on public.products for select to authenticated using(public.has_permission(store_id,'products.view'));
create policy batch_read on public.inventory_batches for select to authenticated using(public.has_permission(store_id,'products.view'));
create policy sale_read on public.sales for select to authenticated using(public.has_permission(store_id,'sales.view') or public.has_permission(store_id,'reports.view'));
create policy item_read on public.sale_items for select to authenticated using(public.has_permission(store_id,'sales.view') or public.has_permission(store_id,'reports.view'));
create policy allocation_read on public.sale_batch_allocations for select to authenticated using(public.has_permission(store_id,'sales.view') or public.has_permission(store_id,'reports.view'));
create policy movement_read on public.inventory_movements for select to authenticated using(public.has_permission(store_id,'reports.view') or public.has_permission(store_id,'inventory.adjust') or public.has_permission(store_id,'waste.manage'));
create policy settings_read on public.store_settings for select to authenticated using(public.is_owner(store_id));
create policy alert_read on public.expiration_alerts for select to authenticated using(public.has_permission(store_id,'alerts.view'));
create policy pref_read on public.notification_preferences for select to authenticated using(user_id=auth.uid());
create policy token_read on public.device_tokens for select to authenticated using(user_id=auth.uid());
create policy audit_read on public.audit_logs for select to authenticated using(public.is_owner(store_id));
-- Delivery queue has no client policy; server only.
