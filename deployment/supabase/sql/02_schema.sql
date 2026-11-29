create table public.stores (
 id uuid primary key default gen_random_uuid(), name text not null check(length(trim(name)) between 2 and 120),
 timezone text not null default 'Asia/Riyadh' check(timezone='Asia/Riyadh'),
 currency text not null default 'SAR' check(currency='SAR'), created_at timestamptz not null default now()
);
create table public.profiles (
 id uuid primary key references auth.users(id), full_name text not null check(length(trim(full_name)) between 2 and 120),
 email text not null, created_at timestamptz not null default now()
);
create table public.store_memberships (
 id uuid primary key default gen_random_uuid(), store_id uuid not null references public.stores,
 user_id uuid not null references public.profiles, role text not null check(role in ('owner','employee')),
 active boolean not null default true, created_at timestamptz not null default now(), unique(store_id,user_id), unique(id,store_id)
);
create table public.permissions (code text primary key);
insert into public.permissions(code) values ('products.view'),('products.add'),('products.edit'),('batches.add'),('sales.create'),('sales.view'),('inventory.adjust'),('waste.manage'),('alerts.view'),('reports.view');
create table public.member_permissions (
 membership_id uuid not null references public.store_memberships on delete cascade,
 permission_code text not null references public.permissions, primary key(membership_id,permission_code)
);
create table public.categories (
 id uuid primary key default gen_random_uuid(), store_id uuid not null references public.stores,
 name text not null check(length(trim(name)) between 1 and 100), unique(store_id,name), unique(id,store_id)
);
create table public.products (
 id uuid primary key default gen_random_uuid(), store_id uuid not null references public.stores,
 barcode text not null check(length(trim(barcode)) between 1 and 100), name text not null check(length(trim(name)) between 2 and 160),
 category_id uuid, description text not null default '', image_path text,
 selling_price numeric(12,2) not null check(selling_price>=0), purchase_cost numeric(12,2) check(purchase_cost>=0),
 minimum_stock integer not null default 5 check(minimum_stock>=0), status text not null default 'active' check(status in ('active','archived')),
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 unique(store_id,barcode), unique(id,store_id), foreign key(category_id,store_id) references public.categories(id,store_id)
);
create table public.inventory_batches (
 id uuid primary key default gen_random_uuid(), store_id uuid not null references public.stores, product_id uuid not null,
 expiration_date date not null, received_quantity integer not null check(received_quantity>0),
 remaining_quantity integer not null check(remaining_quantity>=0 and remaining_quantity<=received_quantity),
 received_date date not null default current_date, supplier_batch_number text,
 created_by uuid not null references public.profiles, created_at timestamptz not null default now(),
 foreign key(product_id,store_id) references public.products(id,store_id), unique(id,store_id), unique(id,product_id,store_id)
);
create table public.sales (
 id uuid primary key default gen_random_uuid(), store_id uuid not null references public.stores,
 created_by uuid not null references public.profiles, idempotency_key uuid not null, request_payload jsonb not null,
 total numeric(14,2) not null default 0 check(total>=0), created_at timestamptz not null default now(), unique(store_id,idempotency_key), unique(id,store_id)
);
create table public.sale_items (
 id uuid primary key default gen_random_uuid(), sale_id uuid not null, store_id uuid not null, product_id uuid not null,
 product_name text not null, barcode text not null, quantity integer not null check(quantity>0), unit_price numeric(12,2) not null check(unit_price>=0),
 line_total numeric(14,2) generated always as (quantity*unit_price) stored,
 foreign key(sale_id,store_id) references public.sales(id,store_id), foreign key(product_id,store_id) references public.products(id,store_id),
 unique(sale_id,product_id), unique(id,product_id,store_id)
);
create table public.sale_batch_allocations (
 id uuid primary key default gen_random_uuid(), sale_item_id uuid not null, product_id uuid not null, store_id uuid not null,
 batch_id uuid not null, quantity integer not null check(quantity>0),
 foreign key(sale_item_id,product_id,store_id) references public.sale_items(id,product_id,store_id),
 foreign key(batch_id,product_id,store_id) references public.inventory_batches(id,product_id,store_id), unique(sale_item_id,batch_id)
);
create table public.inventory_movements (
 id uuid primary key default gen_random_uuid(), store_id uuid not null, product_id uuid not null, batch_id uuid not null,
 kind text not null check(kind in ('received','sale','damaged','expired','loss','correction')), quantity integer not null check(quantity<>0),
 reason text not null, sale_id uuid, created_by uuid not null references public.profiles, created_at timestamptz not null default now(),
 foreign key(batch_id,product_id,store_id) references public.inventory_batches(id,product_id,store_id),
 foreign key(sale_id,store_id) references public.sales(id,store_id)
);
create table public.store_settings (
 store_id uuid primary key references public.stores, expiration_days integer[] not null default array[30,15,7,0],
 check(cardinality(expiration_days) between 1 and 10 and 0<=all(expiration_days) and 365>=all(expiration_days) and array_position(expiration_days,null) is null)
);
create table public.expiration_alerts (
 id uuid primary key default gen_random_uuid(), store_id uuid not null, batch_id uuid not null,
 stage integer not null check(stage between 0 and 365), title text not null, body text not null,
 created_at timestamptz not null default now(), foreign key(batch_id,store_id) references public.inventory_batches(id,store_id), unique(batch_id,stage)
);
create table public.notification_preferences (
 user_id uuid primary key references public.profiles, push_enabled boolean not null default true
);
create table public.device_tokens (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references public.profiles,
 token text not null unique check(length(token) between 10 and 4096), updated_at timestamptz not null default now()
);
create table public.notification_deliveries (
 id uuid primary key default gen_random_uuid(), alert_id uuid not null references public.expiration_alerts,
 device_id uuid not null references public.device_tokens on delete cascade,
 status text not null default 'pending' check(status in ('pending','sending','sent','failed','cancelled')),
 attempts integer not null default 0, lease_until timestamptz, next_attempt_at timestamptz not null default now(),
 last_error text, sent_at timestamptz, unique(alert_id,device_id)
);
create table public.audit_logs (
 id uuid primary key default gen_random_uuid(), store_id uuid not null references public.stores,
 actor_id uuid references public.profiles, action text not null, entity_id uuid, details jsonb not null default '{}', created_at timestamptz not null default now()
);
