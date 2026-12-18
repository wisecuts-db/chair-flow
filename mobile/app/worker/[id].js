import { useCallback, useEffect, useState } from 'react';
import { Text, View } from 'react-native';
import { router, useLocalSearchParams } from 'expo-router';
import { useShop } from '../../lib/shop';
import { money, shortDate, ROLE_LABEL } from '../../lib/format';
import { rentBadge } from '../../lib/rentStatus';
import Back from '../../components/Back';
import { Badge, Button, C, Card, ErrorText, H2, Item, List, Row, Screen, T, Title } from '../../components/ui';

const DAYS = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];

// "17:00:00" -> "5 PM", "09:30:00" -> "9:30 AM"
function clock(t) {
  const [h, m] = t.split(':').map(Number);
  const ampm = h >= 12 ? 'PM' : 'AM';
  const hh = h % 12 === 0 ? 12 : h % 12;
  return m ? `${hh}:${String(m).padStart(2, '0')} ${ampm}` : `${hh} ${ampm}`;
}

export default function Worker() {
  const { id, name, loc } = useLocalSearchParams();
  const { sb, memberships, pickLocation } = useShop();
  const mine = memberships.find((m) => m.location_id === loc);
  const isOwner = mine && mine.role === 'owner';
  const [p, setP] = useState(null);
  const [hours, setHours] = useState([]);
  const [off, setOff] = useState([]);
  const [rent, setRent] = useState(null);
  const [error, setError] = useState('');

  const load = useCallback(async () => {
    setError('');
    const [prof, av, to, board] = await Promise.all([
      sb.rpc('staff_profile', { mid: id }),
      sb.from('availability').select('weekday, starts, ends').eq('membership_id', id).order('weekday').order('starts'),
      sb.from('time_off').select('starts_at, ends_at, reason').eq('membership_id', id)
        .gte('ends_at', new Date().toISOString()).order('starts_at').limit(10),
      sb.rpc('rent_board', { loc }),
    ]);
    if (prof.error) setError(prof.error.message);
    setP(prof.data || null);
    setHours(av.data || []);
    setOff(to.data || []);
    setRent(((board.data && board.data.renters) || []).find((r) => r.renter_id === id) || null);
  }, [sb, id, loc]);

  useEffect(() => { load(); }, [load]);

  const role = p ? p.role : null;
  const isRenter = ['barber', 'renter', 'manager', 'partner'].includes(role);
  const badge = isRenter ? rentBadge(rent) : null;
  const w = rent ? rent.this_week : null;

  async function openRent() {
    if (mine) await pickLocation(loc);
    router.push('/rent');
  }

  return (
    <Screen onRefresh={load}>
      <Back />
      <Row wrap style={{ alignItems: 'center' }}>
        <Title sub={role ? `${ROLE_LABEL[role]}${p.chair ? ` · ${p.chair}` : ''}` : ''}>{(p && p.name) || name}</Title>
        {badge ? <Badge kind={badge[0]}>{badge[1]}</Badge> : null}
      </Row>
      <ErrorText>{error}</ErrorText>
      {p && (p.phone || p.email) ? <T small muted>{[p.phone, p.email].filter(Boolean).join(' · ')}</T> : null}

      {isRenter ? (
        <View style={{ gap: 8 }}>
          <H2>Booth rent</H2>
          <Card dark={!!(rent && rent.weeks_late > 0)}>
            {rent && rent.weekly_cents ? (
              <View style={{ gap: 4 }}>
                {rent.weeks_late > 0 ? (
                  <Text style={{ color: '#F2A07B', fontSize: 20, fontWeight: '700' }}>
                    Overdue: {money(rent.late_cents)} · {rent.weeks_late} {rent.weeks_late === 1 ? 'week' : 'weeks'} late
                  </Text>
                ) : (
                  <T strong>{badge ? badge[1] : ''}</T>
                )}
                <Text style={{ color: rent.weeks_late > 0 ? C.bg : C.ink, fontSize: 14 }}>
                  {money(rent.weekly_cents)} a week
                  {w ? ` · this week ${money(w.paid_cents)} of ${money(w.amount_cents)} paid` : ''}
                </Text>
                <Text style={{ color: rent.weeks_late > 0 ? C.darkMuted : C.muted, fontSize: 12 }}>
                  Due Saturday by 5 PM · total owed {money(rent.owed_cents)} · on time {rent.on_time_12w} of last 12 weeks
                  {rent.last_paid_at ? ` · last paid ${shortDate(rent.last_paid_at)}` : ''}
                </Text>
              </View>
            ) : (
              <T small muted>No weekly booth rent set for this barber.</T>
            )}
          </Card>
          {isOwner ? <Button small kind="dark" title={rent && rent.weekly_cents ? 'Record payment' : 'Set up weekly rent'} onPress={openRent} /> : null}
        </View>
      ) : role ? (
        <T small muted>{ROLE_LABEL[role]} · no booth rent.</T>
      ) : null}

      <View style={{ gap: 8 }}>
        <H2>Availability</H2>
        <List>
          {DAYS.map((d, i) => {
            const blocks = hours.filter((h) => h.weekday === i);
            return (
              <Item key={d} last={i === 6}>
                <T style={{ width: 110 }} strong={blocks.length > 0}>{d}</T>
                <T small muted={!blocks.length} style={{ flex: 1, textAlign: 'right' }}>
                  {blocks.length ? blocks.map((h) => `${clock(h.starts)} – ${clock(h.ends)}`).join(', ') : 'Off'}
                </T>
              </Item>
            );
          })}
        </List>
        {hours.length === 0 ? <T tiny muted>No working hours set yet.</T> : null}
      </View>

      {off.length > 0 ? (
        <View style={{ gap: 8 }}>
          <H2>Time off</H2>
          <List>
            {off.map((o, i) => (
              <Item key={o.starts_at} last={i === off.length - 1}>
                <T small style={{ flex: 1 }}>{shortDate(o.starts_at)} – {shortDate(o.ends_at)}</T>
                {o.reason ? <T tiny muted>{o.reason}</T> : null}
              </Item>
            ))}
          </List>
        </View>
      ) : null}

      <Button title="Full profile & history" onPress={() => router.push({ pathname: '/barber/[id]', params: { id, name: (p && p.name) || name } })} />
    </Screen>
  );
}
