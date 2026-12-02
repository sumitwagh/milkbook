-- MilkBook — complete database schema (Supabase / Postgres)
-- Run this once in a NEW Supabase project (SQL editor) to create everything MilkBook needs.
-- Then: add your own user id to milkbook_admins (see the end), and update SB_URL / SB_KEY
-- in index.html + admin.html and SupabaseConfig in ios/MilkBook/SyncService.swift.

-- ───────────────────────── Tables ─────────────────────────

create sequence if not exists public.milkbook_rev_seq;

create table public.milkbook_households (
  id          uuid primary key default gen_random_uuid(),
  owner_id    uuid not null references auth.users(id) on delete cascade,
  invite_code text not null unique default upper(substr(md5(gen_random_uuid()::text), 1, 6)),
  created_at  timestamptz not null default now()
);

create table public.milkbook_members (
  user_id      uuid primary key references auth.users(id) on delete cascade,
  household_id uuid not null references public.milkbook_households(id) on delete cascade,
  role         text not null default 'member' check (role in ('owner', 'member')),
  joined_at    timestamptz not null default now()
);
create index milkbook_members_household_idx on public.milkbook_members (household_id);

create table public.milkbook_days (
  household_id uuid not null references public.milkbook_households(id) on delete cascade,
  key          text not null check (key ~ '^\d{4}-\d{2}-\d{2}$'),
  status       text not null default '' check (status in ('d', 'n', '')),
  qty          double precision not null default 0,
  price        double precision not null default 0,
  note         text not null default '',
  special      boolean not null default false,
  deleted      boolean not null default false,
  version      integer not null default 1,
  edited_at    timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  updated_by   uuid default auth.uid() references auth.users(id) on delete set null,
  rev          bigint not null default nextval('public.milkbook_rev_seq'),
  primary key (household_id, key)
);
create index milkbook_days_rev_idx on public.milkbook_days (household_id, rev);

create table public.milkbook_payments (
  household_id uuid not null references public.milkbook_households(id) on delete cascade,
  id           text not null,
  date_key     text not null check (date_key ~ '^\d{4}-\d{2}-\d{2}$'),
  amount       double precision not null,
  method       text not null default 'Cash',
  note         text not null default '',
  deleted      boolean not null default false,
  version      integer not null default 1,
  created_at   timestamptz not null default now(),
  edited_at    timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  updated_by   uuid default auth.uid() references auth.users(id) on delete set null,
  rev          bigint not null default nextval('public.milkbook_rev_seq'),
  primary key (household_id, id),
  check (deleted or amount > 0)
);
create index milkbook_payments_rev_idx on public.milkbook_payments (household_id, rev);

create table public.milkbook_settings (
  household_id uuid primary key references public.milkbook_households(id) on delete cascade,
  data         jsonb not null default '{}'::jsonb,   -- name, phone, price, qty, schedule, currency, rates[], …
  version      integer not null default 1,
  edited_at    timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  updated_by   uuid default auth.uid() references auth.users(id) on delete set null,
  rev          bigint not null default nextval('public.milkbook_rev_seq')
);

create table public.milkbook_conflicts (
  id           bigserial primary key,
  household_id uuid not null references public.milkbook_households(id) on delete cascade,
  table_name   text not null,
  record_key   text not null,
  kept         jsonb not null,
  discarded    jsonb not null,
  resolved_at  timestamptz not null default now(),
  resolved_by  uuid default auth.uid() references auth.users(id) on delete set null
);
create index milkbook_conflicts_hh_idx on public.milkbook_conflicts (household_id, resolved_at desc);

create table public.milkbook_client_errors (
  id          bigserial primary key,
  user_id     uuid default auth.uid() references auth.users(id) on delete cascade,
  platform    text not null check (platform in ('ios', 'web')),
  app_version text not null default '',
  message     text not null,
  created_at  timestamptz not null default now()
);
create index milkbook_client_errors_time_idx on public.milkbook_client_errors (created_at desc);

create table public.milkbook_admins (
  user_id  uuid primary key references auth.users(id) on delete cascade,
  added_at timestamptz not null default now()
);

-- ───────────────────────── Helpers & triggers ─────────────────────────

