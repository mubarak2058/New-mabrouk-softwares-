
create extension if not exists pgcrypto;

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null default '',
  phone text,
  avatar_url text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.companies (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(trim(name)) >= 2),
  legal_name text,
  phone text,
  email text,
  country text not null default 'Kenya',
  currency char(3) not null default 'KES',
  timezone text not null default 'Africa/Nairobi',
  status text not null default 'active' check (status in ('pending','active','suspended')),
  logo_url text,
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.company_memberships (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null default 'cashier' check (role in ('owner','admin','manager','cashier','stock_controller','accountant')),
  status text not null default 'active' check (status in ('invited','active','suspended')),
  permissions jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  unique(company_id,user_id)
);

create or replace function public.is_company_member(p_company_id uuid)
returns boolean language sql stable security definer set search_path = public
as $$
  select exists (
    select 1 from public.company_memberships m
    join public.companies c on c.id = m.company_id
    where m.company_id = p_company_id
      and m.user_id = (select auth.uid())
      and m.status = 'active'
      and c.status = 'active'
  );
$$;

create or replace function public.has_company_permission(p_company_id uuid, p_permission text)
returns boolean language sql stable security definer set search_path = public
as $$
  select exists (
    select 1 from public.company_memberships m
    join public.companies c on c.id = m.company_id
    where m.company_id = p_company_id
      and m.user_id = (select auth.uid())
      and m.status = 'active' and c.status = 'active'
      and (
        m.role in ('owner','admin')
        or coalesce((m.permissions ->> p_permission)::boolean, false)
      )
  );
$$;

create or replace function public.create_company(
  p_name text,
  p_currency char(3) default 'KES',
  p_phone text default null,
  p_email text default null
)
returns uuid language plpgsql security definer set search_path = public
as $$
declare v_company_id uuid;
begin
  if auth.uid() is null then raise exception 'You must sign in first'; end if;
  if p_name is null or char_length(trim(p_name)) < 2 then raise exception 'Company name is required'; end if;
  insert into public.companies(name,currency,phone,email,created_by)
  values(trim(p_name),upper(coalesce(p_currency,'KES')),p_phone,lower(p_email),auth.uid())
  returning id into v_company_id;
  insert into public.company_memberships(company_id,user_id,role,status)
  values(v_company_id,auth.uid(),'owner','active');
  return v_company_id;
end;
$$;

create table public.products (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  sku text, barcode text, name text not null, category text, unit text not null default 'pcs',
  cost_price numeric(14,2) not null default 0 check (cost_price >= 0),
  selling_price numeric(14,2) not null default 0 check (selling_price >= 0),
  stock_qty numeric(14,3) not null default 0,
  reorder_level numeric(14,3) not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  unique(company_id,sku), unique(company_id,barcode)
);

create table public.customers (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  name text not null, phone text, email text, address text, notes text,
  credit_limit numeric(14,2) not null default 0,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);

create table public.suppliers (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  name text not null, phone text, email text, address text, notes text,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);

create table public.purchases (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  supplier_id uuid references public.suppliers(id) on delete set null,
  invoice_number text, status text not null default 'received' check (status in ('draft','ordered','received','cancelled')),
  subtotal numeric(14,2) not null default 0, discount numeric(14,2) not null default 0,
  total numeric(14,2) not null default 0, amount_paid numeric(14,2) not null default 0,
  purchased_at timestamptz not null default now(), notes text,
  created_by uuid references auth.users(id), created_at timestamptz not null default now()
);

create table public.purchase_items (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  purchase_id uuid not null references public.purchases(id) on delete cascade,
  product_id uuid references public.products(id) on delete set null,
  product_name text not null, quantity numeric(14,3) not null check (quantity > 0),
  unit_cost numeric(14,2) not null check (unit_cost >= 0),
  line_total numeric(14,2) not null
);

create table public.sales (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  invoice_number text not null, customer_id uuid references public.customers(id) on delete set null,
  customer_name text, salesperson_id uuid references auth.users(id),
  subtotal numeric(14,2) not null default 0, discount numeric(14,2) not null default 0,
  tax numeric(14,2) not null default 0, total numeric(14,2) not null default 0,
  amount_paid numeric(14,2) not null default 0, change_amount numeric(14,2) not null default 0,
  payment_status text not null default 'unpaid' check (payment_status in ('unpaid','partial','paid','refunded')),
  sale_status text not null default 'completed' check (sale_status in ('draft','completed','voided','refunded')),
  sold_at timestamptz not null default now(), notes text,
  created_at timestamptz not null default now(),
  unique(company_id,invoice_number)
);

create table public.sale_items (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  sale_id uuid not null references public.sales(id) on delete cascade,
  product_id uuid references public.products(id) on delete set null,
  product_name text not null, sku text, quantity numeric(14,3) not null check (quantity > 0),
  unit_price numeric(14,2) not null check (unit_price >= 0),
  unit_cost numeric(14,2) not null default 0,
  discount numeric(14,2) not null default 0, line_total numeric(14,2) not null
);

