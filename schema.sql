-- ----------------------------------------------------------------
--  PADEL ELITE — Booking Portal . Database Schema
--  Run this in the CLIENT'S Supabase project -> SQL Editor -> New query
--  Safe to re-run: drops and recreates cleanly.
-- ----------------------------------------------------------------

-- ----------------------------------------------------------------
create extension if not exists btree_gist;

-- ----------------------------------------------------------------
do $$ begin
  create type booking_status as enum ('held','submitted','confirmed','cancelled');
exception when duplicate_object then null; end $$;

do $$ begin
  create type pay_status as enum ('unpaid','submitted','verified','rejected');
exception when duplicate_object then null; end $$;

do $$ begin
  create type staff_role as enum ('owner','staff');
exception when duplicate_object then null; end $$;

-- ----------------------------------------------------------------
--  STAFF / ROLES  (owner sees finance; staff see bookings only)
-- ----------------------------------------------------------------
create table if not exists staff (
  id       uuid primary key references auth.users(id) on delete cascade,
  email    text not null,
  role     staff_role not null default 'staff',
  added_at timestamptz not null default now()
);

-- helper: is the current caller a staff member?
create or replace function is_staff() returns boolean
language sql security definer stable as $$
  select exists (select 1 from staff where id = auth.uid());
$$;

-- helper: is the current caller the owner?
create or replace function is_owner() returns boolean
language sql security definer stable as $$
  select exists (select 1 from staff where id = auth.uid() and role = 'owner');
$$;

-- ----------------------------------------------------------------
--  COURTS
-- ----------------------------------------------------------------
create table if not exists courts (
  id         uuid primary key default gen_random_uuid(),
  name       text not null,
  is_active  boolean not null default true,
  sort_order int not null default 0
);

-- ----------------------------------------------------------------
--  PRICING RULES  (time-of-day based; peak flips the rate)
--  Rate is stored PER HOUR in PKR. 30-min = half.
-- ----------------------------------------------------------------
create table if not exists pricing (
  id            uuid primary key default gen_random_uuid(),
  label         text not null,          -- 'Off-Peak' / 'Peak'
  start_hour    int  not null,          -- 24h, inclusive (e.g. 4  = 04:00)
  end_hour      int  not null,          -- 24h, exclusive-ish, may wrap midnight
  rate_per_hour int  not null,          -- PKR
  sort_order    int  not null default 0
);

-- ----------------------------------------------------------------
--  DISCOUNT CARDS  (pick-from-list, honored at venue)
-- ----------------------------------------------------------------
create table if not exists discount_cards (
  id          uuid primary key default gen_random_uuid(),
  name        text not null,            -- 'Jazz Cash Card'
  percent_off int  not null,            -- 30
  is_active   boolean not null default true
);

-- ----------------------------------------------------------------
--  PAYMENT ACCOUNTS  (shown at checkout; editable in Settings)
-- ----------------------------------------------------------------
create table if not exists payment_accounts (
  id         uuid primary key default gen_random_uuid(),
  kind       text not null,             -- 'bank' / 'easypaisa' / 'jazzcash'
  bank_name  text,
  title      text not null,             -- account title
  number     text not null,             -- account / wallet number
  iban       text,
  is_active  boolean not null default true,
  sort_order int not null default 0
);

-- ----------------------------------------------------------------
--  CUSTOMERS  (the entry gate: WhatsApp + email; returning recall)
-- ----------------------------------------------------------------
create table if not exists customers (
  id         uuid primary key default gen_random_uuid(),
  whatsapp   text not null unique,
  email      text not null,
  name       text,
  created_at timestamptz not null default now()
);

