-- Move a team member to another location, rename a team member,
-- and never revive a removed member when someone signs in.

create or replace function move_member(p_membership uuid, p_location uuid, p_role member_role default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare m memberships%rowtype; newrole member_role; nid uuid;
begin
  select * into m from memberships where id = p_membership;
  if m.id is null then raise exception 'Team member not found'; end if;
  if m.role = 'owner' then raise exception 'Owners can''t be moved'; end if;
  if not has_permission(m.location_id, 'staff.manage') or not has_permission(p_location, 'staff.manage') then
    raise exception 'You need to manage staff at both locations';
  end if;
  if p_location = m.location_id then raise exception 'They''re already at this location'; end if;
  newrole := coalesce(p_role, m.role);
  if newrole = 'owner' then raise exception 'Owners can''t be added here'; end if;
  if newrole in ('manager', 'partner') and not is_owner(p_location) then raise exception 'Only the owner can add managers'; end if;

  insert into memberships (location_id, user_id, role, status, bookable)
  values (p_location, m.user_id, newrole, 'active', newrole not in ('manager', 'partner'))
  on conflict (location_id, user_id) do update set role = excluded.role, status = 'active'
  returning id into nid;

  update memberships set status = 'inactive', chair_id = null where id = m.id;
  -- a pending sign-in invite follows them
  update invites set location_id = p_location, role = newrole, membership_id = nid
  where membership_id = m.id and accepted_at is null
    and not exists (select 1 from invites x where x.location_id = p_location and lower(x.email) = lower(invites.email));
  return nid;
end $$;
revoke execute on function move_member(uuid, uuid, member_role) from public, anon;
grant execute on function move_member(uuid, uuid, member_role) to authenticated;

create or replace function rename_member(p_membership uuid, p_name text)
returns void language plpgsql security definer set search_path = public as $$
declare loc uuid; uid uuid; nm text := nullif(trim(coalesce(p_name, '')), '');
begin
  select location_id, user_id into loc, uid from memberships where id = p_membership;
  if loc is null then raise exception 'Team member not found'; end if;
  if not (has_permission(loc, 'staff.manage') or uid = auth.uid()) then raise exception 'Not allowed'; end if;
  if nm is null then raise exception 'Enter a name'; end if;
  update profiles set full_name = nm where id = uid;
end $$;
revoke execute on function rename_member(uuid, text) from public, anon;
grant execute on function rename_member(uuid, text) to authenticated;

do $$
declare def text;
begin
  select pg_get_functiondef('public.claim_placeholder_member'::regproc) into def;
  if position('removed members stay removed' in def) = 0 then
    def := replace(def, 'if old is null or not is_placeholder(old) then return false; end if;',
      'if old is null or not is_placeholder(old) then return false; end if;
  -- removed members stay removed
  if (select status from memberships where id = p_membership) <> ''active'' then return false; end if;');
    execute def;
  end if;
end $$;

-- Data fix applied 2026-12-18: Byron moved from Burke shop (manager) to Wisecuts Barber School as a barber
-- via move_member, run as admin@wisecuts.com.