create or replace function public.milkbook_hh() returns uuid
language sql stable security definer set search_path = '' as $$
  select household_id from public.milkbook_members where user_id = auth.uid()
$$;

create or replace function public.milkbook_is_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.milkbook_admins where user_id = auth.uid())
$$;

create or replace function public.milkbook_touch() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.rev := nextval('public.milkbook_rev_seq');
  new.updated_at := now();
  if tg_op = 'UPDATE' then
    new.version := old.version + 1;
    if new.edited_at is not distinct from old.edited_at then new.edited_at := now(); end if;
  end if;
  return new;
end $$;

create trigger milkbook_days_touch before insert or update on public.milkbook_days
  for each row execute function public.milkbook_touch();
create trigger milkbook_payments_touch before insert or update on public.milkbook_payments
  for each row execute function public.milkbook_touch();
create trigger milkbook_settings_touch before insert or update on public.milkbook_settings
  for each row execute function public.milkbook_touch();

-- ───────────────────────── Row-level security ─────────────────────────

alter table public.milkbook_households    enable row level security;
alter table public.milkbook_members       enable row level security;
alter table public.milkbook_days          enable row level security;
alter table public.milkbook_payments      enable row level security;
alter table public.milkbook_settings      enable row level security;
alter table public.milkbook_conflicts     enable row level security;
alter table public.milkbook_client_errors enable row level security;  -- no policies: only functions write/read
alter table public.milkbook_admins        enable row level security;  -- no policies: only functions read

create policy "see my household" on public.milkbook_households for select
  using (id = (select public.milkbook_hh()));
create policy "see my household members" on public.milkbook_members for select
  using (household_id = (select public.milkbook_hh()));
create policy "household days" on public.milkbook_days for all
  using (household_id = (select public.milkbook_hh())) with check (household_id = (select public.milkbook_hh()));
create policy "household payments" on public.milkbook_payments for all
  using (household_id = (select public.milkbook_hh())) with check (household_id = (select public.milkbook_hh()));
create policy "household settings" on public.milkbook_settings for all
  using (household_id = (select public.milkbook_hh())) with check (household_id = (select public.milkbook_hh()));
create policy "see my household conflicts" on public.milkbook_conflicts for select
  using (household_id = (select public.milkbook_hh()));

-- ───────────────────────── Household ─────────────────────────

create or replace function public.milkbook_my_household() returns json
language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid(); hh uuid; r json;
begin
  if uid is null then raise exception 'Not signed in'; end if;
  select household_id into hh from public.milkbook_members where user_id = uid;
  if hh is null then
    insert into public.milkbook_households (owner_id) values (uid) returning id into hh;
    insert into public.milkbook_members (user_id, household_id, role) values (uid, hh, 'owner');
  end if;
  select json_build_object('id', h.id, 'invite_code', h.invite_code, 'role', m.role,
         'member_count', (select count(*) from public.milkbook_members x where x.household_id = h.id))
    into r from public.milkbook_households h join public.milkbook_members m on m.household_id = h.id and m.user_id = uid
   where h.id = hh;
  return r;
end $$;

create or replace function public.milkbook_member_list()
returns table(user_id uuid, email text, role text, is_me boolean)
language sql stable security definer set search_path = '' as $$
  select m.user_id, u.email::text, m.role, m.user_id = auth.uid()
    from public.milkbook_members m join auth.users u on u.id = m.user_id
   where m.household_id = public.milkbook_hh()
   order by m.role = 'owner' desc, m.joined_at
$$;

create or replace function public.milkbook_join(code text) returns json
language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid(); target uuid; old uuid;
begin
  if uid is null then raise exception 'Not signed in'; end if;
  select id into target from public.milkbook_households where invite_code = upper(trim(code));
  if target is null then raise exception 'That invite code isn’t valid.'; end if;
  select household_id into old from public.milkbook_members where user_id = uid;
  if old = target then return public.milkbook_my_household(); end if;
  if old is not null and exists (select 1 from public.milkbook_members where household_id = old and user_id <> uid) then
    raise exception 'Others have joined your household. Remove them before joining another one.';
  end if;
  delete from public.milkbook_members where user_id = uid;
  if old is not null then delete from public.milkbook_households where id = old; end if;
  insert into public.milkbook_members (user_id, household_id, role) values (uid, target, 'member');
  return public.milkbook_my_household();