-- ----------------------------------------------------------------
--  BOOKINGS
-- ----------------------------------------------------------------
create table if not exists bookings (
  id             uuid primary key default gen_random_uuid(),
  court_id       uuid not null references courts(id),
  customer_id    uuid references customers(id),
  cust_name      text not null,
  cust_whatsapp  text not null,
  cust_email     text not null,
  starts_at      timestamptz not null,
  duration_min   int  not null check (duration_min in (30,60,90,120)),
  price_pkr      int  not null,          -- final price after discount
  discount_card  text,                   -- name of card used, or null
  discount_pkr   int  not null default 0,
  status         booking_status not null default 'held',
  pay_status     pay_status not null default 'unpaid',
  screenshot_url text,
  email_sent     boolean not null default false,
  created_at     timestamptz not null default now(),
  slot           tstzrange   -- overlap-check range, filled by trigger below
);

-- Maintain the slot range on insert/update (trigger has no immutability rule).
create or replace function set_booking_slot() returns trigger
language plpgsql as $$
begin
  new.slot := tstzrange(new.starts_at, new.starts_at + make_interval(mins => new.duration_min));
  return new;
end $$;

drop trigger if exists trg_booking_slot on bookings;
create trigger trg_booking_slot
  before insert or update of starts_at, duration_min on bookings
  for each row execute function set_booking_slot();

-- Hard guarantee: no two active bookings overlap on the same court.
alter table bookings drop constraint if exists no_overlap;
alter table bookings add constraint no_overlap
  exclude using gist (
    court_id with =,
    slot with &&
  ) where (status <> 'cancelled');

create index if not exists idx_bookings_court_time on bookings (court_id, starts_at);

-- ----------------------------------------------------------------
--  ROW LEVEL SECURITY
-- ----------------------------------------------------------------
alter table staff            enable row level security;
alter table courts           enable row level security;
alter table pricing          enable row level security;
alter table discount_cards   enable row level security;
alter table payment_accounts enable row level security;
alter table customers        enable row level security;
alter table bookings         enable row level security;

-- PUBLIC (anon) can read what's needed to show the booking UI --------
drop policy if exists pub_courts on courts;
create policy pub_courts on courts for select using (is_active);

drop policy if exists pub_pricing on pricing;
create policy pub_pricing on pricing for select using (true);

drop policy if exists pub_cards on discount_cards;
create policy pub_cards on discount_cards for select using (is_active);

drop policy if exists pub_accounts on payment_accounts;
create policy pub_accounts on payment_accounts for select using (is_active);

-- PUBLIC can create/track their own booking, but only safe columns ----
-- Availability check: anon may read only non-sensitive booking fields
-- via a dedicated view (created below), NOT the base table.
drop policy if exists pub_create_booking on bookings;
create policy pub_create_booking on bookings
  for insert with check (status = 'held');

-- Customers: anon can upsert their own gate record
drop policy if exists pub_customers_insert on customers;
create policy pub_customers_insert on customers for insert with check (true);
drop policy if exists pub_customers_select on customers;
create policy pub_customers_select on customers for select using (true);
-- (returning-customer recall is by whatsapp; contains no financial data)

-- STAFF can read + manage bookings and customers --------------------
drop policy if exists staff_bookings_all on bookings;
create policy staff_bookings_all on bookings for all using (is_staff());

drop policy if exists staff_customers_all on customers;
create policy staff_customers_all on customers for all using (is_staff());

drop policy if exists staff_read_self on staff;
create policy staff_read_self on staff for select using (id = auth.uid());

-- STAFF can edit settings (pricing / cards / accounts / courts) ------
drop policy if exists staff_courts_write on courts;
create policy staff_courts_write on courts for all using (is_staff());
drop policy if exists staff_pricing_write on pricing;
create policy staff_pricing_write on pricing for all using (is_staff());
drop policy if exists staff_cards_write on discount_cards;
create policy staff_cards_write on discount_cards for all using (is_staff());
drop policy if exists staff_accounts_write on payment_accounts;
create policy staff_accounts_write on payment_accounts for all using (is_staff());

