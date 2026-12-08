import { useCallback, useEffect, useState } from 'react';
import { View } from 'react-native';
import { router, useLocalSearchParams } from 'expo-router';
import { useShop } from '../../lib/shop';
import { ROLE_LABEL } from '../../lib/format';
import { rentBadge } from '../../lib/rentStatus';
import Back from '../../components/Back';
import { Badge, Button, C, ErrorText, H2, Item, List, Row, Screen, T, Title } from '../../components/ui';

const GROUPS = [
  ['Managers', (r) => r === 'manager' || r === 'partner'],
  ['Barbers', (r) => r === 'barber'],
  ['Booth renters', (r) => r === 'renter'],
];

export default function LocationWorkers() {
  const { id, name } = useLocalSearchParams();
  const { sb, memberships, pickLocation } = useShop();
  const mine = memberships.find((m) => m.location_id === id);
  const isOwner = mine && mine.role === 'owner';
  const [staff, setStaff] = useState([]);
  const [rent, setRent] = useState({});
  const [loc, setLoc] = useState(null);
  const [error, setError] = useState('');

  const load = useCallback(async () => {
    setError('');
    const [s, b, l] = await Promise.all([
      sb.rpc('location_staff', { loc: id }),
      sb.rpc('rent_board', { loc: id }),
      sb.from('locations').select('name, address').eq('id', id).maybeSingle(),
    ]);
    if (s.error) setError(s.error.message);
    setStaff((s.data || []).filter((m) => m.role !== 'owner' && m.status === 'active'));
    const byRenter = {};
    ((b.data && b.data.renters) || []).forEach((r) => { byRenter[r.renter_id] = r; });
    setRent(byRenter);
    setLoc(l.data || null);
  }, [sb, id]);

  useEffect(() => { load(); }, [load]);

  const overdue = staff.filter((m) => rent[m.membership_id] && rent[m.membership_id].weeks_late > 0).length;

  async function openHere(path) {
    if (mine) await pickLocation(id);
    router.push(path);
  }

  return (
    <Screen onRefresh={load}>
      <Back />
      <Title sub={loc && loc.address ? loc.address : 'Location'}>{(loc && loc.name) || name}</Title>
      <ErrorText>{error}</ErrorText>
      <Row wrap>
        <Badge kind="plain">{staff.length} {staff.length === 1 ? 'worker' : 'workers'}</Badge>
        {overdue > 0 ? <Badge kind="bad">{overdue} overdue on rent</Badge> : null}
      </Row>
      {isOwner ? (
        <Row>
          <Button small title="Invite worker" onPress={() => openHere('/staff')} style={{ flex: 1 }} />
          <Button small title="Rent ledger" onPress={() => openHere('/rent')} style={{ flex: 1 }} />
        </Row>
      ) : null}

      {GROUPS.map(([label, test]) => {
        const people = staff.filter((m) => test(m.role));
        if (!people.length) return null;
        return (
          <View key={label} style={{ gap: 8 }}>
            <H2>{label}</H2>
            <List>
              {people.map((m, i) => {
                const badge = m.role === 'renter' ? rentBadge(rent[m.membership_id]) : null;
                return (
                  <Item
                    key={m.membership_id}
                    last={i === people.length - 1}
                    onPress={() => router.push({ pathname: '/worker/[id]', params: { id: m.membership_id, name: m.name, loc: id } })}
                  >
                    <View style={{ flex: 1, gap: 4 }}>
                      <Row wrap>
                        <T strong>{m.name}</T>
                        {badge ? <Badge kind={badge[0]}>{badge[1]}</Badge> : null}
                      </Row>
                      <T tiny muted>{ROLE_LABEL[m.role]}{m.chair ? ` · ${m.chair}` : ''}</T>
                    </View>
                    <T style={{ color: C.muted, fontSize: 20 }}>›</T>
                  </Item>
                );
              })}
            </List>
          </View>
        );
      })}
      {staff.length === 0 && !error ? <T small muted>No workers here yet. Tap Invite worker to add managers, barbers and booth renters.</T> : null}
    </Screen>
  );
}
