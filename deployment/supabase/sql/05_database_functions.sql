create function public.require_permission(p_store uuid,p_permission text) returns void language plpgsql security definer set search_path='' as $$
begin if not public.has_permission(p_store,p_permission) then raise exception 'غير مصرح بهذه العملية' using errcode='42501'; end if; end $$;

create function public.bootstrap_owner(p_user uuid,p_name text,p_store_name text) returns uuid language plpgsql security definer set search_path='' as $$
declare v_store uuid; v_email text;
begin
 perform pg_advisory_xact_lock(71892021);
 if exists(select 1 from public.stores) then raise exception 'تم تأسيس المتجر مسبقًا'; end if;
 select email into strict v_email from auth.users where id=p_user;
 insert into public.profiles(id,full_name,email) values(p_user,p_name,v_email);
 insert into public.stores(name) values(p_store_name) returning id into v_store;
 insert into public.store_memberships(store_id,user_id,role) values(v_store,p_user,'owner');
 insert into public.store_settings(store_id) values(v_store);
 insert into public.audit_logs(store_id,actor_id,action) values(v_store,p_user,'owner.bootstrap');
 return v_store;
end $$;

create function public.save_product(p_store uuid,p_product uuid,p_data jsonb) returns uuid language plpgsql security definer set search_path='' as $$
declare v_id uuid; v_category uuid;
begin
 perform public.require_permission(p_store,case when p_product is null then 'products.add' else 'products.edit' end);
 if nullif(trim(p_data->>'category'),'') is not null then
  insert into public.categories(store_id,name) values(p_store,trim(p_data->>'category')) on conflict(store_id,name) do update set name=excluded.name returning id into v_category;
 end if;
 if p_product is null then
  insert into public.products(store_id,barcode,name,category_id,description,selling_price,purchase_cost,minimum_stock,image_path)
  values(p_store,trim(p_data->>'barcode'),trim(p_data->>'name'),v_category,coalesce(p_data->>'description',''),(p_data->>'selling_price')::numeric,nullif(p_data->>'purchase_cost','')::numeric,(p_data->>'minimum_stock')::integer,nullif(p_data->>'image_path','')) returning id into v_id;
 else
  update public.products set barcode=trim(p_data->>'barcode'),name=trim(p_data->>'name'),category_id=v_category,
   description=coalesce(p_data->>'description',''),selling_price=(p_data->>'selling_price')::numeric,purchase_cost=nullif(p_data->>'purchase_cost','')::numeric,
   minimum_stock=(p_data->>'minimum_stock')::integer,status=coalesce(p_data->>'status','active'),image_path=nullif(p_data->>'image_path','')
  where id=p_product and store_id=p_store returning id into v_id;
  if v_id is null then raise exception 'المنتج غير موجود'; end if;
 end if;
 if nullif(p_data->>'image_path','') is not null and split_part(p_data->>'image_path','/',1)<>p_store::text then raise exception 'مسار الصورة غير صالح'; end if;
 insert into public.audit_logs(store_id,actor_id,action,entity_id) values(p_store,auth.uid(),'product.save',v_id);
 return v_id;
end $$;

create function public.add_batch(p_store uuid,p_product uuid,p_quantity integer,p_expiration date,p_supplier text default null) returns uuid language plpgsql security definer set search_path='' as $$
declare v_id uuid;
begin
 perform public.require_permission(p_store,'batches.add');
 perform 1 from public.products where id=p_product and store_id=p_store and status='active' for update;
 if not found then raise exception 'المنتج غير موجود أو مؤرشف'; end if;
 if p_quantity is null or p_quantity<=0 or p_expiration is null or p_expiration<public.store_today(p_store) then raise exception 'تحقق من الكمية والصلاحية'; end if;
 insert into public.inventory_batches(store_id,product_id,expiration_date,received_quantity,remaining_quantity,created_by,supplier_batch_number)
 values(p_store,p_product,p_expiration,p_quantity,p_quantity,auth.uid(),nullif(trim(p_supplier),'')) returning id into v_id;
 insert into public.inventory_movements(store_id,product_id,batch_id,kind,quantity,reason,created_by) values(p_store,p_product,v_id,'received',p_quantity,'استلام بضاعة',auth.uid());
 insert into public.audit_logs(store_id,actor_id,action,entity_id,details) values(p_store,auth.uid(),'batch.add',v_id,jsonb_build_object('quantity',p_quantity));
 return v_id;
