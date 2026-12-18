-- =====================================================================
-- Barber reports a booth rent payment ("I paid") -> owner confirms ->
-- payment is applied to the oldest weeks owed, both get a receipt, and
-- every step is in the audit log.
-- =====================================================================

create table if not exists rent_payment_claims (
  id            uuid primary key default gen_random_uuid(),
  location_id   uuid not null references locations(id) on delete cascade,
  renter_id     uuid not null references memberships(id) on delete cascade,
  amount_cents  integer not null check (amount_cents > 0),
  method        text not null check (method in ('cashapp', 'zelle', 'venmo', 'cash', 'card', 'other')),
  reference     text,                       -- Cash App / Zelle confirmation, note on the payment
  note          text,
  paid_at       timestamptz not null default now(),
  status        text not null default 'pending' check (status in ('pending', 'confirmed', 'declined')),
  submitted_by  uuid default auth.uid(),
  created_at    timestamptz not null default now(),
  reviewed_by   uuid,
  reviewed_at   timestamptz,
  review_note   text,
  receipt_no    integer,
  applied       jsonb,                      -- weeks the money went to
  balance_after_cents integer
);
create index if not exists rent_claims_loc_idx on rent_payment_claims (location_id, status, created_at desc);
create index if not exists rent_claims_renter_idx on rent_payment_claims (renter_id, created_at desc);
create unique index if not exists rent_claims_receipt_no on rent_payment_claims (location_id, receipt_no) where receipt_no is not null;
alter table rent_payment_claims enable row level security;
create policy rent_claims_read on rent_payment_claims for select
  using (has_permission(location_id, 'rent.view') or is_my_membership(renter_id));
-- all writes go through the functions below

