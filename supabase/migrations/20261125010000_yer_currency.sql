BEGIN;
-- Preserve actual SAR amounts; activate YER for new prices and sales.
alter table public.products add column selling_currency text not null default 'SAR' check(selling_currency in ('SAR','YER'));
alter table public.products add column purchase_currency text not null default 'SAR' check(purchase_currency in ('SAR','YER'));
alter table public.products add column legacy_sar_selling_price numeric(12,2);
alter table public.products add column legacy_sar_purchase_cost numeric(12,2);
alter table public.products add column price_confirmed boolean not null default false;
update public.products p set selling_currency=s.currency,purchase_currency=s.currency,
 legacy_sar_selling_price=case when s.currency='SAR' then p.selling_price end,
 legacy_sar_purchase_cost=case when s.currency='SAR' then p.purchase_cost end
from public.stores s where s.id=p.store_id;
alter table public.products alter column selling_currency set default 'YER';
alter table public.products alter column purchase_currency set default 'YER';
alter table public.sales add column currency_code text not null default 'SAR' check(currency_code in ('SAR','YER'));
update public.sales s set currency_code=t.currency from public.stores t where t.id=s.store_id;
alter table public.sales alter column currency_code set default 'YER';
alter table public.stores drop constraint stores_currency_check;
alter table public.stores add constraint stores_currency_check check(currency in ('SAR','YER'));
alter table public.stores alter column currency set default 'YER';
alter table public.stores add column currency_revision integer not null default 1;
update public.stores set currency='YER';

alter function public.save_product(uuid,uuid,jsonb) rename to save_product_currency_core;
revoke all on function public.save_product_currency_core(uuid,uuid,jsonb) from public,anon,authenticated,service_role;
create function public.save_product(p_store uuid,p_product uuid,p_data jsonb) returns uuid language plpgsql security definer set search_path='' as $$
begin raise exception 'حدّث التطبيق لتحديد عملة السعر صراحة. لم تتغير أي بيانات.';end $$;
revoke all on function public.save_product(uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.save_product(uuid,uuid,jsonb) to authenticated;
create function public.save_product_v3(p_store uuid,p_product uuid,p_data jsonb) returns uuid language plpgsql security definer set search_path='' as $$
declare v_id uuid;v_old public.products;v_currency text:=p_data->>'selling_currency';v_cost_currency text:=coalesce(p_data->>'purchase_currency','YER');v_details jsonb:=coalesce(p_data->'details','{}');v_price numeric:=(p_data->>'selling_price')::numeric;v_cost numeric:=nullif(p_data->>'purchase_cost','')::numeric;
begin
 perform public.require_permission(p_store,case when p_product is null then 'products.add' else 'products.edit' end);
 if v_currency is null or v_currency not in ('SAR','YER') or v_cost_currency not in ('SAR','YER') or not public.valid_product_details(v_details) then raise exception 'تحقق من عملة السعر وبيانات المنتج';end if;
 if v_price is null or v_price<0 or v_price>9999999999.99 or v_price<>round(v_price,2) or (v_cost is not null and (v_cost<0 or v_cost>9999999999.99 or v_cost<>round(v_cost,2))) then raise exception 'أدخل سعرًا صحيحًا بخانتين عشريتين على الأكثر';end if;
 if p_product is not null then select * into v_old from public.products where id=p_product and store_id=p_store for update;end if;
 if v_old.id is not null and not (p_data?'details') then v_details:=v_old.details;end if;
 if v_currency='SAR' and (v_old.id is null or v_old.selling_currency<>'SAR' or v_old.selling_price is distinct from (p_data->>'selling_price')::numeric) then raise exception 'أدخل سعر البيع الجديد بالريال اليمني. السعر السعودي السابق محفوظ.';end if;
 if v_cost_currency='SAR' and (v_old.id is null or v_old.purchase_currency<>'SAR' or v_old.purchase_cost is distinct from v_cost) then raise exception 'أدخل تكلفة الشراء الجديدة بالريال اليمني. التكلفة السابقة محفوظة.';end if;
 v_id:=public.save_product_currency_core(p_store,p_product,p_data);
 update public.products set selling_currency=v_currency,purchase_currency=v_cost_currency,details=v_details,
 price_confirmed=case when v_currency='YER' and coalesce((p_data->>'confirm_price')::boolean,false) then true else coalesce(v_old.price_confirmed,false) end where id=v_id;
 insert into public.audit_logs(store_id,actor_id,action,entity_id,details) values(p_store,auth.uid(),'product.currency',v_id,jsonb_build_object('currency',v_currency));
 return v_id;
end $$;
create function public.set_product_price_yer(p_store uuid,p_product uuid,p_price numeric) returns void language plpgsql security definer set search_path='' as $$
declare p public.products;
begin
 perform public.require_permission(p_store,'products.edit');
 if p_price is null or p_price<0 or p_price>9999999999.99 or p_price<>round(p_price,2) then raise exception 'أدخل سعرًا صحيحًا بالريال اليمني';end if;
 select * into p from public.products where id=p_product and store_id=p_store for update;
 if not found then raise exception 'المنتج غير متاح' using errcode='42501';end if;
 update public.products set selling_price=p_price,selling_currency='YER',price_confirmed=true where id=p.id;
 insert into public.audit_logs(store_id,actor_id,action,entity_id,details) values(p_store,auth.uid(),'product.price_yer',p.id,jsonb_build_object('previous_price',p.selling_price,'previous_currency',p.selling_currency,'price',p_price,'currency','YER'));
end $$;
revoke all on function public.save_product_v3(uuid,uuid,jsonb),public.set_product_price_yer(uuid,uuid,numeric) from public,anon,authenticated;
grant execute on function public.save_product_v3(uuid,uuid,jsonb),public.set_product_price_yer(uuid,uuid,numeric) to authenticated;

alter function public.submit_sale(uuid,uuid,jsonb) rename to submit_sale_currency_core;
revoke all on function public.submit_sale_currency_core(uuid,uuid,jsonb) from public,anon,authenticated,service_role;
create function public.lookup_sale(p_store uuid,p_key uuid,p_items jsonb) returns uuid language plpgsql security definer set search_path='' as $$
declare s public.sales;
begin
 if auth.uid() is null or p_key is null then raise exception 'جلسة غير صالحة' using errcode='42501';end if;
 perform pg_advisory_xact_lock(hashtextextended(p_store::text||p_key::text,0));
 select * into s from public.sales where store_id=p_store and idempotency_key=p_key;
 if found then
  if s.created_by<>auth.uid() or s.request_payload<>p_items then raise exception 'مفتاح البيع مستخدم لطلب مختلف' using errcode='42501';end if;
  return s.id;
 end if;
 perform public.require_permission(p_store,'sales.create');return null;
end $$;
create function public.submit_sale(p_store uuid,p_key uuid,p_items jsonb) returns uuid language plpgsql security definer set search_path='' as $$
declare v_id uuid;
begin
 v_id:=public.lookup_sale(p_store,p_key,p_items);
 if v_id is not null then return v_id;end if;
 raise exception 'حدّث التطبيق لاستخدام البيع بالريال اليمني. لم يُسجّل طلب جديد.';
end $$;
create function public.submit_sale_v2(p_store uuid,p_key uuid,p_items jsonb,p_currency text) returns uuid language plpgsql security definer set search_path='' as $$
declare v_id uuid;v_currency text;
begin
 if p_currency is null or p_currency not in ('SAR','YER') then raise exception 'عملة الطلب غير صالحة';end if;
 if p_items is null or jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items) not between 1 and 100 then raise exception 'سلة غير صالحة';end if;
 v_id:=public.lookup_sale(p_store,p_key,p_items);
 if v_id is not null then
  if (select currency_code<>p_currency from public.sales where id=v_id) then raise exception 'عملة الطلب لا تطابق العملية المحفوظة';end if;
  return v_id;
 end if;
 perform public.require_permission(p_store,'sales.create');
 select currency into v_currency from public.stores where id=p_store;
 if p_currency is distinct from v_currency then raise exception 'تغيّرت عملة المتجر. راجع أسعار السلة بالريال اليمني.';end if;
 -- Lock the same product rows before checking prices and calling the existing atomic writer.
 perform 1 from public.products p where p.store_id=p_store and p.id in(select (a->>'product_id')::uuid from jsonb_array_elements(p_items) a) order by p.id for update;
 if exists(select 1 from public.products p where p.store_id=p_store and p.id in(select (a->>'product_id')::uuid from jsonb_array_elements(p_items) a) and (p.selling_currency<>p_currency or not p.price_confirmed)) then raise exception 'بعض الأصناف تحتاج تحديد سعرها بالريال اليمني من المالك قبل البيع.';end if;
 v_id:=public.submit_sale_currency_core(p_store,p_key,p_items);
 update public.sales set currency_code=p_currency where id=v_id;
 update public.audit_logs set details=details||jsonb_build_object('currency',p_currency) where entity_id=v_id and store_id=p_store and action='sale.create';
 return v_id;