end $$;

create or replace function public.milkbook_leave() returns json
language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid(); r text;
begin
  select role into r from public.milkbook_members where user_id = uid;
  if r = 'owner' then raise exception 'You own this household. Remove the other members instead.'; end if;
  delete from public.milkbook_members where user_id = uid;
  return public.milkbook_my_household();
end $$;

create or replace function public.milkbook_remove_member(member uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.milkbook_members where user_id = auth.uid() and role = 'owner') then
    raise exception 'Only the household owner can remove members.';
  end if;
  if member = auth.uid() then raise exception 'You can’t remove yourself.'; end if;
  delete from public.milkbook_members where user_id = member and household_id = public.milkbook_hh();
end $$;

create or replace function public.milkbook_new_code() returns json
language plpgsql security definer set search_path = '' as $$
begin
  update public.milkbook_households set invite_code = upper(substr(md5(gen_random_uuid()::text), 1, 6))
   where id = public.milkbook_hh() and owner_id = auth.uid();
  return public.milkbook_my_household();
end $$;

-- ───────────────────────── Sync ─────────────────────────
-- Versioned sync: each change carries the version it was based on and when it was edited.
-- If another device changed the record in between, the most recent edit wins and the other is logged.

create or replace function public.milkbook_sync(changes jsonb, since bigint default 0) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  hh uuid := public.milkbook_hh();
  c jsonb; k text; base integer; edited timestamptz; del boolean;
  d public.milkbook_days%rowtype; p public.milkbook_payments%rowtype; s public.milkbook_settings%rowtype;
  st text; n_conf integer := 0; n_applied integer := 0; lo bigint;