end $$;

-- A request contains distinct product lines: [{product_id,quantity,batch_id?}].
-- All product locks are acquired in UUID order before batches, across every stock RPC.
create function public.submit_sale(p_store uuid,p_key uuid,p_items jsonb) returns uuid language plpgsql security definer set search_path='' as $$
declare v_sale uuid; v_existing public.sales; line jsonb; prod public.products; batch public.inventory_batches;
 v_need integer; v_take integer; v_item uuid; v_batch uuid; v_total numeric(14,2):=0; v_quantity integer;
begin
 if auth.uid() is null then raise exception 'جلسة غير صالحة' using errcode='42501'; end if;
 if p_key is null or jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items) not between 1 and 100 then raise exception 'سلة غير صالحة'; end if;
 if exists(select 1 from jsonb_array_elements(p_items) a group by a->>'product_id' having count(*)>1) then raise exception 'اجمع كمية المنتج في سطر واحد'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_store::text||p_key::text,0));
 select * into v_existing from public.sales where store_id=p_store and idempotency_key=p_key;
 if found then
  if v_existing.request_payload<>p_items or v_existing.created_by<>auth.uid() then raise exception 'مفتاح البيع مستخدم لطلب مختلف'; end if;
  return v_existing.id;
 end if;
 perform public.require_permission(p_store,'sales.create');
 for prod in select p.* from public.products p where p.store_id=p_store and p.id in(select (a->>'product_id')::uuid from jsonb_array_elements(p_items) a) order by p.id for update loop null; end loop;
 insert into public.sales(store_id,created_by,idempotency_key,request_payload) values(p_store,auth.uid(),p_key,p_items) returning id into v_sale;
 for line in select a from jsonb_array_elements(p_items) a order by a->>'product_id' loop
  v_quantity:=(line->>'quantity')::integer; v_batch:=nullif(line->>'batch_id','')::uuid;
  if v_quantity is null or v_quantity<=0 or v_quantity>1000000 then raise exception 'كمية غير صالحة'; end if;
  select * into prod from public.products where id=(line->>'product_id')::uuid and store_id=p_store and status='active';
  if not found then raise exception 'منتج غير موجود أو مؤرشف'; end if;
  insert into public.sale_items(sale_id,store_id,product_id,product_name,barcode,quantity,unit_price) values(v_sale,p_store,prod.id,prod.name,prod.barcode,v_quantity,prod.selling_price) returning id into v_item;
  v_need:=v_quantity;
  for batch in select * from public.inventory_batches b where b.store_id=p_store and b.product_id=prod.id
    and b.remaining_quantity>0 and b.expiration_date>=public.store_today(p_store) and (v_batch is null or b.id=v_batch)
    order by b.expiration_date,b.id for update loop
   v_take:=least(v_need,batch.remaining_quantity);
   update public.inventory_batches set remaining_quantity=remaining_quantity-v_take where id=batch.id;
   insert into public.sale_batch_allocations(sale_item_id,product_id,store_id,batch_id,quantity) values(v_item,prod.id,p_store,batch.id,v_take);
   insert into public.inventory_movements(store_id,product_id,batch_id,kind,quantity,reason,sale_id,created_by) values(p_store,prod.id,batch.id,'sale',-v_take,'بيع',v_sale,auth.uid());
   v_need:=v_need-v_take; exit when v_need=0;
  end loop;
  if v_need<>0 then raise exception 'المخزون الصالح غير كاف للمنتج: %',prod.name using errcode='P0001'; end if;
  v_total:=v_total+prod.selling_price*v_quantity;
 end loop;
 update public.sales set total=v_total where id=v_sale;
 insert into public.audit_logs(store_id,actor_id,action,entity_id,details) values(p_store,auth.uid(),'sale.create',v_sale,jsonb_build_object('total',v_total));
 return v_sale;
