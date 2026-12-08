import { useCallback, useEffect, useState } from 'react';
import { Pressable, View } from 'react-native';
import { router, useFocusEffect } from 'expo-router';
import { useShop } from '../../lib/shop';
import { Badge, Button, C, Card, ErrorText, Field, Picker, Row, Screen, T, Title } from '../../components/ui';

const TIME_ZONES = [
  { value: 'America/New_York', label: 'Eastern' },
  { value: 'America/Chicago', label: 'Central' },
  { value: 'America/Denver', label: 'Mountain' },
  { value: 'America/Phoenix', label: 'Arizona' },
  { value: 'America/Los_Angeles', label: 'Pacific' },
  { value: 'America/Anchorage', label: 'Alaska' },
  { value: 'Pacific/Honolulu', label: 'Hawaii' },
];

export default function Locations() {
  const { sb, reload } = useShop();
  const [rows, setRows] = useState([]);
  const [businesses, setBusinesses] = useState([]);
  const [adding, setAdding] = useState(false);
  const [error, setError] = useState('');

  const load = useCallback(async () => {
    const { data, error: err } = await sb.rpc('my_locations_overview');
    if (err) { setError(err.message); return; }
    setRows(data || []);
    const ownBiz = [...new Set((data || []).filter((r) => r.my_role === 'owner').map((r) => r.business_id))];
    if (ownBiz.length) {
      const b = await sb.from('businesses').select('id, name').in('id', ownBiz);
      setBusinesses(b.data && b.data.length ? b.data : ownBiz.map((id) => ({ id, name: 'My business' })));
    } else setBusinesses([]);
  }, [sb]);

  useEffect(() => { load(); }, [load]);
  useFocusEffect(useCallback(() => { load(); }, [load]));

  const canAdd = businesses.length > 0;

  return (
    <Screen onRefresh={load}>
      <Row style={{ justifyContent: 'space-between' }}>
        <Title>Locations</Title>
        {canAdd ? <Button small kind={adding ? 'plain' : 'dark'} title={adding ? 'Close' : '+ Add'} onPress={() => setAdding(!adding)} /> : null}
      </Row>
      <ErrorText>{error}</ErrorText>

      {adding ? (
        <AddLocation
          businesses={businesses}
          onAdd={async (v) => {
            setError('');
            const { data, error: err } = await sb.rpc('add_location', {
              p_business: v.business, p_name: v.name, p_address: v.address, p_timezone: v.tz,
            });
            if (err) { setError(err.message); return; }
            setAdding(false);
            await reload();
            await load();
            router.push({ pathname: '/location/[id]', params: { id: data, name: v.name } });
          }}
        />
      ) : null}

      {rows.map((r) => (
        <Pressable
          key={r.location_id}
          accessibilityRole="button"
          onPress={() => router.push({ pathname: '/location/[id]', params: { id: r.location_id, name: r.name } })}
        >
          <Card>
            <Row style={{ justifyContent: 'space-between' }}>
              <View style={{ flex: 1, gap: 2 }}>
                <T strong>{r.name}</T>
                {r.address ? <T small muted>{r.address}</T> : null}
                <T tiny muted>{r.workers} {Number(r.workers) === 1 ? 'worker' : 'workers'}{r.my_role !== 'owner' ? ' · you manage' : ''}</T>
              </View>
              <View style={{ alignItems: 'flex-end', gap: 4 }}>
                {Number(r.overdue) > 0 ? <Badge kind="bad">{r.overdue} overdue</Badge> : null}
                {Number(r.grace) > 0 ? <Badge kind="warn">{r.grace} in grace</Badge> : null}
                <T style={{ color: C.muted, fontSize: 20 }}>›</T>
              </View>
            </Row>
          </Card>
        </Pressable>
      ))}
      {rows.length === 0 && !error ? <T small muted>No locations yet.</T> : null}
    </Screen>
  );
}

function AddLocation({ businesses, onAdd }) {
  const [v, setV] = useState({ business: businesses[0].id, name: '', address: '', tz: 'America/New_York' });
  const [busy, setBusy] = useState(false);
  const set = (k) => (val) => setV({ ...v, [k]: val });
  return (
    <Card>
      <T strong>New location</T>
      {businesses.length > 1 ? (
        <Picker label="Business" value={v.business} onChange={set('business')} options={businesses.map((b) => ({ value: b.id, label: b.name }))} />
      ) : null}
      <Field label="Location name" value={v.name} onChangeText={set('name')} placeholder="Downtown" />
      <Field label="Address" value={v.address} onChangeText={set('address')} placeholder="123 Main St, Richmond, VA" />
      <Picker label="Time zone" value={v.tz} onChange={set('tz')} options={TIME_ZONES} />
      <T tiny muted>You and the executives become owners of it. Booth rent is due Saturday 5 PM there too.</T>
      <Button
        kind="dark"
        title="Add location"
        loading={busy}
        disabled={!v.name.trim()}
        onPress={async () => { setBusy(true); await onAdd(v); setBusy(false); }}
      />
    </Card>
  );
}
