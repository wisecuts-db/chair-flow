-- =====================================================================
-- Test data for trying the app: seed_test_data(location) fills a shop with
-- staff, clients, appointments, sales, walk-ins, contracts and booth rent.
-- Everything it creates is listed in test_seed, and clear_test_data()
-- removes all of it. Test staff use @shopboss-test.example.com emails and
-- have no password, so nobody can sign in as them.
-- Run from SQL only (not callable from the app).
-- =====================================================================

create table if not exists test_seed (
  tbl  text not null,
  id   uuid not null,
  primary key (tbl, id)
);
alter table test_seed enable row level security;   -- no policies: invisible to the app

create or replace function seed_test_data(loc uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  biz uuid; tz text; today date; sat date; i int; d date; t timestamptz;
  staff jsonb := '[
    {"name":"Dana Price","role":"manager","license":"active","title":"Shop manager"},
    {"name":"Marcus Reed","role":"barber","license":"active","title":"Barber"},
    {"name":"Tony Alvarez","role":"barber","license":"active","title":"Barber","expires_days":20},
    {"name":"Jay Brooks","role":"renter","license":"active","title":"Booth renter","rent":17500},
    {"name":"Chris Lane","role":"renter","license":"pending","title":"Booth renter","rent":15000},
    {"name":"Andre Mills","role":"renter","license":"expired","title":"Booth renter","rent":20000}]';
  s jsonb; uid uuid; mid uuid; chair uuid; n int := 0;
  m_ids uuid[] := '{}'; m_roles text[] := '{}'; chairs uuid[] := '{}';
  svc_ids uuid[] := '{}'; svc_price int[] := '{}'; svc_min int[] := '{}';
  jay_svc uuid; cl uuid; cl_ids uuid[] := '{}'; renter_cl jsonb := '{}';
  first_names text[] := array['Jordan','Malik','Devin','Luis','Kevin','Brandon','Isaiah','Tyler','Omar','Eric',
                              'Darnell','Sam','Victor','Noah','Caleb','Xavier','Ryan','Terrell','Ben','Miguel',
                              'Aaron','Dre','Jamal','Cole','Ethan'];
  last_names text[]  := array['Carter','Johnson','Smith','Rivera','Nguyen','Hall','Wright','Brown','Hassan','Kim',
                              'Lewis','Patel','Gomez','Turner','Young','King','Scott','Green','Adams','Lopez',
                              'Baker','Moore','Ward','Price','Diaz'];
  appt uuid; st appt_status; src appt_source; k int; slot int; bi int; si int; price int; dur int; owner_renter boolean;
  cid uuid; ch uuid; plan uuid;
