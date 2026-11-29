BEGIN;
-- Additive upgrade: existing stock, sales and applied migrations are preserved.
alter table public.products add column if not exists details jsonb not null default '{}'::jsonb;
alter table public.inventory_batches add column if not exists production_date date;
alter table public.inventory_batches add column if not exists notes text not null default '';
alter table public.inventory_batches add constraint batch_production_before_expiry check(production_date is null or production_date<=expiration_date);
alter table public.inventory_batches add constraint batch_notes_length check(length(notes)<=4000);

create function public.valid_product_details(p_details jsonb) returns boolean language sql immutable set search_path='' as $$
 select jsonb_typeof(p_details)='object' and octet_length(p_details::text)<=30000
 and not exists(select 1 from jsonb_each(p_details) e where e.key not in ('manufacturer','country','ingredients','allergens','nutrition','storage','pack_size') or jsonb_typeof(e.value)<>'string' or length(e.value#>>'{}')>4000);
$$;
alter table public.products add constraint product_details_valid check(public.valid_product_details(details));
create function public.save_product_v2(p_store uuid,p_product uuid,p_data jsonb) returns uuid language plpgsql security definer set search_path='' as $$
declare v_id uuid; v_details jsonb:=coalesce(p_data->'details','{}'::jsonb);
begin
 if not public.valid_product_details(v_details) then raise exception 'تفاصيل الصنف غير صالحة'; end if;
 v_id:=public.save_product(p_store,p_product,p_data);
 update public.products set details=v_details where id=v_id and store_id=p_store;
 insert into public.audit_logs(store_id,actor_id,action,entity_id) values(p_store,auth.uid(),'product.details',v_id);
 return v_id;
end $$;
create function public.add_batch_v2(p_store uuid,p_product uuid,p_quantity integer,p_expiration date,p_supplier text default null,p_production date default null,p_notes text default '') returns uuid language plpgsql security definer set search_path='' as $$
declare v_id uuid;
begin
 if p_production>p_expiration or length(coalesce(p_notes,''))>4000 then raise exception 'تحقق من تاريخ الإنتاج والملاحظات'; end if;
 v_id:=public.add_batch(p_store,p_product,p_quantity,p_expiration,p_supplier);
 update public.inventory_batches set production_date=p_production,notes=coalesce(p_notes,'') where id=v_id and store_id=p_store;
 insert into public.audit_logs(store_id,actor_id,action,entity_id,details) values(p_store,auth.uid(),'batch.metadata',v_id,jsonb_build_object('production_date',p_production));
 return v_id;
end $$;

create table public.expiry_entries (
 id uuid primary key, store_id uuid not null references public.stores,
 barcode text not null check(length(trim(barcode)) between 1 and 100),
 name text not null check(length(trim(name)) between 2 and 160),
 production_date date, expiration_date date not null,
 batch_number text not null default '' check(length(batch_number)<=160),
 notes text not null default '' check(length(notes)<=4000),
 details jsonb not null default '{}' check(public.valid_product_details(details)),
 version bigint not null default 1 check(version>0), deleted boolean not null default false,
 updated_by uuid not null references public.profiles, updated_at timestamptz not null default now(),
 check(production_date is null or production_date<=expiration_date)
);
create index expiry_entries_store_date on public.expiry_entries(store_id,expiration_date,id);
create index expiry_entries_store_barcode on public.expiry_entries(store_id,barcode);
create table public.expiry_operations (
 operation uuid primary key, store_id uuid not null references public.stores,
 actor_id uuid not null references public.profiles, request jsonb not null, result jsonb not null,
 created_at timestamptz not null default now()
);
alter table public.expiry_entries enable row level security;
alter table public.expiry_operations enable row level security;
revoke all on public.expiry_entries,public.expiry_operations from anon,authenticated;
grant select on public.expiry_entries to authenticated;
create policy expiry_read on public.expiry_entries for select to authenticated using(public.has_permission(store_id,'products.view'));

create function public.check_expiry_access(p_store uuid) returns boolean language plpgsql security definer set search_path='' as $$
begin perform public.require_permission(p_store,'products.view'); return true; end $$;
create function public.sync_expiry_entry(p_store uuid,p_id uuid,p_operation uuid,p_expected bigint,p_data jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare v_old public.expiry_entries; v_done public.expiry_operations; v_result jsonb; v_request jsonb;
begin
 perform public.require_permission(p_store,'products.view');
 if p_id is null or p_operation is null or p_expected is null or p_expected<0 or octet_length(p_data::text)>40000 then raise exception 'طلب مزامنة غير صالح'; end if;
 -- All writers serialize on the record ID, including first creation.
 perform pg_advisory_xact_lock(hashtextextended(p_id::text,192410));
 select * into v_old from public.expiry_entries where id=p_id for update;
 if found and v_old.store_id<>p_store then raise exception 'السجل غير متاح' using errcode='42501'; end if;
 v_request:=jsonb_build_object('id',p_id,'expected',p_expected,'data',p_data);
 select * into v_done from public.expiry_operations where operation=p_operation;
 if found then
  if v_done.store_id<>p_store or v_done.actor_id<>auth.uid() or v_done.request<>v_request then raise exception 'لا يمكن إعادة استخدام مفتاح المزامنة'; end if;
  return v_done.result;
 end if;
 perform public.require_permission(p_store,case when v_old.id is null and not coalesce((p_data->>'deleted')::boolean,false) then 'batches.add' else 'products.edit' end);
 if coalesce(v_old.version,0)<>p_expected then raise exception 'يوجد تعديل أحدث على جهاز آخر' using errcode='40001'; end if;
 insert into public.expiry_entries(id,store_id,barcode,name,production_date,expiration_date,batch_number,notes,details,version,deleted,updated_by)
 values(p_id,p_store,trim(p_data->>'barcode'),trim(p_data->>'name'),nullif(p_data->>'production_date','')::date,(p_data->>'expiration_date')::date,
  coalesce(p_data->>'batch_number',''),coalesce(p_data->>'notes',''),coalesce(p_data->'details','{}'),p_expected+1,coalesce((p_data->>'deleted')::boolean,false),auth.uid())
 on conflict(id) do update set barcode=excluded.barcode,name=excluded.name,production_date=excluded.production_date,expiration_date=excluded.expiration_date,
 batch_number=excluded.batch_number,notes=excluded.notes,details=excluded.details,version=excluded.version,deleted=excluded.deleted,updated_by=excluded.updated_by,updated_at=now()
 returning to_jsonb(expiry_entries.*) into v_result;
 insert into public.expiry_operations(operation,store_id,actor_id,request,result) values(p_operation,p_store,auth.uid(),v_request,v_result);
 insert into public.audit_logs(store_id,actor_id,action,entity_id,details) values(p_store,auth.uid(),'expiry.sync',p_id,jsonb_build_object('version',p_expected+1,'deleted',coalesce((p_data->>'deleted')::boolean,false)));
 return v_result;
end $$;
revoke all on function public.valid_product_details(jsonb),public.save_product_v2(uuid,uuid,jsonb),public.add_batch_v2(uuid,uuid,integer,date,text,date,text),public.check_expiry_access(uuid),public.sync_expiry_entry(uuid,uuid,uuid,bigint,jsonb) from public,anon,authenticated;
grant execute on function public.save_product_v2(uuid,uuid,jsonb),public.add_batch_v2(uuid,uuid,integer,date,text,date,text),public.check_expiry_access(uuid),public.sync_expiry_entry(uuid,uuid,uuid,bigint,jsonb) to authenticated;

COMMIT;