begin
  if hh is null then raise exception 'Not signed in'; end if;
  changes := coalesce(changes, '{}'::jsonb);

  -- Days
  for c in select * from jsonb_array_elements(coalesce(changes->'days', '[]'::jsonb)) loop
    k := c->>'key';
    continue when k is null or k !~ '^\d{4}-\d{2}-\d{2}$';
    base := nullif(c->>'base_version', '')::integer;
    edited := least(coalesce((c->>'edited_at')::timestamptz, now()), now() + interval '5 minutes');
    del := coalesce((c->>'deleted')::boolean, false);
    st := case when c->>'status' in ('d', 'n') then c->>'status' else '' end;
    select * into d from public.milkbook_days where household_id = hh and key = k for update;
    if not found then
      continue when del;
      insert into public.milkbook_days (household_id, key, status, qty, price, note, special, deleted, edited_at)
      values (hh, k, st, coalesce((c->>'qty')::float8, 0), coalesce((c->>'price')::float8, 0),
              coalesce(c->>'note', ''), coalesce((c->>'special')::boolean, false), false, edited);
      n_applied := n_applied + 1;
    elsif d.status = st and d.qty = coalesce((c->>'qty')::float8, 0) and d.price = coalesce((c->>'price')::float8, 0)
          and d.note = coalesce(c->>'note', '') and d.special = coalesce((c->>'special')::boolean, false) and d.deleted = del then
      null; -- identical to what is saved (e.g. a retried request)
    elsif base is not distinct from d.version or edited >= d.edited_at then
      if base is distinct from d.version then
        insert into public.milkbook_conflicts (household_id, table_name, record_key, kept, discarded)
        values (hh, 'days', k, c, to_jsonb(d) - 'household_id');
        n_conf := n_conf + 1;
      end if;
      update public.milkbook_days set status = st, qty = coalesce((c->>'qty')::float8, 0),
        price = coalesce((c->>'price')::float8, 0), note = coalesce(c->>'note', ''),
        special = coalesce((c->>'special')::boolean, false), deleted = del, edited_at = edited,
        updated_by = auth.uid()
      where household_id = hh and key = k;
      n_applied := n_applied + 1;
    else
      insert into public.milkbook_conflicts (household_id, table_name, record_key, kept, discarded)
      values (hh, 'days', k, to_jsonb(d) - 'household_id', c);
      n_conf := n_conf + 1;
    end if;
  end loop;

  -- Payments
  for c in select * from jsonb_array_elements(coalesce(changes->'payments', '[]'::jsonb)) loop
    k := c->>'id';
    continue when k is null or length(k) > 100;
    base := nullif(c->>'base_version', '')::integer;
    edited := least(coalesce((c->>'edited_at')::timestamptz, now()), now() + interval '5 minutes');
    del := coalesce((c->>'deleted')::boolean, false);
    continue when not del and (coalesce((c->>'amount')::float8, 0) <= 0 or coalesce(c->>'date_key', '') !~ '^\d{4}-\d{2}-\d{2}$');
    select * into p from public.milkbook_payments where household_id = hh and id = k for update;
    if not found then
      continue when del;
      insert into public.milkbook_payments (household_id, id, date_key, amount, method, note, deleted, edited_at)
      values (hh, k, c->>'date_key', (c->>'amount')::float8, coalesce(c->>'method', 'Cash'), coalesce(c->>'note', ''), false, edited);
      n_applied := n_applied + 1;
    elsif p.deleted = del and (del or (p.date_key = c->>'date_key' and p.amount = (c->>'amount')::float8
          and p.method = coalesce(c->>'method', 'Cash') and p.note = coalesce(c->>'note', ''))) then
      null;
    elsif base is not distinct from p.version or edited >= p.edited_at then
      if base is distinct from p.version then
        insert into public.milkbook_conflicts (household_id, table_name, record_key, kept, discarded)
        values (hh, 'payments', k, c, to_jsonb(p) - 'household_id');
        n_conf := n_conf + 1;
      end if;
      update public.milkbook_payments set
        date_key = case when del then date_key else c->>'date_key' end,
        amount = case when del then amount else (c->>'amount')::float8 end,
        method = case when del then method else coalesce(c->>'method', 'Cash') end,
        note = case when del then note else coalesce(c->>'note', '') end,
        deleted = del, edited_at = edited, updated_by = auth.uid()
      where household_id = hh and id = k;
      n_applied := n_applied + 1;
    else
      insert into public.milkbook_conflicts (household_id, table_name, record_key, kept, discarded)
      values (hh, 'payments', k, to_jsonb(p) - 'household_id', c);
      n_conf := n_conf + 1;
    end if;
  end loop;

  -- Settings (one row per household)
  c := changes->'settings';
  if c is not null and jsonb_typeof(c->'data') = 'object' then
    base := nullif(c->>'base_version', '')::integer;
    edited := least(coalesce((c->>'edited_at')::timestamptz, now()), now() + interval '5 minutes');
    select * into s from public.milkbook_settings where household_id = hh for update;
    if not found then
      insert into public.milkbook_settings (household_id, data, edited_at) values (hh, c->'data', edited);
      n_applied := n_applied + 1;
    elsif s.data = c->'data' then
      null;
    elsif base is not distinct from s.version or edited >= s.edited_at then
      if base is distinct from s.version then
        insert into public.milkbook_conflicts (household_id, table_name, record_key, kept, discarded)
        values (hh, 'settings', 'settings', c, to_jsonb(s) - 'household_id');
        n_conf := n_conf + 1;
      end if;
      update public.milkbook_settings set data = c->'data', edited_at = edited, updated_by = auth.uid() where household_id = hh;
      n_applied := n_applied + 1;
    else
      insert into public.milkbook_conflicts (household_id, table_name, record_key, kept, discarded)
      values (hh, 'settings', 'settings', to_jsonb(s) - 'household_id', c);
      n_conf := n_conf + 1;
    end if;
  end if;

  -- Changes since `since` (small overlap guards against out-of-order commits; clients apply idempotently)
  lo := case when coalesce(since, 0) <= 0 then 0 else since - 200 end;
  return jsonb_build_object(
    'household_id', hh,
    'full', coalesce(since, 0) <= 0,
    'days', coalesce((select jsonb_agg(jsonb_build_object('key', key, 'status', status, 'qty', qty, 'price', price,
              'note', note, 'special', special, 'deleted', deleted, 'version', version, 'edited_at', edited_at, 'rev', rev) order by rev)
            from public.milkbook_days where household_id = hh and rev > lo), '[]'::jsonb),
    'payments', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'date_key', date_key, 'amount', amount, 'method', method,
              'note', note, 'deleted', deleted, 'version', version, 'edited_at', edited_at, 'rev', rev) order by rev)
            from public.milkbook_payments where household_id = hh and rev > lo), '[]'::jsonb),
    'settings', (select jsonb_build_object('data', data, 'version', version, 'edited_at', edited_at, 'rev', rev)
            from public.milkbook_settings where household_id = hh and rev > lo),
    'cursor', greatest(coalesce(since, 0),
            coalesce((select max(rev) from public.milkbook_days where household_id = hh), 0),
            coalesce((select max(rev) from public.milkbook_payments where household_id = hh), 0),
            coalesce((select max(rev) from public.milkbook_settings where household_id = hh), 0)),
    'applied', n_applied,
    'conflicts', n_conf,
    'server_time', now());