begin
  select business_id, timezone into biz, tz from locations where id = loc;
  if biz is null then raise exception 'No such location'; end if;
  if exists (select 1 from test_seed) then raise exception 'Test data already exists. Run clear_test_data() first.'; end if;
  perform setseed(0.42);
  today := (now() at time zone tz)::date;

  update locations set review_url = coalesce(review_url, 'https://g.page/r/test-shop-review'),
                       policies_text = coalesce(policies_text, 'Please arrive 5 minutes early. Cancel at least 2 hours ahead.')
  where id = loc;

  -- Chairs
  for i in 1..6 loop
    insert into chairs (location_id, label) values (loc, 'Chair ' || i) returning id into chair;
    chairs := chairs || chair; insert into test_seed values ('chairs', chair);
  end loop;

  -- Staff (auth user -> profile via trigger -> membership -> staff record -> hours)
  i := 0;
  for s in select * from jsonb_array_elements(staff) loop
    i := i + 1;
    uid := gen_random_uuid();
    insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at, email_confirmed_at)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
            lower(replace(s->>'name', ' ', '.')) || '@shopboss-test.example.com',
            jsonb_build_object('full_name', s->>'name'), now(), now(), now());
    update profiles set phone = '(555) 010-' || lpad((10 + i)::text, 4, '0') where id = uid;
    insert into test_seed values ('auth.users', uid);
    insert into placeholder_users (user_id) values (uid) on conflict do nothing;   -- shows as "no login" on Team
    insert into memberships (location_id, user_id, role, status, start_date, chair_id, bookable)
    values (loc, uid, (s->>'role')::member_role, 'active', today - 120 + i * 9,
            case when s->>'role' <> 'manager' then chairs[i] end, s->>'role' <> 'manager')
    returning id into mid;
    insert into test_seed values ('memberships', mid);
    m_ids := m_ids || mid; m_roles := m_roles || (s->>'role');
    insert into staff_records (membership_id, license_number, license_state, license_expires, license_status,
                               emergency_contact, job_title, pay_type, commission_pct)
    values (mid, 'VA-BR-' || (20410 + i * 137), 'VA',
            case when s->>'license' = 'expired' then today - 12
                 when s ? 'expires_days' then today + (s->>'expires_days')::int
                 else today + 300 + i * 30 end,
            s->>'license', 'Family · (555) 010-' || lpad((90 + i)::text, 4, '0'), s->>'title',
            case s->>'role' when 'renter' then 'booth_rent' when 'manager' then 'hourly' else 'commission' end,
            case when s->>'role' = 'barber' then 50 end);
    if s->>'role' <> 'manager' then
      for k in 2..6 loop   -- Tue-Sat
        insert into availability (membership_id, weekday, starts, ends) values (mid, k, '09:00', '19:00');
      end loop;
    end if;
  end loop;

  -- Services: shop menu + a renter's own service
  for s in select * from jsonb_array_elements('[
      {"n":"Haircut","p":3500,"m":30},{"n":"Skin fade","p":4500,"m":45},{"n":"Beard trim","p":2000,"m":20},
      {"n":"Cut + beard","p":5500,"m":60},{"n":"Kids cut","p":2500,"m":30}]') loop
    insert into services (location_id, name, price_cents, duration_min) values (loc, s->>'n', (s->>'p')::int, (s->>'m')::int)
    returning id into cid;
    insert into test_seed values ('services', cid);
    svc_ids := svc_ids || cid; svc_price := svc_price || (s->>'p')::int; svc_min := svc_min || (s->>'m')::int;
  end loop;
  insert into services (location_id, renter_id, name, price_cents, duration_min) values (loc, m_ids[4], 'Signature cut (Jay)', 5000, 45)
  returning id into jay_svc;
  insert into test_seed values ('services', jay_svc);

  -- Clients: 20 shop clients, plus private clients for two renters
  for i in 1..25 loop
    insert into clients (business_id, renter_id, full_name, phone, email, birthday, preferred_location, preferred_barber, marketing_opt_in, notes)
    values (biz, case when i between 21 and 23 then m_ids[4] when i > 23 then m_ids[5] end,
            first_names[i] || ' ' || last_names[i], '(555) 020-' || lpad(i::text, 4, '0'),
            case when i % 3 <> 0 then lower(first_names[i]) || '.' || lower(last_names[i]) || '@example.com' end,
            case when i % 4 = 0 then make_date(1985 + i, ((i * 5) % 12) + 1, ((i * 7) % 27) + 1)
                 when i = 2 then today + 3 end,
            loc, m_ids[2 + (i % 2)], i % 2 = 0,
            case i when 1 then 'Low fade, #2 on top. Likes hot towel.' when 5 then 'Sensitive skin, no alcohol aftershave.'
                   when 9 then 'Always runs 5 min late.' when 14 then 'Brings his son for kids cut.' end)
    returning id into cl;
    insert into test_seed values ('clients', cl);
    cl_ids := cl_ids || cl;
  end loop;

  -- Appointments over the last 3 weeks, today, and the next week (Tue-Sat)
  for d in select generate_series(today - 21, today + 7, interval '1 day')::date loop
    continue when extract(dow from d) in (0, 1);
    for bi in 2..6 loop                          -- Marcus, Tony, Jay, Chris, Andre
      for slot in 0..7 loop
        continue when random() < case when d < today then 0.35 when d = today then 0.25 else 0.55 end;
        owner_renter := m_roles[bi] = 'renter';
        if bi = 4 and random() < 0.4 then si := 0; else si := 1 + floor(random() * 5)::int; end if;
        price := case when si = 0 then 5000 else svc_price[si] end;
        dur := case when si = 0 then 45 else svc_min[si] end;
        t := ((d + time '09:00' + (slot * interval '75 minutes')) at time zone tz);
        cid := case when bi = 4 and random() < 0.5 then cl_ids[21 + floor(random() * 3)::int]
                    when bi = 5 and random() < 0.5 then cl_ids[24 + floor(random() * 2)::int]
                    else cl_ids[1 + floor(random() * 20)::int] end;
        st := case
          when t + dur * interval '1 minute' < now() then
            (case when random() < 0.08 then 'no_show' when random() < 0.08 then 'cancelled' else 'completed' end)::appt_status
          when t < now() then 'checked_in'
          when random() < 0.1 then 'cancelled'
          when random() < 0.5 then 'confirmed' else 'booked' end;
        src := (case when random() < 0.55 then 'online' when random() < 0.7 then 'staff' else 'walk_in' end)::appt_source;
        insert into appointments (location_id, barber_id, client_id, service_id, starts_at, ends_at, status, source, created_at,
                                  barber_new_notified_at, barber_reminded_at)
        values (loc, m_ids[bi], cid, case when si = 0 then jay_svc else svc_ids[si] end, t, t + dur * interval '1 minute', st, src,
                least(now(), t - interval '3 days'), now(), case when t < now() + interval '1 hour' then now() end)
        returning id into appt;
        insert into test_seed values ('appointments', appt);
        n := n + 1;
        if st = 'completed' then
          insert into sales (location_id, barber_id, appointment_id, client_id, kind, description, gross_cents, tip_cents,
                             renter_owned, is_walk_in, sold_at)
          values (loc, m_ids[bi], appt, cid, 'service', 'Appointment', price,
                  (price * (array[0, 10, 15, 20, 25])[1 + floor(random() * 5)::int] / 100),
                  owner_renter, src = 'walk_in', t + dur * interval '1 minute')
          returning id into ch;
          insert into test_seed values ('sales', ch);
          if random() < 0.12 then
            insert into sales (location_id, barber_id, client_id, kind, description, gross_cents, renter_owned, sold_at)
            values (loc, m_ids[bi], cid, 'retail', (array['Pomade', 'Beard oil', 'Shampoo'])[1 + floor(random() * 3)::int],
                    (array[1800, 2200, 1600])[1 + floor(random() * 3)::int], owner_renter, t + dur * interval '1 minute')
            returning id into ch;
            insert into test_seed values ('sales', ch);
          end if;
          if random() < 0.5 then
            insert into message_log (location_id, appointment_id, client_id, kind, created_at)
            values (loc, appt, cid, (array['receipt', 'review'])[1 + floor(random() * 2)::int], t + dur * interval '1 minute' + interval '5 minutes')
            returning id into ch;
            insert into test_seed values ('message_log', ch);
          end if;
        elsif st in ('booked', 'confirmed') and t < now() + interval '2 days' and random() < 0.6 then
          insert into message_log (location_id, appointment_id, client_id, kind, created_at)
          values (loc, appt, cid, 'reminder', least(now(), t - interval '1 day')) returning id into ch;
          insert into test_seed values ('message_log', ch);
        end if;
      end loop;
    end loop;
  end loop;

  -- Walk-in list today (if the shop is open today)
  if extract(dow from today) not in (0, 1) then
    for s in select * from jsonb_array_elements('[
        {"n":"Walk-in Mike","s":"served","b":2,"ago":180},{"n":"Walk-in Pete","s":"served","b":3,"ago":150},
        {"n":"Walk-in Rob","s":"served","b":5,"ago":120},{"n":"Walk-in Zay","s":"removed","b":0,"ago":110},
        {"n":"Walk-in Gabe","s":"assigned","b":2,"ago":40},{"n":"Walk-in Leo","s":"waiting","b":3,"ago":25},
        {"n":"Walk-in Juan","s":"waiting","b":0,"ago":15},{"n":"Walk-in Cam","s":"waiting","b":0,"ago":5}]') loop
      insert into walkins (location_id, name, phone, service_id, preferred_barber, status, assigned_to, joined_at)
      values (loc, s->>'n', '(555) 030-' || lpad((n % 97)::text, 4, '0'), svc_ids[1],
              case when (s->>'b')::int > 0 and s->>'s' = 'waiting' then m_ids[(s->>'b')::int] end,
              (s->>'s')::walkin_status,
              case when (s->>'b')::int > 0 and s->>'s' <> 'waiting' then m_ids[(s->>'b')::int] end,
              now() - ((s->>'ago')::int * interval '1 minute'))
      returning id into ch;
      insert into test_seed values ('walkins', ch);
      n := n + 1;
    end loop;
  end if;

  -- Contracts: Jay countersigned, Chris signed (waiting on owner), Andre sent (waiting on renter)
  sat := today - ((extract(dow from today)::int - 6 + 7) % 7);   -- most recent Saturday (today if Saturday)
  insert into contracts (location_id, renter_id, rent_cents, cadence, chair_id, start_date, status, sent_at, signed_at, countersigned_at)
  values (loc, m_ids[4], 17500, 'weekly', chairs[4], sat - 35, 'countersigned', now() - interval '40 days', now() - interval '39 days', now() - interval '38 days')
  returning id into ch; insert into test_seed values ('contracts', ch);
  insert into contracts (location_id, renter_id, rent_cents, cadence, chair_id, start_date, status, sent_at, signed_at)
  values (loc, m_ids[5], 15000, 'weekly', chairs[5], sat - 35, 'signed', now() - interval '6 days', now() - interval '2 days')
  returning id into ch; insert into test_seed values ('contracts', ch);
  insert into contracts (location_id, renter_id, rent_cents, cadence, chair_id, start_date, status, sent_at)
  values (loc, m_ids[6], 20000, 'weekly', chairs[6], sat - 14, 'sent', now() - interval '1 day')
  returning id into ch; insert into test_seed values ('contracts', ch);

  -- Booth rent: weekly plans (charges are created by the plan trigger)
  insert into rent_plans (location_id, renter_id, weekly_cents, start_date) values (loc, m_ids[4], 17500, sat - 34) returning id into plan;
  insert into test_seed values ('rent_plans', plan);
  insert into rent_plans (location_id, renter_id, weekly_cents, start_date) values (loc, m_ids[5], 15000, sat - 34) returning id into plan;
  insert into test_seed values ('rent_plans', plan);
  insert into rent_plans (location_id, renter_id, weekly_cents, start_date) values (loc, m_ids[6], 20000, sat - 20) returning id into plan;
  insert into test_seed values ('rent_plans', plan);
  insert into test_seed select 'rent_charges', id from rent_charges where renter_id = any (m_ids[4:6]);
  -- no stale reminders for weeks already gone by
  update rent_charges set reminded_at = now(), grace_notified_at = now(), late_notified_at = now()
  where renter_id = any (m_ids[4:6]) and due_on < sat;

  -- Jay: always on time (Saturday 2 PM). This week too if it's already Saturday afternoon.
  insert into rent_payments (charge_id, amount_cents, paid_at, method)
  select id, amount_cents, ((due_on + time '14:00') at time zone tz), 'cash'
  from rent_charges where renter_id = m_ids[4] and ((due_on + time '14:00') at time zone tz) < now();
  -- Chris: on time, then paid Monday (late), then half, then nothing -> behind
  insert into rent_payments (charge_id, amount_cents, paid_at, method)
  select id, amount_cents, ((due_on + time '13:00') at time zone tz), 'app' from rent_charges where renter_id = m_ids[5] and due_on in (sat - 28, sat - 21);
  insert into rent_payments (charge_id, amount_cents, paid_at, method)
  select id, amount_cents, ((due_on + 2 + time '11:00') at time zone tz), 'cash' from rent_charges where renter_id = m_ids[5] and due_on = sat - 14;
  insert into rent_payments (charge_id, amount_cents, paid_at, method, note)
  select id, 7500, ((due_on + 3 + time '16:00') at time zone tz), 'cash', 'Said the rest next week' from rent_charges where renter_id = m_ids[5] and due_on = sat - 7;
  -- Andre: first week waived (move-in), second week paid Sunday in the grace period
  update rent_charges set status = 'waived', note = 'First week free (move-in)' where renter_id = m_ids[6] and due_on = sat - 14;
  insert into rent_payments (charge_id, amount_cents, paid_at, method)
  select id, amount_cents, ((due_on + 1 + time '12:00') at time zone tz), 'card' from rent_charges where renter_id = m_ids[6] and due_on = sat - 7;

  return jsonb_build_object('staff', array_length(m_ids, 1), 'clients', array_length(cl_ids, 1),
    'appointments_and_walkins', n, 'services', 6,
    'sales', (select count(*) from test_seed where tbl = 'sales'),
    'rent_weeks', (select count(*) from test_seed where tbl = 'rent_charges'));
