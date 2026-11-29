insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('product-images','product-images',false,5242880,array['image/jpeg','image/png','image/webp']);
create policy product_image_read on storage.objects for select to authenticated using(
 bucket_id='product-images' and exists(select 1 from public.store_memberships m
 where m.store_id::text=(storage.foldername(name))[1] and m.user_id=auth.uid() and public.has_permission(m.store_id,'products.view')));
create policy product_image_insert on storage.objects for insert to authenticated with check(
 bucket_id='product-images' and exists(select 1 from public.store_memberships m
 where m.store_id::text=(storage.foldername(name))[1] and m.user_id=auth.uid()
 and (public.has_permission(m.store_id,'products.add') or public.has_permission(m.store_id,'products.edit'))));
-- Images use immutable UUID filenames. Only owners may remove orphaned files.
create policy product_image_delete on storage.objects for delete to authenticated using(
 bucket_id='product-images' and exists(select 1 from public.store_memberships m
 where m.store_id::text=(storage.foldername(name))[1] and m.user_id=auth.uid() and public.is_owner(m.store_id)));