-- Audit: who it's about = the barber
do $$
declare def text;
begin
  select pg_get_functiondef('public.audit_row'::regproc) into def;
  if position('rent_payment_claims' in def) = 0 then
    def := replace(def, 'when ''rent_plans''   then (rec->>''renter_id'')::uuid',
                        'when ''rent_plans''   then (rec->>''renter_id'')::uuid
    when ''rent_payment_claims'' then (rec->>''renter_id'')::uuid');
    execute def;
  end if;
end $$;
drop trigger if exists audit_rent_payment_claims on rent_payment_claims;
create trigger audit_rent_payment_claims after insert or update on rent_payment_claims
  for each row execute function audit_row();

create or replace function rent_method_label(m text)
returns text language sql immutable as $$
  select case m when 'cashapp' then 'Cash App' when 'zelle' then 'Zelle' when 'venmo' then 'Venmo'
                when 'cash' then 'Cash' when 'card' then 'Card' else 'Other' end
$$;

-- Barber: "I paid"
create or replace function submit_rent_payment(loc uuid, p_amount_cents integer, p_method text,
                                               p_reference text default null, p_paid_at timestamptz default now(),
                                               p_note text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare mid uuid := my_membership(loc); owed integer; cid uuid; owners uuid[]; who text;
begin
  if mid is null then raise exception 'You''re not on the team at this location'; end if;
  if p_amount_cents is null or p_amount_cents <= 0 then raise exception 'Enter the amount you paid'; end if;
  if p_paid_at > now() + interval '5 minutes' then raise exception 'The payment date can''t be in the future'; end if;
  select coalesce(sum(balance_cents), 0) into owed from rent_status_view
  where renter_id = mid and display_status in ('due', 'grace', 'late');
  owed := owed - coalesce((select sum(amount_cents) from rent_payment_claims where renter_id = mid and status = 'pending'), 0);
  if owed <= 0 then raise exception 'You don''t owe anything right now (payments waiting for confirmation included)'; end if;
  if p_amount_cents > owed then
    raise exception 'That''s more than you owe right now (%).', to_char(owed / 100.0, 'FM$999,990.00');
  end if;

  insert into rent_payment_claims (location_id, renter_id, amount_cents, method, reference, note, paid_at)
  values (loc, mid, p_amount_cents, p_method, nullif(trim(coalesce(p_reference, '')), ''),
          nullif(trim(coalesce(p_note, '')), ''), coalesce(p_paid_at, now()))
  returning id into cid;

  select coalesce(nullif(p.full_name, ''), p.email, 'A barber') into who
  from memberships m join profiles p on p.id = m.user_id where m.id = mid;
  select array_agg(distinct user_id) into owners from memberships
  where location_id = loc and role = 'owner' and status = 'active';
  if owners is not null then
    perform send_push(owners, 'Booth rent paid — confirm',
      who || ' says they paid ' || to_char(p_amount_cents / 100.0, 'FM$999,990.00') || ' by ' || rent_method_label(p_method) || '. Tap to confirm.',
      jsonb_build_object('type', 'rent', 'location_id', loc, 'claim_id', cid));
  end if;
  return cid;
end $$;
revoke execute on function submit_rent_payment(uuid, integer, text, text, timestamptz, text) from public, anon;
grant execute on function submit_rent_payment(uuid, integer, text, text, timestamptz, text) to authenticated;

-- Barber can take back a payment that hasn't been confirmed yet
create or replace function cancel_rent_payment(p_claim uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  update rent_payment_claims set status = 'declined', reviewed_at = now(), reviewed_by = auth.uid(), review_note = 'Withdrawn by barber'
  where id = p_claim and status = 'pending' and is_my_membership(renter_id);
  if not found then raise exception 'That payment can''t be withdrawn'; end if;
end $$;
revoke execute on function cancel_rent_payment(uuid) from public, anon;
grant execute on function cancel_rent_payment(uuid) to authenticated;

-- Owner: confirm or decline
create or replace function review_rent_payment(p_claim uuid, p_confirm boolean, p_note text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare c rent_payment_claims%rowtype; res jsonb; uid uuid; nextno integer; left_owed integer;
begin
  select * into c from rent_payment_claims where id = p_claim for update;
  if c.id is null then raise exception 'Payment not found'; end if;
  if not is_owner(c.location_id) then raise exception 'Only the owner can confirm rent payments'; end if;
  if c.status <> 'pending' then raise exception 'This payment was already %', c.status; end if;
  select user_id into uid from memberships where id = c.renter_id;

  if not p_confirm then
    update rent_payment_claims set status = 'declined', reviewed_by = auth.uid(), reviewed_at = now(),
      review_note = nullif(trim(coalesce(p_note, '')), '') where id = c.id;
    perform send_push(array[uid], 'Rent payment not confirmed',
      'Your ' || to_char(c.amount_cents / 100.0, 'FM$999,990.00') || ' payment wasn''t confirmed'
      || coalesce(': ' || nullif(trim(coalesce(p_note, '')), ''), '.') ,
      jsonb_build_object('type', 'rent', 'location_id', c.location_id, 'claim_id', c.id));
    return jsonb_build_object('status', 'declined');
  end if;

  res := record_rent_payment(c.renter_id, c.amount_cents, c.method, c.paid_at,
           'Reported by barber' || coalesce(' · ref ' || c.reference, '') || ' · receipt for claim ' || c.id);
  perform pg_advisory_xact_lock(hashtext('rent_receipt_' || c.location_id));
  select coalesce(max(receipt_no), 1000) + 1 into nextno from rent_payment_claims where location_id = c.location_id;
  left_owed := (res->>'still_owed_cents')::int;
  update rent_payment_claims set status = 'confirmed', reviewed_by = auth.uid(), reviewed_at = now(),
    review_note = nullif(trim(coalesce(p_note, '')), ''), receipt_no = nextno,
    applied = res->'applied', balance_after_cents = left_owed
  where id = c.id;
  perform send_push(array[uid], 'Rent payment confirmed',
    'Receipt #' || nextno || ': ' || to_char(c.amount_cents / 100.0, 'FM$999,990.00') || ' received. '
    || case when left_owed > 0 then 'You still owe ' || to_char(left_owed / 100.0, 'FM$999,990.00') || '.' else 'You''re paid up.' end,
    jsonb_build_object('type', 'rent', 'location_id', c.location_id, 'claim_id', c.id));
  return jsonb_build_object('status', 'confirmed', 'receipt_no', nextno, 'still_owed_cents', left_owed);
end $$;
revoke execute on function review_rent_payment(uuid, boolean, text) from public, anon;
grant execute on function review_rent_payment(uuid, boolean, text) to authenticated;

-- Receipt (barber sees their own; owner / rent access sees all)
create or replace function rent_receipt(p_claim uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'receipt_no', c.receipt_no, 'status', c.status,
    'shop', l.name, 'address', l.address, 'business', b.name,
    'barber', coalesce(nullif(p.full_name, ''), p.email),
    'amount_cents', c.amount_cents, 'method', rent_method_label(c.method), 'reference', c.reference, 'note', c.note,
    'paid_at', c.paid_at, 'submitted_at', c.created_at,
    'confirmed_at', c.reviewed_at, 'confirmed_by', coalesce(nullif(rp.full_name, ''), rp.email),
    'review_note', c.review_note, 'applied', coalesce(c.applied, '[]'::jsonb), 'balance_after_cents', c.balance_after_cents,
    'timezone', l.timezone)
  from rent_payment_claims c
  join locations l on l.id = c.location_id
  join businesses b on b.id = l.business_id
  join memberships m on m.id = c.renter_id
  join profiles p on p.id = m.user_id
  left join profiles rp on rp.id = c.reviewed_by
  where c.id = p_claim and (has_permission(c.location_id, 'rent.view') or is_my_membership(c.renter_id))
$$;
grant execute on function rent_receipt(uuid) to authenticated;
