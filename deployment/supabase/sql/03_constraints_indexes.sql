create index products_name_idx on public.products(store_id,lower(name));
create index batches_fefo_idx on public.inventory_batches(store_id,product_id,expiration_date,id) where remaining_quantity>0;
create index sales_store_created_idx on public.sales(store_id,created_at desc);
create index memberships_user_idx on public.store_memberships(user_id,store_id) where active;
create index movement_store_date_idx on public.inventory_movements(store_id,created_at desc);
create index alerts_store_date_idx on public.expiration_alerts(store_id,created_at desc);
create index audit_store_date_idx on public.audit_logs(store_id,created_at desc);
create index deliveries_due_idx on public.notification_deliveries(status,next_attempt_at);
create index allocations_batch_idx on public.sale_batch_allocations(batch_id);
