import { useCallback, useEffect, useState } from 'react';
import { Share, Text, View } from 'react-native';
import { useLocalSearchParams } from 'expo-router';
import { useShop } from '../../lib/shop';
import { money } from '../../lib/format';
import Back from '../../components/Back';
import { Badge, Button, C, Card, ErrorText, Row, Screen, T } from '../../components/ui';

function when(iso, tz) {
  if (!iso) return '';
  try {
    return new Date(iso).toLocaleString('en-US', { timeZone: tz || undefined, month: 'short', day: 'numeric', year: 'numeric', hour: 'numeric', minute: '2-digit' });
  } catch {
    return new Date(iso).toLocaleString();
  }
}
const weekOf = (d) => new Date(`${d}T12:00:00`).toLocaleDateString('en-US', { month: 'short', day: 'numeric' });

export default function Receipt() {
  const { id } = useLocalSearchParams();
  const { sb } = useShop();
  const [r, setR] = useState(null);
  const [error, setError] = useState('');

  const load = useCallback(async () => {
    const { data, error: err } = await sb.rpc('rent_receipt', { p_claim: id });
    if (err) setError(err.message);
    else if (!data) setError('Receipt not found.');
    setR(data || null);
  }, [sb, id]);
  useEffect(() => { load(); }, [load]);

  function asText() {
    const lines = [
      `${r.business || r.shop} — Booth rent receipt #${r.receipt_no}`,
      r.shop + (r.address ? `, ${r.address}` : ''),
      '',
      `Barber: ${r.barber}`,
      `Amount: ${money(r.amount_cents)}`,
      `Paid by: ${r.method}${r.reference ? ` (${r.reference})` : ''}`,
      `Paid: ${when(r.paid_at, r.timezone)}`,
      `Confirmed: ${when(r.confirmed_at, r.timezone)} by ${r.confirmed_by}`,
      ...r.applied.map((a) => `  Week due ${weekOf(a.due_on)}: ${money(a.amount_cents)}`),
      `Balance after this payment: ${money(r.balance_after_cents || 0)}`,
    ];
    return lines.join('\n');
  }

  return (
    <Screen onRefresh={load}>
      <Back />
      <ErrorText>{error}</ErrorText>
      {r ? (
        <Card>
          <View style={{ alignItems: 'center', gap: 2, paddingVertical: 6 }}>
            <Text style={{ fontSize: 13, color: C.muted, letterSpacing: 1 }}>BOOTH RENT RECEIPT</Text>
            <Text style={{ fontSize: 22, fontWeight: '700', color: C.ink }}>{r.business || r.shop}</Text>
            <T small muted>{r.shop}{r.address ? ` · ${r.address}` : ''}</T>
          </View>
          <Row style={{ justifyContent: 'space-between', marginTop: 8 }}>
            <T strong>Receipt #{r.receipt_no || '—'}</T>
            <Badge kind={r.status === 'confirmed' ? 'good' : r.status === 'pending' ? 'warn' : 'bad'}>{r.status === 'confirmed' ? 'Paid' : r.status}</Badge>
          </Row>
          <Text style={{ fontSize: 34, fontWeight: '700', color: C.ink, marginVertical: 8 }}>{money(r.amount_cents)}</Text>
          {[
            ['Barber', r.barber],
            ['Paid by', `${r.method}${r.reference ? ` · ${r.reference}` : ''}`],
            ['Paid', when(r.paid_at, r.timezone)],
            ['Confirmed', r.confirmed_at ? `${when(r.confirmed_at, r.timezone)} · ${r.confirmed_by || 'Owner'}` : '—'],
          ].map(([k, v]) => (
            <Row key={k} style={{ justifyContent: 'space-between', paddingVertical: 4 }}>
              <T small muted>{k}</T>
              <T small style={{ flex: 1, textAlign: 'right' }}>{v}</T>
            </Row>
          ))}
          {r.applied.length > 0 ? (
            <View style={{ borderTopWidth: 1, borderTopColor: C.line, marginTop: 8, paddingTop: 8, gap: 4 }}>
              <T small strong>Applied to</T>
              {r.applied.map((a) => (
                <Row key={a.due_on} style={{ justifyContent: 'space-between' }}>
                  <T small>Week due {weekOf(a.due_on)}</T>
                  <T small>{money(a.amount_cents)}</T>
                </Row>
              ))}
            </View>
          ) : null}
          <Row style={{ justifyContent: 'space-between', borderTopWidth: 1, borderTopColor: C.line, marginTop: 8, paddingTop: 8 }}>
            <T small strong>Balance after this payment</T>
            <T small strong>{money(r.balance_after_cents || 0)}</T>
          </Row>
          {r.note ? <T tiny muted style={{ marginTop: 6 }}>Barber&apos;s note: {r.note}</T> : null}
        </Card>
      ) : null}
      {r && r.status === 'confirmed' ? <Button title="Share or save receipt" onPress={() => Share.share({ title: `Receipt #${r.receipt_no}`, message: asText() })} /> : null}
      <T tiny muted>Every payment, confirmation and decline is kept in the audit history and can&apos;t be edited.</T>
    </Screen>
  );
}
