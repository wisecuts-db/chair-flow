-- =====================================================================
-- Locations tab: owners add locations and see every location's workers,
-- with an overdue-rent flag.
-- =====================================================================

-- Locations I own or manage, with worker count and how many are overdue on rent.
-- Runs with the caller's access, so overdue counts only show to people allowed to see rent.
create or replace function my_locations_overview()
returns table (location_id uuid, business_id uuid, name text, address text, timezone text, my_role member_role,
               workers bigint, overdue bigint, grace bigint)
language sql stable security invoker set search_path = public as $$
  select l.id, l.business_id, l.name, l.address, l.timezone, m.role,
         (select count(*) from memberships w where w.location_id = l.id and w.status = 'active' and w.role <> 'owner'),
         (select count(distinct v.renter_id) from rent_status_view v
           join memberships w on w.id = v.renter_id and w.status = 'active'
           where v.location_id = l.id and v.display_status = 'late'),
         (select count(distinct v.renter_id) from rent_status_view v
           join memberships w on w.id = v.renter_id and w.status = 'active'
           where v.location_id = l.id and v.display_status = 'grace')
  from memberships m
  join locations l on l.id = m.location_id
  where m.user_id = auth.uid() and m.status = 'active' and m.role in ('owner', 'manager', 'partner')
  order by l.created_at
$$;
grant execute on function my_locations_overview() to authenticated;

-- Add a location to a business I own (executives can add to any business).
-- Triggers already make the business owner and the executives owners of it
-- and set default access for managers and barbers.
create or replace function add_location(p_business uuid, p_name text, p_address text default null,
                                        p_timezone text default 'America/New_York')
returns uuid language plpgsql security definer set search_path = public as $$
declare l uuid;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if not (is_business_owner(p_business) or is_super_admin()) then
    raise exception 'Only the owner can add locations';
  end if;
  if coalesce(trim(p_name), '') = '' then raise exception 'Give the location a name'; end if;
  if not exists (select 1 from pg_timezone_names where name = p_timezone) then
    raise exception 'Unknown time zone %', p_timezone;
  end if;
  insert into locations (business_id, name, address, timezone)
  values (p_business, trim(p_name), nullif(trim(coalesce(p_address, '')), ''), p_timezone)
  returning id into l;
  -- the person adding it is an owner there too (e.g. an executive adding to another business)
  insert into memberships (location_id, user_id, role, status, bookable)
  values (l, auth.uid(), 'owner', 'active', false)
  on conflict (location_id, user_id) do update set role = 'owner', status = 'active';
  return l;
end $$;
revoke execute on function add_location(uuid, text, text, text) from public, anon;
grant execute on function add_location(uuid, text, text, text) to authenticated;
