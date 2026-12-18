-- Managers can pay booth rent too; chair changes are audited.
do $$
declare def text;
begin
  select pg_get_functiondef('public.set_weekly_rent'::regproc) into def;
  def := replace(def, 'role in (''barber'', ''renter'')', 'role in (''barber'', ''renter'', ''manager'', ''partner'')');
  def := replace(def, 'Booth rent can only be set on a barber', 'Booth rent can be set on barbers and managers');
  execute def;
end $$;

drop trigger if exists audit_chairs on chairs;
create trigger audit_chairs after insert or update on chairs
  for each row execute function audit_row();

-- Data fix applied 2026-12-18 (execute_sql): Alexandria chairs Chino/Chris/Gucci renamed Chair 1/2/3
-- (Jonathan seated in Chair 1); Springfield chair "3" renamed "Chair 3".