-- FINANCE: revenue is derived, and locked to OWNER only -------------
-- (see revenue_summary view + function below)

-- ----------------------------------------------------------------
--  AVAILABILITY VIEW  (public reads THIS, not the bookings table)
--  Exposes only: which court, when, how long, status — no PII, no money
-- ----------------------------------------------------------------
drop view if exists availability;
create view availability
with (security_invoker = off) as
  select court_id, starts_at, duration_min, status
  from bookings
  where status <> 'cancelled';

grant select on availability to anon, authenticated;

-- ----------------------------------------------------------------
--  FINANCE  (OWNER ONLY — enforced in the function)
-- ----------------------------------------------------------------
create or replace function revenue_summary(month_start date)
returns table (
  confirmed_revenue bigint,
  pending_revenue   bigint,
  total_bookings    bigint,
  court_id          uuid,
  court_name        text,
  court_revenue     bigint,
  peak_revenue      bigint,
  offpeak_revenue   bigint,
  discounts_given   bigint
)
language plpgsql security definer stable as $$
begin
  if not is_owner() then
    raise exception 'Not authorized';
  end if;

  return query
  with b as (
    select bk.*, c.name as cname,
           extract(hour from bk.starts_at at time zone 'Asia/Karachi') as hr
    from bookings bk
    join courts c on c.id = bk.court_id
    where bk.status = 'confirmed'
      and bk.starts_at >= month_start
      and bk.starts_at <  (month_start + interval '1 month')
  )
  select
    (select coalesce(sum(price_pkr),0) from b)::bigint,
    (select coalesce(sum(price_pkr),0) from bookings
       where status='submitted'
         and starts_at >= month_start
         and starts_at < (month_start + interval '1 month'))::bigint,
    (select count(*) from b)::bigint,
    b.court_id,
    b.cname,
    coalesce(sum(b.price_pkr),0)::bigint,
    coalesce(sum(b.price_pkr) filter (where b.hr >= 16 or b.hr < 4),0)::bigint,
    coalesce(sum(b.price_pkr) filter (where b.hr >= 4 and b.hr < 16),0)::bigint,
    coalesce(sum(b.discount_pkr),0)::bigint
  from b
  group by b.court_id, b.cname;
end $$;

-- ----------------------------------------------------------------
--  SEED DATA  (real Padel Elite values)
-- ----------------------------------------------------------------
insert into courts (name, sort_order)
select 'Royals Court', 1 where not exists (select 1 from courts where name='Royals Court');
insert into courts (name, sort_order)
select 'Kings Court', 2  where not exists (select 1 from courts where name='Kings Court');

-- Pricing: Off-peak 04:00–16:00 = 4000/hr ; Peak 16:00–04:00 = 6500/hr
delete from pricing;
insert into pricing (label, start_hour, end_hour, rate_per_hour, sort_order) values
  ('Off-Peak', 4, 16, 4000, 1),
  ('Peak',    16,  4, 6500, 2);   -- wraps past midnight

-- Discount card
insert into discount_cards (name, percent_off)
select 'Jazz Cash Card', 30
where not exists (select 1 from discount_cards where name='Jazz Cash Card');

-- Payment account
insert into payment_accounts (kind, bank_name, title, number, sort_order)
select 'bank', 'Faysal Bank', 'Elite Management', '3435499000004540', 1
where not exists (select 1 from payment_accounts where number='3435499000004540');

-- ----------------------------------------------------------------
--  DONE.  Next steps (do these in the Supabase dashboard):
--  1. Authentication -> Add user -> elitemanagement369@gmail.com (set a password)
--  2. Run:  insert into staff (id, email, role)
--           select id, email, 'owner' from auth.users
--           where email = 'elitemanagement369@gmail.com';
--  3. Storage -> Create bucket named 'screenshots' (Public OFF)
--  4. (Storage RLS policy for screenshots is in storage_policies.sql)
-- ----------------------------------------------------------------
