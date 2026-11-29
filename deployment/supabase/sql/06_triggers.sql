create function public.touch_updated_at() returns trigger language plpgsql set search_path='' as $$
begin new.updated_at:=now(); return new; end $$;
revoke execute on function public.touch_updated_at() from public,anon,authenticated;
create trigger product_updated before update on public.products for each row execute function public.touch_updated_at();

