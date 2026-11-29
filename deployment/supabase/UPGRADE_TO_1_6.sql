-- Existing project after registration 11. Preserve actual SAR history; new prices and sales use YER.
BEGIN;
DO $install_yer$ BEGIN
if to_regprocedure('public.submit_sale_v2(uuid,uuid,jsonb,text)') is not null then raise exception 'Update 1.6 already applied. Do not repeat.';end if;
if to_regclass('public.expiry_entries') is null then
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

end if;
if to_regclass('public.catalog_expiry_entries') is null then
-- Requires upgrade 12. One product identity per store/barcode; old data retained.
alter table public.products add column catalog_revision bigint not null default 1;
alter table public.products add column expiry_only boolean not null default false;
alter table public.inventory_batches add column expiry_revision bigint not null default 1;
alter table public.inventory_batches add column expiry_hidden boolean not null default false;
alter table public.expiry_entries add column product_id uuid;
alter table public.expiry_entries add column legacy_snapshot jsonb;
update public.expiry_entries e set legacy_snapshot=to_jsonb(e.*);
insert into public.products(store_id,barcode,name,description,selling_price,minimum_stock,details,expiry_only)
select distinct on(e.store_id,e.barcode) e.store_id,e.barcode,e.name,'',0,0,e.details,true
from public.expiry_entries e order by e.store_id,e.barcode,e.updated_at desc,e.id
on conflict(store_id,barcode) do nothing;
-- Pending edits based on different legacy metadata must conflict after linking.
update public.expiry_entries e set product_id=p.id,
 version=e.version+case when row(e.name,e.details) is distinct from row(p.name,p.details) then 1 else 0 end
from public.products p where p.store_id=e.store_id and p.barcode=e.barcode;
alter table public.expiry_entries alter column product_id set not null;
alter table public.expiry_entries add constraint expiry_product_fk foreign key(product_id,store_id) references public.products(id,store_id);
create index expiry_product_index on public.expiry_entries(product_id);
drop policy settings_read on public.store_settings;
create policy settings_read on public.store_settings for select to authenticated using(public.is_member(store_id));

create function public.catalog_product_revision() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if row(new.barcode,new.name,new.description,new.details,new.status) is distinct from row(old.barcode,old.name,old.description,old.details,old.status) then
  new.catalog_revision:=old.catalog_revision+1;
 end if;
 return new;
end $$;
create function public.catalog_product_propagate() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.catalog_revision<>old.catalog_revision then
  update public.inventory_batches set expiry_revision=expiry_revision+1 where product_id=new.id;
  update public.expiry_entries set name=new.name,barcode=new.barcode,details=new.details,version=version+1,updated_at=now() where product_id=new.id;
 end if;
 return new;
end $$;
create function public.catalog_batch_revision() returns trigger language plpgsql set search_path='' as $$
begin new.expiry_revision:=old.expiry_revision+1; return new; end $$;
create trigger catalog_product_version before update on public.products for each row execute function public.catalog_product_revision();
create trigger catalog_product_children after update on public.products for each row execute function public.catalog_product_propagate();
create trigger catalog_batch_version before update on public.inventory_batches for each row execute function public.catalog_batch_revision();
revoke all on function public.catalog_product_revision(),public.catalog_product_propagate(),public.catalog_batch_revision() from public,anon,authenticated;

create view public.catalog_expiry_entries with(security_invoker=true) as
 select b.id,b.store_id,p.id as product_id,p.barcode,p.name,b.production_date,b.expiration_date,
 coalesce(b.supplier_batch_number,'') as batch_number,b.notes,p.details,b.expiry_revision as version,
 (b.expiry_hidden or b.remaining_quantity=0 or p.status='archived') as deleted,
 b.created_by as updated_by,b.created_at as updated_at,'stock'::text as origin,b.remaining_quantity
 from public.inventory_batches b join public.products p on p.id=b.product_id and p.store_id=b.store_id
 union all
 select e.id,e.store_id,p.id,p.barcode,p.name,e.production_date,e.expiration_date,e.batch_number,e.notes,p.details,e.version,
 (e.deleted or p.status='archived'),e.updated_by,e.updated_at,'expiry'::text,null::integer
 from public.expiry_entries e join public.products p on p.id=e.product_id and p.store_id=e.store_id;
