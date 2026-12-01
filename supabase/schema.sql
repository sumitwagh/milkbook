-- MilkBook sync tables (applied to the Supabase project as migration "milkbook_sync_tables")
create table public.milkbook_days (
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  key text not null check (key ~ '^\d{4}-\d{2}-\d{2}$'),
  status text not null default '' check (status in ('d','n','')),
  qty double precision not null default 0,
  price double precision not null default 0,
  note text not null default '',
  special boolean not null default false,
  updated_at timestamptz not null default now(),
  primary key (user_id, key)
);
create table public.milkbook_payments (
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  id text not null,
  date_key text not null check (date_key ~ '^\d{4}-\d{2}-\d{2}$'),
  amount double precision not null check (amount > 0),
  method text not null default 'Cash',
  note text not null default '',
  created_at timestamptz not null default now(),
  primary key (user_id, id)
);
create table public.milkbook_settings (
  user_id uuid primary key default auth.uid() references auth.users(id) on delete cascade,
  data jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
alter table public.milkbook_days enable row level security;
alter table public.milkbook_payments enable row level security;
alter table public.milkbook_settings enable row level security;
create policy "own days" on public.milkbook_days for all to authenticated using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id);
create policy "own payments" on public.milkbook_payments for all to authenticated using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id);
create policy "own settings" on public.milkbook_settings for all to authenticated using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id);
alter publication supabase_realtime add table public.milkbook_days, public.milkbook_payments, public.milkbook_settings;

-- Households (migration "milkbook_households"): records now belong to a household instead of a single user.
-- Tables milkbook_households and milkbook_members, household_id on every data table, policies scoped to
-- public.milkbook_hh(), and RPCs: milkbook_my_household, milkbook_member_list, milkbook_join(code),
-- milkbook_leave, milkbook_remove_member(member), milkbook_new_code. See the migration in Supabase for full SQL.

-- Versioned sync (migrations "milkbook_versioned_sync" + "milkbook_sync_idempotent_retries"):
-- every record has version, edited_at (when the change was made on the device), deleted (tombstone) and rev
-- (global change number). Clients call public.milkbook_sync(changes jsonb, since bigint), which applies their
-- changes and returns everything with rev > since. If a record changed on the server since the device last saw it,
-- the most recent edit wins and the other value is stored in public.milkbook_conflicts. Identical retries are no-ops.