end $$;

create function public.adjust_inventory(p_store uuid,p_batch uuid,p_delta integer,p_kind text,p_reason text) returns void language plpgsql security definer set search_path='' as $$
declare b public.inventory_batches;
begin
 perform public.require_permission(p_store,case when p_kind='correction' then 'inventory.adjust' else 'waste.manage' end);
 if p_kind not in ('correction','damaged','expired','loss') or p_delta is null or p_delta=0 or length(trim(p_reason))<3 then raise exception 'بيانات الحركة غير صالحة'; end if;
 if p_kind<>'correction' and p_delta>0 then raise exception 'التالف يجب أن يخفض المخزون'; end if;
 select * into b from public.inventory_batches where id=p_batch and store_id=p_store;
 if not found then raise exception 'الدفعة غير موجودة'; end if;
 perform 1 from public.products where id=b.product_id for update;
 select * into b from public.inventory_batches where id=p_batch for update;
 if b.remaining_quantity+p_delta<0 then raise exception 'الكمية أكبر من المخزون'; end if;
 update public.inventory_batches set remaining_quantity=remaining_quantity+p_delta,received_quantity=received_quantity+greatest(p_delta,0) where id=b.id;
 insert into public.inventory_movements(store_id,product_id,batch_id,kind,quantity,reason,created_by) values(p_store,b.product_id,b.id,p_kind,p_delta,trim(p_reason),auth.uid());
 insert into public.audit_logs(store_id,actor_id,action,entity_id,details) values(p_store,auth.uid(),'inventory.'||p_kind,b.id,jsonb_build_object('delta',p_delta,'reason',trim(p_reason)));
end $$;

create function public.update_employee(p_store uuid,p_member uuid,p_name text,p_active boolean,p_permissions text[]) returns void language plpgsql security definer set search_path='' as $$
declare v_user uuid;
begin
 if not public.is_owner(p_store) then raise exception 'للمالك فقط' using errcode='42501'; end if;
 select user_id into v_user from public.store_memberships where id=p_member and store_id=p_store and role='employee' for update;
 if v_user is null then raise exception 'حساب الموظف غير موجود'; end if;
 if p_permissions is null then raise exception 'اختر الصلاحيات'; end if;
 update public.profiles set full_name=trim(p_name) where id=v_user;
 update public.store_memberships set active=p_active where id=p_member;
 delete from public.member_permissions where membership_id=p_member;
 insert into public.member_permissions select p_member,code from (select distinct unnest(p_permissions) code) p;
 insert into public.audit_logs(store_id,actor_id,action,entity_id,details) values(p_store,auth.uid(),'employee.update',p_member,jsonb_build_object('active',p_active,'permissions',p_permissions));
end $$;

-- Server-only: revalidate the owner within the membership transaction.
create function public.attach_employee(p_actor uuid,p_store uuid,p_user uuid,p_name text,p_email text,p_permissions text[]) returns uuid language plpgsql security definer set search_path='' as $$
declare v_id uuid;
begin
 perform 1 from public.store_memberships where store_id=p_store and user_id=p_actor and role='owner' and active for update;
 if not found then raise exception 'للمالك فقط'; end if;
 insert into public.profiles(id,full_name,email) values(p_user,trim(p_name),lower(p_email)) on conflict(id) do nothing;
 insert into public.store_memberships(store_id,user_id,role) values(p_store,p_user,'employee') returning id into v_id;
 insert into public.member_permissions select v_id,code from (select distinct unnest(p_permissions) code) p;
 insert into public.audit_logs(store_id,actor_id,action,entity_id) values(p_store,p_actor,'employee.invite',v_id);
 return v_id;
end $$;