grant select on public.catalog_expiry_entries to authenticated;
revoke all on public.catalog_expiry_entries from anon;
create view public.catalog_product_index with(security_invoker=true) as
 select p.id,p.store_id,p.barcode,p.name,p.description,p.details,p.status,
 (exists(select 1 from public.inventory_batches b where b.product_id=p.id) or exists(select 1 from public.expiry_entries e where e.product_id=p.id)) as has_batches
 from public.products p;
grant select on public.catalog_product_index to authenticated;
revoke all on public.catalog_product_index from anon;

create function public.sync_catalog_entry(p_store uuid,p_id uuid,p_operation uuid,p_expected bigint,p_data jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare v_product public.products; v_stock public.inventory_batches; v_expiry public.expiry_entries;
 v_done public.expiry_operations; v_result jsonb; v_request jsonb; v_kind text; v_version bigint; v_new_product boolean:=false;
begin
 perform public.require_permission(p_store,'products.view');
 if p_id is null or p_operation is null or p_expected is null or p_expected<0 or octet_length(p_data::text)>40000 then raise exception 'طلب مزامنة غير صالح'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_operation::text,140001));
 perform pg_advisory_xact_lock(hashtextextended(p_id::text,192410));
 v_request:=jsonb_build_object('id',p_id,'expected',p_expected,'data',p_data);
 select * into v_done from public.expiry_operations where operation=p_operation;
 if found then
  if v_done.store_id<>p_store or v_done.actor_id<>auth.uid() or v_done.request->'id'<>v_request->'id' or v_done.request->'expected'<>v_request->'expected'
   or ((v_done.request->'data')-array['origin','product_id','remaining_quantity'])<>((p_data)-array['origin','product_id','remaining_quantity']) then
   raise exception 'لا يمكن إعادة استخدام مفتاح المزامنة';
  end if;
  return v_done.result;
 end if;
 -- Determine ownership first, then lock the product before either kind of batch.
 select * into v_stock from public.inventory_batches where id=p_id;
 if found then
  if v_stock.store_id<>p_store then raise exception 'السجل غير متاح' using errcode='42501'; end if;
  v_kind:='stock';select * into v_product from public.products where id=v_stock.product_id for update;
 else
  select * into v_expiry from public.expiry_entries where id=p_id;
  if found then
   if v_expiry.store_id<>p_store then raise exception 'السجل غير متاح' using errcode='42501'; end if;
   v_kind:='expiry';select * into v_product from public.products where id=v_expiry.product_id for update;
  else
   if coalesce(p_data->>'origin','expiry')<>'expiry' then raise exception 'لا يمكن إنشاء كمية مخزون من استعادة بيانات الصلاحية'; end if;
   perform public.require_permission(p_store,'batches.add');
   perform pg_advisory_xact_lock(hashtextextended(p_store::text||':'||trim(p_data->>'barcode'),140002));
   select * into v_product from public.products where store_id=p_store and barcode=trim(p_data->>'barcode') for update;
   if not found then
    perform public.require_permission(p_store,'products.add');
    if not public.valid_product_details(coalesce(p_data->'details','{}')) then raise exception 'تفاصيل الصنف غير صالحة'; end if;
    insert into public.products(store_id,barcode,name,selling_price,minimum_stock,details,expiry_only)
    values(p_store,trim(p_data->>'barcode'),trim(p_data->>'name'),0,0,coalesce(p_data->'details','{}'),true) returning * into v_product;
    v_new_product:=true;
   end if;
   v_kind:='new';
  end if;
 end if;
 if v_kind='stock' then select * into v_stock from public.inventory_batches where id=p_id for update;v_version:=v_stock.expiry_revision;
 elsif v_kind='expiry' then select * into v_expiry from public.expiry_entries where id=p_id for update;v_version:=v_expiry.version;
 else v_version:=0;end if;
 if v_kind<>'new' and trim(p_data->>'barcode') is distinct from v_product.barcode then raise exception 'لا يمكن تغيير باركود المنتج من تعديل الدفعة';end if;
 perform public.require_permission(p_store,case when v_kind='new' and not coalesce((p_data->>'deleted')::boolean,false) then 'batches.add' else 'products.edit' end);
 if v_version<>p_expected then raise exception 'يوجد تعديل أحدث على جهاز آخر' using errcode='40001';end if;
 if not public.valid_product_details(coalesce(p_data->'details','{}')) or length(coalesce(p_data->>'notes',''))>4000
  or length(coalesce(p_data->>'batch_number',''))>160 or nullif(p_data->>'production_date','')::date>(p_data->>'expiration_date')::date then raise exception 'تحقق من بيانات الدفعة';end if;
 if v_product.status='archived' and not coalesce((p_data->>'deleted')::boolean,false) then raise exception 'المنتج مؤرشف. أعد تفعيله قبل إضافة الدفعات';end if;
 if v_kind<>'new' then
  if not coalesce((p_data->>'deleted')::boolean,false) and v_product.status='archived' then raise exception 'المنتج مؤرشف. أعد تفعيله قبل إضافة الدفعات';end if;
  update public.products set name=trim(p_data->>'name'),details=coalesce(p_data->'details','{}') where id=v_product.id
   and (name is distinct from trim(p_data->>'name') or details is distinct from coalesce(p_data->'details','{}'));
 end if;
 if v_kind='stock' then
  update public.inventory_batches set production_date=nullif(p_data->>'production_date','')::date,expiration_date=(p_data->>'expiration_date')::date,
    supplier_batch_number=nullif(trim(p_data->>'batch_number'),''),notes=coalesce(p_data->>'notes',''),expiry_hidden=coalesce((p_data->>'deleted')::boolean,false) where id=p_id;
 else
  insert into public.expiry_entries(id,store_id,product_id,barcode,name,production_date,expiration_date,batch_number,notes,details,version,deleted,updated_by)
  values(p_id,p_store,v_product.id,v_product.barcode,v_product.name,nullif(p_data->>'production_date','')::date,(p_data->>'expiration_date')::date,
    coalesce(p_data->>'batch_number',''),coalesce(p_data->>'notes',''),v_product.details,1,coalesce((p_data->>'deleted')::boolean,false),auth.uid())
  on conflict(id) do update set production_date=excluded.production_date,expiration_date=excluded.expiration_date,batch_number=excluded.batch_number,
    notes=excluded.notes,version=public.expiry_entries.version+1,deleted=excluded.deleted,updated_by=auth.uid(),updated_at=now();
 end if;
 select to_jsonb(v) into strict v_result from public.catalog_expiry_entries v where v.id=p_id and v.store_id=p_store;
 insert into public.expiry_operations(operation,store_id,actor_id,request,result) values(p_operation,p_store,auth.uid(),v_request,v_result);
 insert into public.audit_logs(store_id,actor_id,action,entity_id,details) values(p_store,auth.uid(),'catalog.sync',p_id,jsonb_build_object('origin',v_kind,'product_created',v_new_product));
 return v_result;
