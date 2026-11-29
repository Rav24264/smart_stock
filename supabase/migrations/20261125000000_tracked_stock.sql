BEGIN;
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

COMMIT;