create function public.save_settings(p_store uuid,p_name text,p_days integer[]) returns void language plpgsql security definer set search_path='' as $$
begin
 if not public.is_owner(p_store) then raise exception 'للمالك فقط' using errcode='42501'; end if;
 update public.stores set name=trim(p_name) where id=p_store;
 update public.store_settings set expiration_days=(select array_agg(distinct d order by d desc) from unnest(p_days) d) where store_id=p_store;
 insert into public.audit_logs(store_id,actor_id,action) values(p_store,auth.uid(),'settings.update');
end $$;

create function public.register_device(p_token text) returns void language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null or not exists(select 1 from public.store_memberships where user_id=auth.uid() and active) then raise exception 'جلسة غير صالحة'; end if;
 insert into public.device_tokens(user_id,token) values(auth.uid(),p_token) on conflict(token) do update set user_id=excluded.user_id,updated_at=now();
end $$;
create function public.remove_device(p_token text) returns void language sql security definer set search_path='' as $$
 delete from public.device_tokens where user_id=auth.uid() and token=p_token;
$$;
create function public.set_push_preference(p_enabled boolean) returns void language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception 'جلسة غير صالحة'; end if;
 insert into public.notification_preferences(user_id,push_enabled) values(auth.uid(),p_enabled) on conflict(user_id) do update set push_enabled=excluded.push_enabled;
end $$;