end $$;
-- Older 1.3 devices use the same canonical writer; their pending operation IDs stay valid.
create or replace function public.sync_expiry_entry(p_store uuid,p_id uuid,p_operation uuid,p_expected bigint,p_data jsonb) returns jsonb language sql security definer set search_path='' as $$
 select public.sync_catalog_entry(p_store,p_id,p_operation,p_expected,p_data);
$$;
revoke all on function public.sync_catalog_entry(uuid,uuid,uuid,bigint,jsonb),public.sync_expiry_entry(uuid,uuid,uuid,bigint,jsonb) from public,anon,authenticated;
grant execute on function public.sync_catalog_entry(uuid,uuid,uuid,bigint,jsonb),public.sync_expiry_entry(uuid,uuid,uuid,bigint,jsonb) to authenticated;

-- One alert pipeline for both existing stock and expiry-only batches.
alter table public.expiration_alerts alter column batch_id drop not null;
alter table public.expiration_alerts add column expiry_entry_id uuid references public.expiry_entries;
alter table public.expiration_alerts add constraint alert_one_source check((batch_id is null)<>(expiry_entry_id is null));
alter table public.expiration_alerts add constraint alert_expiry_stage unique(expiry_entry_id,stage);
create or replace function public.enqueue_expiration_alerts() returns integer language plpgsql security definer set search_path='' as $$
declare v_count integer;v_more integer;
begin
 insert into public.expiration_alerts(store_id,batch_id,stage,title,body)
 select v.store_id,v.id,stage.days,'تنبيه صلاحية: '||v.name,'انتهاء '||v.expiration_date::text
 from public.catalog_expiry_entries v join public.store_settings s on s.store_id=v.store_id
 cross join lateral(select min(d) days from unnest(s.expiration_days) d where v.expiration_date-public.store_today(v.store_id)<=d) stage
 where v.origin='stock' and not v.deleted and stage.days is not null on conflict(batch_id,stage) do nothing;
 get diagnostics v_count=row_count;
 insert into public.expiration_alerts(store_id,expiry_entry_id,stage,title,body)
 select v.store_id,v.id,stage.days,'تنبيه صلاحية: '||v.name,'انتهاء '||v.expiration_date::text
 from public.catalog_expiry_entries v join public.store_settings s on s.store_id=v.store_id
 cross join lateral(select min(d) days from unnest(s.expiration_days) d where v.expiration_date-public.store_today(v.store_id)<=d) stage
 where v.origin='expiry' and not v.deleted and stage.days is not null on conflict(expiry_entry_id,stage) do nothing;
 get diagnostics v_more=row_count;
 insert into public.notification_deliveries(alert_id,device_id)
 select a.id,t.id from public.expiration_alerts a join public.catalog_expiry_entries v on v.id=coalesce(a.batch_id,a.expiry_entry_id) and v.store_id=a.store_id
 join public.store_memberships m on m.store_id=a.store_id and m.active
 join public.device_tokens t on t.user_id=m.user_id left join public.notification_preferences n on n.user_id=m.user_id
 where not v.deleted and a.created_at>now()-interval '2 days' and coalesce(n.push_enabled,true)
 and (m.role='owner' or exists(select 1 from public.member_permissions mp where mp.membership_id=m.id and mp.permission_code='alerts.view'))
 on conflict(alert_id,device_id) do nothing;
 return v_count+v_more;