create table public.payments (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  sale_id uuid references public.sales(id) on delete set null,
  purchase_id uuid references public.purchases(id) on delete set null,
  method text not null check (method in ('cash','mpesa','card','bank','split','credit','other')),
  amount numeric(14,2) not null check (amount >= 0),
  reference text, status text not null default 'completed' check (status in ('pending','completed','failed','reversed')),
  paid_at timestamptz not null default now(), received_by uuid references auth.users(id)
);

create table public.stock_movements (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete restrict,
  movement_type text not null check (movement_type in ('opening','purchase','sale','return','adjustment','damage','transfer')),
  quantity_change numeric(14,3) not null,
  unit_cost numeric(14,2) not null default 0,
  reference_type text, reference_id uuid, notes text,
  created_by uuid references auth.users(id), created_at timestamptz not null default now()
);

create table public.savings_accounts (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  customer_id uuid references public.customers(id) on delete set null,
  account_name text not null, account_number text, balance numeric(14,2) not null default 0,
  status text not null default 'active' check (status in ('active','closed')),
  created_at timestamptz not null default now()
);

create table public.savings_transactions (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  savings_account_id uuid not null references public.savings_accounts(id) on delete restrict,
  transaction_type text not null check (transaction_type in ('deposit','withdrawal','adjustment')),
  amount numeric(14,2) not null check (amount > 0),
  reference text, notes text, created_by uuid references auth.users(id), created_at timestamptz not null default now()
);

create table public.expenses (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  category text not null, description text, amount numeric(14,2) not null check (amount >= 0),
  payment_method text, expense_date date not null default current_date,
  created_by uuid references auth.users(id), created_at timestamptz not null default now()
);

create table public.refunds (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  sale_id uuid not null references public.sales(id) on delete restrict,
  amount numeric(14,2) not null check (amount > 0), reason text,
  refunded_by uuid references auth.users(id), refunded_at timestamptz not null default now()
);

create table public.discounts (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  name text not null, discount_type text not null check (discount_type in ('percentage','fixed')),
  value numeric(14,2) not null check (value >= 0), is_active boolean not null default true,
  starts_at timestamptz, ends_at timestamptz, created_at timestamptz not null default now()
);

create table public.audit_logs (
  id bigint generated always as identity primary key,
  company_id uuid references public.companies(id) on delete cascade,
  actor_id uuid references auth.users(id),
  action text not null, entity_type text, entity_id uuid, details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create table public.company_settings (
  company_id uuid primary key references public.companies(id) on delete cascade,
  settings jsonb not null default '{}'::jsonb,
  receipt_header text, receipt_footer text, updated_at timestamptz not null default now()
);

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public
as $$
begin
  insert into public.profiles(id,full_name)
  values(new.id,coalesce(new.raw_user_meta_data->>'full_name',''))
  on conflict (id) do nothing;
  return new;
end;
$$;
create trigger on_auth_user_created after insert on auth.users
for each row execute procedure public.handle_new_user();

create or replace function public.set_updated_at()
returns trigger language plpgsql
as $$ begin new.updated_at = now(); return new; end; $$;

do $$
declare t text;
begin
  foreach t in array array['profiles','companies','products','customers','suppliers','company_settings'] loop
    execute format('create trigger set_%I_updated_at before update on public.%I for each row execute function public.set_updated_at()',t,t);
  end loop;
end $$;

alter table public.profiles enable row level security;
alter table public.companies enable row level security;
alter table public.company_memberships enable row level security;

do $$
declare t text;
begin
  foreach t in array array['products','customers','suppliers','purchases','purchase_items','sales','sale_items','payments','stock_movements','savings_accounts','savings_transactions','expenses','refunds','discounts','audit_logs','company_settings'] loop
    execute format('alter table public.%I enable row level security',t);
    execute format('revoke all on table public.%I from anon, authenticated',t);
    execute format('grant select, insert, update, delete on table public.%I to authenticated',t);
    execute format('create policy company_member_all on public.%I for all to authenticated using (public.is_company_member(company_id)) with check (public.is_company_member(company_id))',t);
  end loop;
end $$;

revoke all on public.profiles, public.companies, public.company_memberships from anon, authenticated;
grant select, insert, update on public.profiles to authenticated;
grant select on public.companies, public.company_memberships to authenticated;
grant update on public.companies to authenticated;

create policy profile_self_read on public.profiles for select to authenticated using (id = (select auth.uid()));
create policy profile_self_update on public.profiles for update to authenticated using (id = (select auth.uid())) with check (id = (select auth.uid()));
create policy company_member_read on public.companies for select to authenticated using (public.is_company_member(id));
create policy membership_read on public.company_memberships for select to authenticated using (user_id = (select auth.uid()) or public.is_company_member(company_id));

grant execute on function public.is_company_member(uuid) to authenticated;
grant execute on function public.has_company_permission(uuid,text) to authenticated;
grant execute on function public.create_company(text,char,text,text) to authenticated;