create function public.dashboard(p_store uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_result jsonb; v_day date:=public.store_today(p_store);
begin
 perform public.require_permission(p_store,'reports.view');
 select jsonb_build_object(
 'products',(select count(*) from public.products where store_id=p_store and status='active'),
 'stock',(select coalesce(sum(remaining_quantity),0) from public.inventory_batches where store_id=p_store),
 'near_expiry',(select count(*) from public.inventory_batches where store_id=p_store and remaining_quantity>0 and expiration_date between v_day and v_day+30),
 'expired',(select count(*) from public.inventory_batches where store_id=p_store and remaining_quantity>0 and expiration_date<v_day),
 'low_stock',(select count(*) from public.products p where store_id=p_store and status='active' and (select coalesce(sum(remaining_quantity),0) from public.inventory_batches b where b.product_id=p.id and expiration_date>=v_day)<=p.minimum_stock),
 'out_of_stock',(select count(*) from public.products p where store_id=p_store and status='active' and not exists(select 1 from public.inventory_batches b where b.product_id=p.id and remaining_quantity>0 and expiration_date>=v_day)),
 'today_sales',(select coalesce(sum(total),0) from public.sales where store_id=p_store and created_at>=(v_day::timestamp at time zone 'Asia/Riyadh')),
 'week_sales',(select coalesce(sum(total),0) from public.sales where store_id=p_store and created_at>=((v_day-6)::timestamp at time zone 'Asia/Riyadh')),
 'month_sales',(select coalesce(sum(total),0) from public.sales where store_id=p_store and created_at>=(date_trunc('month',v_day::timestamp) at time zone 'Asia/Riyadh')),
 'daily_sales',(select coalesce(jsonb_agg(x order by x.day),'[]') from (select d::date as day,coalesce(sum(s.total),0) as total from generate_series(v_day-6,v_day,'1 day') d left join public.sales s on s.store_id=p_store and (s.created_at at time zone 'Asia/Riyadh')::date=d::date group by d) x)
 ) into v_result;
 return v_result;
end $$;

create function public.enqueue_expiration_alerts() returns integer language plpgsql security definer set search_path='' as $$
declare v_count integer;
begin
 insert into public.expiration_alerts(store_id,batch_id,stage,title,body)
 select b.store_id,b.id,stage.days,'تنبيه صلاحية: '||p.name,'انتهاء '||b.expiration_date::text||' • المتبقي '||b.remaining_quantity::text
 from public.inventory_batches b join public.products p on p.id=b.product_id join public.store_settings s on s.store_id=b.store_id
 cross join lateral(select min(d) days from unnest(s.expiration_days) d where b.expiration_date-public.store_today(b.store_id)<=d) stage
 where b.remaining_quantity>0 and stage.days is not null on conflict(batch_id,stage) do nothing;
 get diagnostics v_count=row_count;
 insert into public.notification_deliveries(alert_id,device_id)
 select a.id,t.id from public.expiration_alerts a join public.inventory_batches b on b.id=a.batch_id
 join public.store_memberships m on m.store_id=a.store_id and m.active
 join public.device_tokens t on t.user_id=m.user_id left join public.notification_preferences n on n.user_id=m.user_id
 where b.remaining_quantity>0 and a.created_at>now()-interval '2 days' and coalesce(n.push_enabled,true)
 and (m.role='owner' or exists(select 1 from public.member_permissions mp where mp.membership_id=m.id and mp.permission_code='alerts.view'))
 on conflict(alert_id,device_id) do nothing;
 return v_count;
end $$;

create function public.claim_deliveries(p_limit integer default 50) returns table(delivery_id uuid,token text,title text,body text,alert_id uuid,attempt integer) language plpgsql security definer set search_path='' as $$
begin
 update public.notification_deliveries d set status='cancelled' from public.expiration_alerts a,public.inventory_batches b,public.device_tokens t
 where d.alert_id=a.id and b.id=a.batch_id and t.id=d.device_id and d.status in ('pending','failed','sending')
 and (b.remaining_quantity=0 or a.created_at<now()-interval '2 days' or not exists(select 1 from public.store_memberships m
 where m.store_id=a.store_id and m.user_id=t.user_id and m.active and (m.role='owner' or exists(select 1 from public.member_permissions mp where mp.membership_id=m.id and mp.permission_code='alerts.view')))
 or exists(select 1 from public.notification_preferences n where n.user_id=t.user_id and not n.push_enabled));
 return query with picked as (
  select d.id from public.notification_deliveries d where d.attempts<5 and d.next_attempt_at<=now()
  and (d.status in ('pending','failed') or (d.status='sending' and d.lease_until<now())) order by d.next_attempt_at for update skip locked limit least(greatest(p_limit,1),100)
 ), claimed as (
  update public.notification_deliveries d set status='sending',attempts=attempts+1,lease_until=now()+interval '5 minutes' from picked where d.id=picked.id returning d.*
 ) select d.id,t.token,a.title,a.body,a.id,d.attempts from claimed d join public.device_tokens t on t.id=d.device_id join public.expiration_alerts a on a.id=d.alert_id;
end $$;
create function public.finish_delivery(p_id uuid,p_attempt integer,p_success boolean,p_error text default null,p_invalid_token boolean default false) returns void language plpgsql security definer set search_path='' as $$
declare v_device uuid;
begin
 update public.notification_deliveries set status=case when p_success then 'sent' else 'failed' end,sent_at=case when p_success then now() else null end,
 last_error=left(p_error,500),next_attempt_at=now()+make_interval(mins=>least(60,power(2,attempts)::integer)),lease_until=null
 where id=p_id and status='sending' and attempts=p_attempt returning device_id into v_device;
 if p_invalid_token and v_device is not null then delete from public.device_tokens where id=v_device; end if;
end $$;

-- PostgreSQL grants EXECUTE to PUBLIC by default. Close it before explicit grants.
revoke execute on all functions in schema public from public,anon,authenticated;
grant execute on function public.has_permission(uuid,text),public.is_owner(uuid),public.is_member(uuid),public.store_today(uuid),public.require_permission(uuid,text) to authenticated;
grant execute on function public.save_product(uuid,uuid,jsonb),public.add_batch(uuid,uuid,integer,date,text),public.submit_sale(uuid,uuid,jsonb),public.adjust_inventory(uuid,uuid,integer,text,text),public.update_employee(uuid,uuid,text,boolean,text[]),public.save_settings(uuid,text,integer[]),public.register_device(text),public.remove_device(text),public.set_push_preference(boolean),public.dashboard(uuid) to authenticated;
grant execute on function public.attach_employee(uuid,uuid,uuid,text,text,text[]),public.enqueue_expiration_alerts(),public.claim_deliveries(integer),public.finish_delivery(uuid,integer,boolean,text,boolean) to service_role;