end $$;
create or replace function public.claim_deliveries(p_limit integer default 50) returns table(delivery_id uuid,token text,title text,body text,alert_id uuid,attempt integer) language plpgsql security definer set search_path='' as $$
begin
 update public.notification_deliveries d set status='cancelled' from public.expiration_alerts a,public.catalog_expiry_entries v,public.device_tokens t
 where d.alert_id=a.id and v.id=coalesce(a.batch_id,a.expiry_entry_id) and v.store_id=a.store_id and t.id=d.device_id and d.status in ('pending','failed','sending')
 and (v.deleted or a.created_at<now()-interval '2 days' or not exists(select 1 from public.store_memberships m
 where m.store_id=a.store_id and m.user_id=t.user_id and m.active and (m.role='owner' or exists(select 1 from public.member_permissions mp where mp.membership_id=m.id and mp.permission_code='alerts.view')))
 or exists(select 1 from public.notification_preferences n where n.user_id=t.user_id and not n.push_enabled));
 return query with picked as (
  select d.id from public.notification_deliveries d where d.attempts<5 and d.next_attempt_at<=now()
  and (d.status in ('pending','failed') or (d.status='sending' and d.lease_until<now())) order by d.next_attempt_at for update skip locked limit least(greatest(p_limit,1),100)
 ), claimed as (
  update public.notification_deliveries d set status='sending',attempts=attempts+1,lease_until=now()+interval '5 minutes' from picked where d.id=picked.id returning d.*
 ) select d.id,t.token,a.title,a.body,a.id,d.attempts from claimed d join public.device_tokens t on t.id=d.device_id join public.expiration_alerts a on a.id=d.alert_id;