end $$;
revoke execute on function seed_test_data(uuid) from public, anon, authenticated;

create or replace function clear_test_data()
returns jsonb language plpgsql security definer set search_path = public as $$
declare ids uuid[]; mids uuid[]; out jsonb;
begin
  select array_agg(id) into mids from test_seed where tbl = 'memberships';
  select jsonb_object_agg(tbl, c) into out from (select tbl, count(*) c from test_seed group by tbl) x;
  delete from rent_payments where charge_id in (select id from rent_charges where renter_id = any (mids));
  delete from rent_charges where renter_id = any (mids);
  delete from rent_plans where renter_id = any (mids);
  delete from contracts where renter_id = any (mids);
  delete from message_log where id in (select id from test_seed where tbl = 'message_log')
     or appointment_id in (select id from test_seed where tbl = 'appointments');
  delete from sales where id in (select id from test_seed where tbl = 'sales') or barber_id = any (mids);
  delete from walkins where id in (select id from test_seed where tbl = 'walkins') or assigned_to = any (mids) or preferred_barber = any (mids);
  delete from appointments where id in (select id from test_seed where tbl = 'appointments') or barber_id = any (mids);
  delete from clients where id in (select id from test_seed where tbl = 'clients');
  update clients set preferred_barber = null where preferred_barber = any (mids);
  delete from services where id in (select id from test_seed where tbl = 'services');
  delete from memberships where id = any (mids);
  delete from chairs where id in (select id from test_seed where tbl = 'chairs');
  delete from push_tokens where user_id in (select id from test_seed where tbl = 'auth.users');
  delete from profiles where id in (select id from test_seed where tbl = 'auth.users');
  delete from auth.users where id in (select id from test_seed where tbl = 'auth.users');
  delete from test_seed;
  return coalesce(out, '{}'::jsonb);
end $$;
revoke execute on function clear_test_data() from public, anon, authenticated;
