-- =====================================================================
-- One "Barber" role. Booth renters become barbers with the same access;
-- weekly booth rent can be set on any barber. Owners see every barber's
-- sales and clients. (The enum value 'renter' stays but is no longer used.)
-- =====================================================================

-- Anything still trying to save 'renter' is saved as 'barber'
create or replace function normalize_barber_role()
returns trigger language plpgsql as $$
begin
  if new.role = 'renter' then new.role := 'barber'; end if;
  return new;
end $$;
drop trigger if exists memberships_normalize_role on memberships;
create trigger memberships_normalize_role before insert or update of role on memberships
  for each row execute function normalize_barber_role();
drop trigger if exists invites_normalize_role on invites;
create trigger invites_normalize_role before insert or update of role on invites
  for each row execute function normalize_barber_role();

-- Managers with "manage others' schedules" now cover every barber
drop policy if exists appointments_manage_others on appointments;
create policy appointments_manage_others on appointments for all
  using (has_permission(location_id, 'schedule.manage_others'))
  with check (has_permission(location_id, 'schedule.manage_others'));

-- Every barber records sales the same way
drop policy if exists sales_shop_write on sales;
create policy sales_shop_write on sales for insert
  with check (not renter_owned and is_member(location_id));

-- Booth rent can be set on any barber; profile shows rent for anyone who has it
do $$
declare def text;
begin
  select pg_get_functiondef('public.set_weekly_rent'::regproc) into def;
  def := replace(def, 'where id = p_renter and role = ''renter''', 'where id = p_renter and role in (''barber'', ''renter'')');
  def := replace(def, 'That person isn''''t a booth renter', 'Booth rent can only be set on a barber');
  execute def;

  select pg_get_functiondef('public.barber_summary'::regproc) into def;
  def := replace(def, 'show_money := m.role <> ''renter'' or', 'show_money := true or');
  def := replace(def, '''rent'', case when m.role = ''renter'' then (',
                      '''rent'', case when exists (select 1 from rent_charges rc where rc.renter_id = m.id) then (');
  execute def;
end $$;

-- One-time data change (run once with execute_sql): renters -> barbers,
-- their private clients and sales become regular shop clients and sales.
create or replace function merge_renters_into_barbers()
returns jsonb language plpgsql security definer set search_path = public as $$
declare a int; b int; c int; d int;
begin
  update memberships set role = 'barber' where role = 'renter';
  get diagnostics a = row_count;
  update invites set role = 'barber' where role = 'renter';
  get diagnostics b = row_count;
  update clients set preferred_barber = coalesce(preferred_barber, renter_id), renter_id = null where renter_id is not null;
  get diagnostics c = row_count;
  update sales set renter_owned = false where renter_owned;
  get diagnostics d = row_count;
  return jsonb_build_object('members', a, 'invites', b, 'clients', c, 'sales', d);
end $$;
revoke execute on function merge_renters_into_barbers() from public, anon, authenticated;