end $$;

-- ───────────────────────── Accounts (App Store guideline 5.1.1(v)) ─────────────────────────

-- Internal: removes a user. A shared household passes to the longest-standing other member;
-- a household with no one else is deleted with all its records.
create or replace function public.milkbook_remove_user(target uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare hh uuid; heir uuid;
begin
  select household_id into hh from public.milkbook_members where user_id = target;
  if hh is not null then
    select user_id into heir from public.milkbook_members
     where household_id = hh and user_id <> target order by joined_at limit 1;
    if heir is null then
      delete from public.milkbook_households where id = hh;
    else
      update public.milkbook_households set owner_id = heir where id = hh and owner_id = target;
      update public.milkbook_members set role = 'owner' where user_id = heir
        and not exists (select 1 from public.milkbook_members where household_id = hh and role = 'owner' and user_id <> target);
      delete from public.milkbook_members where user_id = target;
    end if;
  end if;
  delete from public.milkbook_households where owner_id = target;
  delete from auth.users where id = target;
end $$;

create or replace function public.milkbook_delete_account() returns void
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  perform public.milkbook_remove_user(auth.uid());
end $$;

-- Error reports: message, app version and platform only; max 20 an hour per user.
create or replace function public.milkbook_log_error(platform text, app_version text, message text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then return; end if;
  if (select count(*) from public.milkbook_client_errors
       where user_id = auth.uid() and created_at > now() - interval '1 hour') >= 20 then return; end if;
  insert into public.milkbook_client_errors (platform, app_version, message)
  values (case when platform = 'ios' then 'ios' else 'web' end, left(coalesce(app_version, ''), 20), left(coalesce(message, ''), 500));
  -- Retention promised in the Privacy Policy: error reports are kept for up to 90 days.
  delete from public.milkbook_client_errors where created_at < now() - interval '90 days';
end $$;

-- ───────────────────────── Admin (privacy-first: totals + account metadata only) ─────────────────────────

create or replace function public.milkbook_admin_overview() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare r jsonb;
begin
  if not public.milkbook_is_admin() then raise exception 'Not allowed'; end if;
  with act as (
    select household_id, max(updated_at) last from (
      select household_id, updated_at from public.milkbook_days
      union all select household_id, updated_at from public.milkbook_payments
      union all select household_id, updated_at from public.milkbook_settings) x group by household_id)
  select jsonb_build_object(
    'users', (select count(*) from public.milkbook_members),
    'households', (select count(*) from public.milkbook_households),
    'shared_households', (select count(*) from (select household_id from public.milkbook_members group by household_id having count(*) > 1) s),
    'active_7d', (select count(*) from act where last > now() - interval '7 days'),
    'active_30d', (select count(*) from act where last > now() - interval '30 days'),
    'signups_30d', (select count(*) from public.milkbook_members where joined_at > now() - interval '30 days'),
    'day_entries', (select count(*) from public.milkbook_days where not deleted),
    'payments', (select count(*) from public.milkbook_payments where not deleted),
    'conflicts_30d', (select count(*) from public.milkbook_conflicts where resolved_at > now() - interval '30 days'),
    'errors_7d', (select count(*) from public.milkbook_client_errors where created_at > now() - interval '7 days'),
    'signups_by_day', coalesce((select jsonb_agg(jsonb_build_object('day', d::date, 'n', coalesce(c.n, 0)) order by d)
        from generate_series(current_date - 29, current_date, interval '1 day') d
        left join (select joined_at::date dd, count(*) n from public.milkbook_members group by 1) c on c.dd = d::date), '[]'::jsonb),
    'recent_errors', coalesce((select jsonb_agg(jsonb_build_object('at', created_at, 'platform', platform, 'version', app_version, 'message', message) order by created_at desc)
        from (select * from public.milkbook_client_errors order by created_at desc limit 20) e), '[]'::jsonb)
  ) into r;
  return r;
end $$;

create or replace function public.milkbook_admin_find(email_query text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.milkbook_is_admin() then raise exception 'Not allowed'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
      'user_id', u.id, 'email', u.email, 'created_at', u.created_at, 'last_sign_in_at', u.last_sign_in_at,
      'email_confirmed', u.email_confirmed_at is not null, 'household_id', m.household_id, 'role', m.role,
      'members', (select count(*) from public.milkbook_members x where x.household_id = m.household_id),
      'day_entries', (select count(*) from public.milkbook_days d where d.household_id = m.household_id and not d.deleted),
      'payments', (select count(*) from public.milkbook_payments p where p.household_id = m.household_id and not p.deleted),
      'last_activity', (select max(updated_at) from public.milkbook_days d where d.household_id = m.household_id)))
    from auth.users u left join public.milkbook_members m on m.user_id = u.id
    where u.email ilike '%' || trim(email_query) || '%' and length(trim(email_query)) >= 3
    limit 20), '[]'::jsonb);
