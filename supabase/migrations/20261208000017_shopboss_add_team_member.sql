-- =====================================================================
-- Add a team member by name and role (email optional).
--  * Email of an existing ShopBoss account -> they're added right away.
--  * Otherwise the member is created without a login so they show up on the
--    team, schedule, availability and rent right away. If an email was given,
--    the first time that person signs up / signs in with it they take over
--    that member (same history, rent and hours).
-- =====================================================================

create table if not exists placeholder_users (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now()
);
alter table placeholder_users enable row level security;   -- no policies: not readable from the app

alter table invites add column if not exists membership_id uuid references memberships(id) on delete cascade;

create or replace function is_placeholder(uid uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from placeholder_users where user_id = uid)
$$;
revoke execute on function is_placeholder(uuid) from public, anon, authenticated;

-- Move a no-login member over to a real account (if that account isn't already at the location).
create or replace function claim_placeholder_member(p_membership uuid, p_user uuid)
returns boolean language plpgsql security definer set search_path = public as $$
declare old uuid; loc uuid; oldp profiles%rowtype;
begin
  select user_id, location_id into old, loc from memberships where id = p_membership;
  if old is null or not is_placeholder(old) then return false; end if;
  if exists (select 1 from memberships where location_id = loc and user_id = p_user) then return false; end if;
  select * into oldp from profiles where id = old;
  update memberships set user_id = p_user, status = 'active' where id = p_membership;
  update profiles set full_name = coalesce(nullif(full_name, ''), oldp.full_name),
                      phone = coalesce(phone, oldp.phone)
  where id = p_user;
  update invites set accepted_at = now() where membership_id = p_membership and accepted_at is null;
  return true;
end $$;
revoke execute on function claim_placeholder_member(uuid, uuid) from public, anon, authenticated;

create or replace function add_team_member(loc uuid, p_name text, p_role member_role,
                                           p_email text default null, p_phone text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare em text := lower(nullif(trim(coalesce(p_email, '')), '')); ph text := nullif(trim(coalesce(p_phone, '')), '');
        nm text := nullif(trim(coalesce(p_name, '')), ''); uid uuid; mid uuid;
begin
  if not has_permission(loc, 'staff.manage') then raise exception 'You can''t add people at this location'; end if;
  if p_role = 'owner' then raise exception 'Owners can''t be added here'; end if;
  if p_role in ('manager', 'partner') and not is_owner(loc) then raise exception 'Only the owner can add managers'; end if;
  if nm is null then raise exception 'Enter their name'; end if;
  if em is not null and em !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    raise exception 'That email doesn''t look right';
  end if;

  -- Already has a ShopBoss account: add them directly.
  if em is not null then
    select u.id into uid from auth.users u where lower(u.email) = em and not is_placeholder(u.id) limit 1;
    if uid is not null then
      insert into memberships (location_id, user_id, role, status, bookable)
      values (loc, uid, p_role, 'active', p_role not in ('manager', 'partner'))
      on conflict (location_id, user_id) do update set role = excluded.role, status = 'active'
      returning id into mid;
      update profiles set full_name = coalesce(nullif(full_name, ''), nm), phone = coalesce(phone, ph) where id = uid;
      return mid;
    end if;
    if exists (select 1 from invites i join memberships m on m.id = i.membership_id
               where i.location_id = loc and lower(i.email) = em and i.accepted_at is null and m.status = 'active') then
      raise exception 'Someone with that email is already on the team here';
    end if;
  end if;

  -- No account yet: member without a login.
  uid := gen_random_uuid();
  insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
  values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
          'member-' || uid || '@no-login.shopboss.invalid', jsonb_build_object('full_name', nm), now(), now());
  insert into placeholder_users (user_id) values (uid);
  insert into profiles (id, full_name) values (uid, nm) on conflict (id) do nothing;
  update profiles set full_name = nm, email = em, phone = ph where id = uid;
  insert into memberships (location_id, user_id, role, status, bookable)
  values (loc, uid, p_role, 'active', p_role not in ('manager', 'partner'))
  returning id into mid;
  if em is not null then
    insert into invites (location_id, email, role, membership_id) values (loc, em, p_role, mid)
    on conflict (location_id, email) do update set role = excluded.role, membership_id = excluded.membership_id,
                                                   accepted_at = null, created_at = now();
  end if;
  return mid;
end $$;
revoke execute on function add_team_member(uuid, text, member_role, text, text) from public, anon;
grant execute on function add_team_member(uuid, text, member_role, text, text) to authenticated;

-- Give a no-login member an email so they can sign in later.
create or replace function set_member_email(p_membership uuid, p_email text)
returns text language plpgsql security definer set search_path = public as $$
declare loc uuid; uid uuid; r member_role; em text := lower(nullif(trim(coalesce(p_email, '')), '')); real uuid;
begin
  select location_id, user_id, role into loc, uid, r from memberships where id = p_membership;
  if loc is null or not has_permission(loc, 'staff.manage') then raise exception 'Not allowed'; end if;
  if not is_placeholder(uid) then raise exception 'This person already signs in with their own account'; end if;
  if em is null or em !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then raise exception 'That email doesn''t look right'; end if;
  update profiles set email = em where id = uid;
  select u.id into real from auth.users u where lower(u.email) = em and not is_placeholder(u.id) limit 1;
  if real is not null and claim_placeholder_member(p_membership, real) then return 'linked'; end if;
  -- retire any earlier pending email for this member
  update invites set accepted_at = now() where membership_id = p_membership and accepted_at is null and lower(email) <> em;
  insert into invites (location_id, email, role, membership_id) values (loc, em, r, p_membership)
  on conflict (location_id, email) do update set role = excluded.role, membership_id = excluded.membership_id,
                                                 accepted_at = null, created_at = now();
  return 'invited';
end $$;
revoke execute on function set_member_email(uuid, text) from public, anon;
grant execute on function set_member_email(uuid, text) to authenticated;

-- Which team members have no login yet (for the Team tab).
create or replace function team_logins(loc uuid)
returns table (membership_id uuid, has_login boolean, invite_email text)
language sql stable security definer set search_path = public as $$
  select m.id, not is_placeholder(m.user_id),
         (select i.email from invites i where i.membership_id = m.id and i.accepted_at is null limit 1)
  from memberships m
  where m.location_id = loc and has_permission(loc, 'staff.manage')
$$;
revoke execute on function team_logins(uuid) from public, anon;
grant execute on function team_logins(uuid) to authenticated;

-- Signing in: take over any no-login member added with my email, then the usual invites.
create or replace function accept_invites()
returns integer language plpgsql security definer set search_path = public as $$
declare n integer := 0; k integer := 0; me text; iv record;
begin
  select email into me from auth.users where id = auth.uid();
  if me is null or is_placeholder(auth.uid()) then return 0; end if;
  insert into profiles (id, email) values (auth.uid(), me) on conflict do nothing;
  for iv in
    select i.membership_id from invites i
    where lower(i.email) = lower(me) and i.accepted_at is null and i.membership_id is not null
  loop
    if claim_placeholder_member(iv.membership_id, auth.uid()) then n := n + 1; end if;
  end loop;
  insert into memberships (location_id, user_id, role, status)
  select i.location_id, auth.uid(), i.role, 'active' from invites i
  where lower(i.email) = lower(me) and i.accepted_at is null and i.membership_id is null
  on conflict (location_id, user_id) do update set status = 'active', role = excluded.role;
  get diagnostics k = row_count;
  n := n + k;
  update invites set accepted_at = now() where lower(email) = lower(me) and accepted_at is null;
  perform claim_super_admin(auth.uid());
  return n;
end $$;
revoke execute on function accept_invites() from public, anon;
grant execute on function accept_invites() to authenticated;