end $$;
revoke all on function public.lookup_sale(uuid,uuid,jsonb),public.submit_sale(uuid,uuid,jsonb),public.submit_sale_v2(uuid,uuid,jsonb,text) from public,anon,authenticated;
grant execute on function public.lookup_sale(uuid,uuid,jsonb),public.submit_sale(uuid,uuid,jsonb),public.submit_sale_v2(uuid,uuid,jsonb,text) to authenticated;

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
 'today_sales',(select coalesce(sum(total),0) from public.sales where store_id=p_store and currency_code=v_currency and created_at>=(v_day::timestamp at time zone 'Asia/Riyadh')),
 'week_sales',(select coalesce(sum(total),0) from public.sales where store_id=p_store and currency_code=v_currency and created_at>=((v_day-6)::timestamp at time zone 'Asia/Riyadh')),
 'month_sales',(select coalesce(sum(total),0) from public.sales where store_id=p_store and currency_code=v_currency and created_at>=(date_trunc('month',v_day::timestamp) at time zone 'Asia/Riyadh')),
 'daily_sales',(select coalesce(jsonb_agg(x order by x.day),'[]') from (select d::date as day,coalesce(sum(s.total),0) as total from generate_series(v_day-6,v_day,'1 day') d left join public.sales s on s.store_id=p_store and s.currency_code=v_currency and (s.created_at at time zone 'Asia/Riyadh')::date=d::date group by d) x)
 ) into v_result;return v_result;
end $$;
notify pgrst,'reload schema';

COMMIT;