end $$;

create or replace function public.milkbook_admin_delete_user(target uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.milkbook_is_admin() then raise exception 'Not allowed'; end if;
  if target = auth.uid() then raise exception 'Use Delete account in the app for your own account.'; end if;
  perform public.milkbook_remove_user(target);
end $$;

-- Admin management: list, add (by email of an existing account) and remove admins.
create or replace function public.milkbook_admin_list() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.milkbook_is_admin() then raise exception 'Not allowed'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('user_id', a.user_id, 'email', u.email, 'added_at', a.added_at,
           'is_me', a.user_id = auth.uid()) order by a.added_at)
    from public.milkbook_admins a join auth.users u on u.id = a.user_id), '[]'::jsonb);
end $$;

create or replace function public.milkbook_admin_add(user_email text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare target uuid;
begin
  if not public.milkbook_is_admin() then raise exception 'Not allowed'; end if;
  select id into target from auth.users u where lower(u.email) = lower(trim(user_email));
  if target is null then raise exception 'No MilkBook account uses that email. Ask them to sign up first.'; end if;
  insert into public.milkbook_admins (user_id) values (target) on conflict do nothing;
  return public.milkbook_admin_list();
end $$;

create or replace function public.milkbook_admin_remove(target uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if not public.milkbook_is_admin() then raise exception 'Not allowed'; end if;
  if (select count(*) from public.milkbook_admins) <= 1 then raise exception 'You can’t remove the last admin.'; end if;
  delete from public.milkbook_admins where user_id = target;
  return public.milkbook_admin_list();
end $$;


-- ───────────────────────── Permissions ─────────────────────────

revoke all on function public.milkbook_remove_user(uuid) from public, anon, authenticated;
revoke all on function public.milkbook_touch() from public, anon, authenticated;
do $$ declare f text; begin
  for f in select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname like 'milkbook\_%'
             and p.proname not in ('milkbook_remove_user', 'milkbook_touch') loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;

-- ───────────────────────── Realtime ─────────────────────────

alter publication supabase_realtime add table public.milkbook_days, public.milkbook_payments,
  public.milkbook_settings, public.milkbook_members;

-- ───────────────────────── Admin access ─────────────────────────
-- After signing up in the app, make yourself an admin (replace the email):
-- insert into public.milkbook_admins (user_id) select id from auth.users where email = 'you@example.com';
