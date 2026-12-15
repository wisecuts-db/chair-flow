-- =====================================================================
-- "View as" (testing): an Executive can use the app as any team member —
-- same screens, same data access — and switch back. The database treats
-- them as that person (my_role, my_membership, permissions, RLS), and
-- Executive powers are paused while viewing. Ends by itself after 12 hours.
-- Every change made while viewing as someone is logged with the real user.
-- =====================================================================

create table if not exists view_as (
  user_id       uuid primary key references auth.users(id) on delete cascade,  -- the Executive
  membership_id uuid references memberships(id) on delete cascade,             -- who they're viewing as
  active        boolean not null default false,
  started_at    timestamptz not null default now()
);
alter table view_as enable row level security;   -- no policies: only the functions below touch it

-- The real Executive check, ignoring "view as".
create or replace function is_real_super_admin(uid uuid default auth.uid())
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from platform_admins pa where pa.user_id = uid and pa.active)
$$;
revoke execute on function is_real_super_admin(uuid) from public, anon, authenticated;

-- Who the database should treat the signed-in person as.
create or replace function acting_user()
returns uuid language sql stable security definer set search_path = public as $$
  select coalesce(
    (select m.user_id from view_as v join memberships m on m.id = v.membership_id
      where v.user_id = auth.uid() and v.active and v.started_at > now() - interval '12 hours'
        and m.status = 'active' and is_real_super_admin(auth.uid())),
    auth.uid())
$$;
grant execute on function acting_user() to authenticated;

create or replace function is_viewing_as()
returns boolean language sql stable security definer set search_path = public as $$
  select acting_user() is distinct from auth.uid()
$$;
grant execute on function is_viewing_as() to authenticated;

-- Helpers now follow the acting user
create or replace function my_role(loc uuid)
returns member_role language sql stable security definer set search_path = public as $$
  select role from memberships
  where location_id = loc and user_id = acting_user() and status = 'active'
$$;

create or replace function my_membership(loc uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select id from memberships
  where location_id = loc and user_id = acting_user() and status = 'active'
$$;

create or replace function is_my_membership(mid uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from memberships where id = mid and user_id = acting_user())
$$;

create or replace function is_business_owner(bid uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from businesses where id = bid and owner_id = acting_user())
      or is_super_admin()
$$;

-- Executive powers are paused while viewing as someone else
create or replace function is_super_admin(uid uuid default auth.uid())
returns boolean language sql stable security definer set search_path = public as $$
  select is_real_super_admin(uid)
     and not (uid = auth.uid() and is_viewing_as())
$$;

-- Start / stop
create or replace function start_view_as(p_membership uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m record;
begin
  if not is_real_super_admin(auth.uid()) then raise exception 'Only Executives can use View as'; end if;
  select ms.id, ms.role, ms.location_id, ms.user_id, coalesce(nullif(p.full_name, ''), p.email, 'Team member') as name
    into m
  from memberships ms left join profiles p on p.id = ms.user_id
  where ms.id = p_membership and ms.status = 'active';
  if m.id is null then raise exception 'That team member isn''t active'; end if;
  if m.user_id = auth.uid() then raise exception 'That''s you'; end if;
  insert into view_as (user_id, membership_id, active, started_at) values (auth.uid(), m.id, true, now())
  on conflict (user_id) do update set membership_id = excluded.membership_id, active = true, started_at = now();
  return jsonb_build_object('membership_id', m.id, 'role', m.role, 'location_id', m.location_id, 'name', m.name);
end $$;
revoke execute on function start_view_as(uuid) from public, anon;
grant execute on function start_view_as(uuid) to authenticated;

create or replace function stop_view_as()
returns void language sql security definer set search_path = public as $$
  update view_as set active = false where user_id = auth.uid()
$$;
revoke execute on function stop_view_as() from public, anon;
grant execute on function stop_view_as() to authenticated;

-- What the app shows in its "Viewing as" banner
create or replace function my_view_as()
returns jsonb language sql stable security definer set search_path = public as $$
  select case when is_viewing_as() then (
    select jsonb_build_object('membership_id', m.id, 'role', m.role, 'location_id', m.location_id,
                              'user_id', m.user_id, 'name', coalesce(nullif(p.full_name, ''), p.email, 'Team member'),
                              'started_at', v.started_at)
    from view_as v join memberships m on m.id = v.membership_id left join profiles p on p.id = m.user_id
    where v.user_id = auth.uid()) end
$$;
grant execute on function my_view_as() to authenticated;

-- Audit: always record the real person, even while viewing as someone
alter table audit_log add column if not exists real_user_id uuid default auth.uid();
