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

revoke all on function public.milkbook_admin_list() from public, anon;
revoke all on function public.milkbook_admin_add(text) from public, anon;
revoke all on function public.milkbook_admin_remove(uuid) from public, anon;
grant execute on function public.milkbook_admin_list() to authenticated;
grant execute on function public.milkbook_admin_add(text) to authenticated;
grant execute on function public.milkbook_admin_remove(uuid) to authenticated;