end $$;
do $publication$ begin
 if exists(select 1 from pg_publication where pubname='supabase_realtime') and not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='expiry_entries') then
  alter publication supabase_realtime add table public.expiry_entries;
 end if;
end $publication$;

end if;
if to_regprocedure('public.receive_tracked_batch(uuid,uuid,bigint,integer)') is null then
-- Convert an existing expiry-only batch into real stock exactly once.
alter table public.expiry_entries add column stock_batch_id uuid unique references public.inventory_batches;
alter table public.expiry_entries add column stock_received_quantity integer;
alter table public.expiry_entries add constraint converted_stock_valid check(stock_batch_id is null or (deleted and stock_received_quantity is not null and stock_received_quantity>0));
create function public.protect_received_expiry() returns trigger language plpgsql set search_path='' as $$
begin
 if old.stock_batch_id is not null and not new.deleted then
  raise exception 'سُجّلت كمية هذه الدفعة في المخزون. استخدم دفعة المخزون الحالية.' using errcode='40001';
 end if;
 return new;
end $$;
create trigger received_expiry_protected before update on public.expiry_entries for each row execute function public.protect_received_expiry();
revoke all on function public.protect_received_expiry() from public,anon,authenticated;
create function public.receive_tracked_batch(p_store uuid,p_entry uuid,p_expected bigint,p_quantity integer) returns uuid
language plpgsql security definer set search_path='' as $$
declare e public.expiry_entries;v_product uuid;v_batch uuid;
begin
 perform public.require_permission(p_store,'products.view');
 perform public.require_permission(p_store,'batches.add');
 if p_quantity is null or p_quantity<=0 or p_expected is null or p_expected<1 then raise exception 'أدخل كمية صحيحة أكبر من صفر';end if;
 select product_id into v_product from public.expiry_entries where id=p_entry and store_id=p_store;
 if not found then raise exception 'الدفعة غير متاحة' using errcode='42501';end if;
 perform 1 from public.products where id=v_product and store_id=p_store for update;
 select * into e from public.expiry_entries where id=p_entry and store_id=p_store for update;
 if e.stock_batch_id is not null then
  if e.stock_received_quantity<>p_quantity then raise exception 'سُجّلت هذه الدفعة مسبقًا بكمية مختلفة. استخدم تصحيح المخزون.';end if;
  return e.stock_batch_id;
 end if;
 if e.version<>p_expected then raise exception 'يوجد تعديل أحدث على الدفعة. حدّث المنتجات وأعد المحاولة.' using errcode='40001';end if;
 if e.deleted then raise exception 'الدفعة مؤرشفة';end if;
 v_batch:=public.add_batch_v2(p_store,e.product_id,p_quantity,e.expiration_date,nullif(e.batch_number,''),e.production_date,e.notes);
 update public.expiry_entries set deleted=true,stock_batch_id=v_batch,stock_received_quantity=p_quantity,version=version+1,updated_by=auth.uid(),updated_at=now() where id=e.id;
 update public.products set expiry_only=false where id=e.product_id;
 -- Preserve delivery IDs and sent state; do not notify twice after conversion.
 update public.expiration_alerts set batch_id=v_batch,expiry_entry_id=null where expiry_entry_id=e.id;
 insert into public.audit_logs(store_id,actor_id,action,entity_id,details)
 values(p_store,auth.uid(),'stock.receive_tracked',v_batch,jsonb_build_object('expiry_entry',e.id,'quantity',p_quantity));
 return v_batch;
end $$;
revoke all on function public.receive_tracked_batch(uuid,uuid,bigint,integer) from public,anon,authenticated;
grant execute on function public.receive_tracked_batch(uuid,uuid,bigint,integer) to authenticated;

end if;END $install_yer$;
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
