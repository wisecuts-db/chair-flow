import { useCallback, useEffect, useState } from 'react';
import { Alert, View } from 'react-native';
import { router } from 'expo-router';
import { useShop } from '../../lib/shop';
import { money, toCents, ROLE_LABEL, EXECUTIVE_LABEL } from '../../lib/format';
import { Badge, Button, C, Card, ErrorText, Field, H2, Item, List, Picker, Row, Screen, T, Title } from '../../components/ui';

export default function Staff() {
  const shop = useShop();
  const { sb, current, can } = shop;
  const loc = current ? current.location_id : null;
  const manage = can('staff.manage');
  const [staff, setStaff] = useState([]);
  const [invites, setInvites] = useState([]);
  const [chairs, setChairs] = useState([]);
  const [services, setServices] = useState([]);
  const [records, setRecords] = useState({});
  const [editing, setEditing] = useState(null);
  const [adding, setAdding] = useState(false);
  const [hasRent, setHasRent] = useState(false);
  const [logins, setLogins] = useState({});
  const [notice, setNotice] = useState('');
  const [error, setError] = useState('');

  const load = useCallback(async () => {
    if (!loc) return;
    const s = await sb.rpc('location_staff', { loc });
    setStaff(s.data || []);
    const rp = await sb.from('rent_plans').select('id').eq('renter_id', current.id).eq('active', true).limit(1);
    setHasRent(!!(rp.data && rp.data.length));
    const c = await sb.from('chairs').select('id, label').eq('location_id', loc).order('label');
    setChairs(c.data || []);
    const sv = await sb.from('services').select('id, name, price_cents, duration_min, renter_id, active').eq('location_id', loc).order('name');
    setServices(sv.data || []);
    if (manage) {
      const i = await sb.from('invites').select('id, email, role').eq('location_id', loc).is('accepted_at', null).is('membership_id', null);
      setInvites(i.data || []);
      const lg = await sb.rpc('team_logins', { loc });
      const map = {};
      (lg.data || []).forEach((x) => { map[x.membership_id] = x; });
      setLogins(map);
    }
    if (can('roster.view') && (s.data || []).length) {
      const r = await sb.from('staff_records').select('membership_id, license_number, license_expires')
        .in('membership_id', s.data.map((m) => m.membership_id));
      const map = {};
      (r.data || []).forEach((x) => { map[x.membership_id] = x; });
      setRecords(map);
    }
  }, [sb, loc, manage, can]);

  useEffect(() => { load(); }, [load]);

  async function run(promise) {
    setError('');
    const { error: err } = await promise;
    if (err) setError(err.message);
    await load();
  }

  if (!current) return null;
  // removed people don't show on the team
  const activeStaff = staff.filter((m) => m.status === 'active');
  const moveTargets = (shop.memberships || [])
    .filter((x) => x.location_id !== loc && (x.role === 'owner' || x.role === 'manager' || x.role === 'partner') && x.status === 'active')
    .map((x) => ({ value: x.location_id, label: (x.locations && x.locations.name) || 'Location' }));

  return (
    <Screen onRefresh={load}>
      <Title>{current.role === 'barber' || current.role === 'renter' ? 'Me' : 'Team'}</Title>
      {current.role !== 'owner' ? (
        <Button kind="dark" title="My profile, documents and analytics"
          onPress={() => router.push({ pathname: '/barber/[id]', params: { id: current.id, name: (shop.profile && shop.profile.full_name) || 'Me' } })} />
      ) : null}
      {hasRent ? <Button title="My booth rent" onPress={() => router.push('/rent')} /> : null}
      {current.role === 'owner' ? (
        <Row wrap>
          <Button title="Who sees what" onPress={() => router.push('/access')} style={{ flex: 1 }} />
          <Button title="Analytics" onPress={() => router.push('/analytics')} style={{ flex: 1 }} />
        </Row>
      ) : null}
      <ErrorText>{error}</ErrorText>

      {notice ? <T small style={{ color: C.good }}>{notice}</T> : null}
      <View style={{ gap: 8 }}>
        <Row style={{ justifyContent: 'space-between' }}>
          <H2>Team</H2>
          {manage ? <Button small kind={adding ? 'plain' : 'dark'} title={adding ? 'Close' : '+ Add'} onPress={() => { setAdding(!adding); setNotice(''); }} /> : null}
        </Row>
        {adding ? (
          <AddMember
            isOwner={current.role === 'owner'}
            onSave={async (v) => {
              setError(''); setNotice('');
              const { error: err } = await sb.rpc('add_team_member', { loc, p_name: v.name, p_role: v.role, p_email: v.email || null, p_phone: v.phone || null });
              if (err) { setError(err.message); return false; }
              setAdding(false);
              setNotice(`${v.name} was added to the team.`);
              await load();
              return true;
            }}
          />
        ) : null}
        <List>
          {activeStaff.map((m, i) => {
            const rec = records[m.membership_id];
            const open = editing === m.membership_id;
            return (
              <Item key={m.membership_id} last={i === activeStaff.length - 1} style={{ flexDirection: 'column', alignItems: 'stretch' }}>
                <Row style={{ justifyContent: 'space-between' }}>
                  <View style={{ flex: 1 }}>
                    <T strong>{m.name}</T>
                    <T tiny muted>
                      {(shop.executives || []).includes(m.user_id) ? EXECUTIVE_LABEL : ROLE_LABEL[m.role]}{m.email ? ` · ${m.email}` : ''}{logins[m.membership_id] && !logins[m.membership_id].has_login ? (logins[m.membership_id].invite_email ? ' · not signed in yet' : ' · no login') : ''}{rec && rec.license_expires ? ` · license exp. ${rec.license_expires}` : ''}
                    </T>
                  </View>
                  {m.chair ? <Badge>{m.chair}</Badge> : null}
                  {m.role !== 'owner' && (current.role === 'owner' || can('earnings.view_others') || can('roster.view') || m.membership_id === current.id) ? (
                    <Button small title="Profile" onPress={() => router.push({ pathname: '/barber/[id]', params: { id: m.membership_id, name: m.name } })} />
                  ) : null}
                  {shop.isExecutive && !shop.viewAs && m.membership_id !== current.id && !(shop.executives || []).includes(m.user_id) ? (
                    <Button small title="View as" onPress={async () => {
                      setError('');
                      const err = await shop.startViewAs(m.membership_id);
                      if (err) setError(err); else router.replace('/');
                    }} />
                  ) : null}
                  {manage && m.role !== 'owner' ? <Button small title={open ? 'Close' : 'Edit'} onPress={() => setEditing(open ? null : m.membership_id)} /> : null}
                </Row>
                {open ? (
                  <MemberEditor
                    member={m}
                    record={rec}
                    chairs={chairs}
                    canChangeLevel={current.role === 'owner'}
                    login={logins[m.membership_id]}
                    onEmail={async (email) => {
                      setError(''); setNotice('');
                      const { data, error: err } = await sb.rpc('set_member_email', { p_membership: m.membership_id, p_email: email });
                      if (err) return { ok: false, msg: err.message };
                      await load();
                      return { ok: true, msg: data === 'linked' ? `Saved. ${m.name} is now linked to their ShopBoss account.` : `Saved. When ${m.name} signs up in ShopBoss with ${email}, they take over this spot.` };
                    }}
                    onLevel={(role) => run(sb.from('memberships').update({ role }).eq('id', m.membership_id))}
                    onRename={async (name) => {
                      const r = await sb.rpc('rename_member', { p_membership: m.membership_id, p_name: name });
                      if (r.error) return { ok: false, msg: r.error.message };
                      await load();
                      return { ok: true, msg: 'Name saved.' };
                    }}
                    moveTargets={moveTargets}
                    onMove={(toLoc, toName) => Alert.alert(`Move ${m.name} to ${toName}?`, 'They come off this location (and their chair here) and join the other one with the same level.', [
                      { text: 'Cancel', style: 'cancel' },
                      { text: 'Move', onPress: () => { setEditing(null); run(sb.rpc('move_member', { p_membership: m.membership_id, p_location: toLoc })); } },
                    ])}
                    onChair={(chairId) => run((async () => {
                      if (chairId) {
                        const free = await sb.from('memberships').update({ chair_id: null }).eq('location_id', loc).eq('chair_id', chairId);
                        if (free.error) return free;
                      }
                      return sb.from('memberships').update({ chair_id: chairId }).eq('id', m.membership_id);
                    })())}
                    onLicense={(num, exp) => run(sb.from('staff_records').upsert({ membership_id: m.membership_id, license_number: num || null, license_expires: exp || null, updated_at: new Date().toISOString() }))}
                    onRemove={() => Alert.alert('Remove from this location?', m.name, [
                      { text: 'Cancel', style: 'cancel' },
                      { text: 'Remove', style: 'destructive', onPress: () => { setEditing(null); run(sb.from('memberships').update({ status: 'inactive' }).eq('id', m.membership_id)); } },
                    ])}
                  />
                ) : null}
              </Item>
            );
          })}
        </List>
      </View>

      {manage ? (
        <View style={{ gap: 8 }}>
          {invites.length > 0 ? <H2>Invites waiting</H2> : null}
          {invites.length > 0 ? (
            <List>
              {invites.map((iv, i) => (
                <Item key={iv.id} last={i === invites.length - 1}>
                  <View style={{ flex: 1 }}>
                    <T strong>{iv.email}</T>
                    <T tiny muted>{ROLE_LABEL[iv.role]} · waiting for them to sign in</T>
                  </View>
                  <Button small title="Cancel" onPress={() => run(sb.from('invites').delete().eq('id', iv.id))} />
                </Item>
              ))}
            </List>
          ) : null}
        </View>
      ) : null}

      {manage ? (
        <View style={{ gap: 8 }}>
          <H2>Chairs</H2>
          <ChairsManager
            chairs={chairs}
            staff={staff.filter((m) => m.status === 'active' && m.role !== 'owner')}
            onRename={(id, label) => run(sb.from('chairs').update({ label }).eq('id', id))}
            onAssign={(chairId, mid) => run((async () => {
              // one person per chair: free the chair, then seat the new person
              const free = await sb.from('memberships').update({ chair_id: null }).eq('location_id', loc).eq('chair_id', chairId);
              if (free.error || !mid) return free;
              return sb.from('memberships').update({ chair_id: chairId }).eq('id', mid);
            })())}
            onRemove={(id) => run(sb.from('chairs').delete().eq('id', id))}
            onAddNumbered={(count) => {
              const used = chairs.map((c) => parseInt(String(c.label).replace(/\D+/g, ''), 10)).filter((n) => !Number.isNaN(n));
              let n = used.length ? Math.max(...used) : 0;
              const rows = Array.from({ length: count }, () => ({ location_id: loc, label: `Chair ${(n += 1)}` }));
              return run(sb.from('chairs').insert(rows));
            }}
          />
        </View>
      ) : null}

      <View style={{ gap: 8 }}>
        <H2>Services</H2>
        <List>
          {services.map((sv, i) => (
            <Item key={sv.id} last={i === services.length - 1}>
              <View style={{ flex: 1 }}>
                <T strong>{sv.name}{!sv.active ? ' (hidden)' : ''}</T>
                <T tiny muted>{sv.duration_min} min{sv.renter_id ? ' · renter service' : ''}</T>
              </View>
              <T strong>{money(sv.price_cents)}</T>
              {(sv.renter_id ? sv.renter_id === current.id : can('services.manage')) ? (
                <Button small title={sv.active ? 'Hide' : 'Show'} onPress={() => run(sb.from('services').update({ active: !sv.active }).eq('id', sv.id))} />
              ) : null}
            </Item>
          ))}
          {services.length === 0 ? <Item last><T small muted>No services yet.</T></Item> : null}
        </List>
        {can('services.manage') ? (
          <ServiceForm
            renter={false}
            onAdd={(name, price, minutes) => run(sb.from('services').insert({
              location_id: loc, name, price_cents: toCents(price), duration_min: parseInt(minutes, 10) || 30,
              renter_id: null,
            }))}
          />
        ) : null}
      </View>

      <View style={{ gap: 8 }}>
        {current.role === 'owner' ? <ShopSettings /> : null}
        <H2>Account</H2>
        {shop.isExecutive && !shop.viewAs ? (
          <T tiny muted>Testing: tap View as next to anyone on the team to use the app exactly as they see it. A red bar lets you exit.</T>
        ) : null}
        <Card>
          <Row style={{ justifyContent: 'space-between' }}>
            <T strong>{shop.profile && shop.profile.full_name ? shop.profile.full_name : shop.user ? shop.user.email : ''}</T>
            {shop.superAdmin ? <Badge kind="good">{EXECUTIVE_LABEL}</Badge> : null}
          </Row>
          <T tiny muted>{shop.user ? shop.user.email : ''}</T>
          {shop.memberships.length > 1 ? (
            <Picker
              label="Location"
              value={current.location_id}
              onChange={(id) => shop.pickLocation(id)}
              options={shop.memberships.map((m) => ({ value: m.location_id, label: `${m.locations ? m.locations.name : 'Location'} · ${ROLE_LABEL[m.role]}` }))}
            />
          ) : (
            <T small muted>{current.locations ? current.locations.name : ''} · {shop.superAdmin ? EXECUTIVE_LABEL : ROLE_LABEL[current.role]}</T>
          )}
          <ChangePassword sb={sb} />
          <Button title="Sign out" onPress={() => shop.signOut()} />
          <Button
            small
            title="Delete my account"
            onPress={() => Alert.alert('Delete your ShopBoss account?', 'Your name, email and sign-in are removed for good. Shop records like past appointments stay, shown as "Deleted user".', [
              { text: 'Cancel', style: 'cancel' },
              { text: 'Delete', style: 'destructive', onPress: async () => {
                const { error: err } = await sb.rpc('delete_my_account');
                if (err) { Alert.alert('Could not delete account', err.message); return; }
                await shop.signOut();
              } },
            ])}
          />
        </Card>
      </View>
    </Screen>
  );
}

function MemberEditor({ member, record, chairs, onChair, onLicense, onRemove, canChangeLevel, onLevel, login, onEmail, onRename, moveTargets, onMove }) {
  const [name, setName] = useState(member.name || '');
  const [msg, setMsg] = useState(null);
  const [busy, setBusy] = useState(false);
  const save = async (fn) => { setBusy(true); setMsg(null); const r = await fn(); setBusy(false); if (r) setMsg(r); };
  const [moveTo, setMoveTo] = useState(moveTargets && moveTargets.length ? moveTargets[0].value : null);
  const [email, setEmail] = useState((login && login.invite_email) || '');
  const [num, setNum] = useState(record ? record.license_number || '' : '');
  const [exp, setExp] = useState(record ? record.license_expires || '' : '');
  const currentChair = (chairs.find((c) => c.label === member.chair) || {}).id || null;
  const expOk = !exp || /^\d{4}-\d{2}-\d{2}$/.test(exp);
  return (
    <View style={{ gap: 10, paddingTop: 10 }}>
      <Row style={{ alignItems: 'flex-end' }}>
        <Field label="Name" value={name} onChangeText={setName} autoCapitalize="words" style={{ flex: 1 }} />
        <Button small title="Save" disabled={busy || !name.trim() || name.trim() === member.name} onPress={() => save(() => onRename(name.trim()))} />
      </Row>
      {msg ? <T small style={{ color: msg.ok ? C.good : C.bad }}>{msg.msg}</T> : null}
      {login && !login.has_login ? (
        <View style={{ gap: 6 }}>
          <Row style={{ alignItems: 'flex-end' }}>
            <Field label="Login email (so they can use the app)" value={email} onChangeText={setEmail} autoCapitalize="none" autoCorrect={false} keyboardType="email-address" style={{ flex: 1 }} />
            <Button small title={login.invite_email && login.invite_email === email.trim().toLowerCase() ? 'Saved' : 'Save'}
              disabled={busy || !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email.trim()) || (login.invite_email && login.invite_email === email.trim().toLowerCase())}
              onPress={() => save(() => onEmail(email.trim()))} />
          </Row>
          <T tiny muted>They sign up in ShopBoss with this email and take over this spot, with their hours, rent and history.</T>
        </View>
      ) : null}
      {canChangeLevel ? (
        <Picker
          label="Level"
          value={member.role === 'partner' ? 'manager' : member.role === 'renter' ? 'barber' : member.role}
          onChange={onLevel}
          options={[{ value: 'manager', label: 'Manager' }, { value: 'barber', label: 'Barber' }]}
        />
      ) : null}
      {chairs.length > 0 ? (
        <Picker
          label="Chair"
          value={currentChair}
          onChange={onChair}
          options={[{ value: null, label: 'None' }, ...chairs.map((c) => ({ value: c.id, label: c.label }))]}
        />
      ) : null}
      <Row>
        <Field label="License #" value={num} onChangeText={setNum} style={{ flex: 1 }} />
        <Field label="Expires (YYYY-MM-DD)" value={exp} onChangeText={setExp} style={{ flex: 1 }} keyboardType="numbers-and-punctuation" />
      </Row>
      <Row>
        <Button small kind="dark" title="Save license" disabled={!expOk} onPress={() => onLicense(num, exp)} />
        <Button small title="Remove from location" onPress={onRemove} />
      </Row>
      {moveTargets && moveTargets.length ? (
        <View style={{ gap: 6 }}>
          <Picker label="Move to another location" value={moveTo} onChange={setMoveTo} options={moveTargets} />
          <Button small title="Move" disabled={!moveTo}
            onPress={() => onMove(moveTo, (moveTargets.find((t) => t.value === moveTo) || {}).label)} />
        </View>
      ) : null}
    </View>
  );
}

const ROLE_OPTIONS = [
  { value: 'barber', label: 'Barber' },
  { value: 'manager', label: 'Manager' },
];

function AddMember({ onSave, isOwner }) {
  const [v, setV] = useState({ name: '', role: 'barber', email: '', phone: '' });
  const [busy, setBusy] = useState(false);
  const set = (k) => (val) => setV({ ...v, [k]: val });
  const roles = isOwner ? ROLE_OPTIONS : ROLE_OPTIONS.filter((r) => r.value !== 'manager');
  const emailOk = !v.email.trim() || /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(v.email.trim());
  return (
    <Card>
      <T strong>New team member</T>
      <Field label="Name" value={v.name} onChangeText={set('name')} placeholder="First and last name" autoCapitalize="words" />
      <Picker label="Role" value={v.role} onChange={set('role')} options={roles} />
      <Field label="Email (optional, lets them sign in)" value={v.email} onChangeText={set('email')} autoCapitalize="none" keyboardType="email-address" />
      <Field label="Phone (optional)" value={v.phone} onChangeText={set('phone')} keyboardType="phone-pad" />
      <Button
        kind="dark"
        title="Save"
        loading={busy}
        disabled={!v.name.trim() || !emailOk}
        onPress={async () => {
          setBusy(true);
          const ok = await onSave({ name: v.name.trim(), role: v.role, email: v.email.trim(), phone: v.phone.trim() });
          setBusy(false);
          if (ok) setV({ name: '', role: 'barber', email: '', phone: '' });
        }}
      />
    </Card>
  );
}

const chairNum = (c) => { const n = parseInt(String(c.label).replace(/\D+/g, ''), 10); return Number.isNaN(n) ? 9999 : n; };

function ChairsManager({ chairs, staff, onRename, onAssign, onRemove, onAddNumbered }) {
  const [edit, setEdit] = useState(null);
  const [label, setLabel] = useState('');
  const [count, setCount] = useState('1');
  const sorted = [...chairs].sort((a, b) => chairNum(a) - chairNum(b) || String(a.label).localeCompare(String(b.label)));
  const who = (c) => staff.find((m) => m.chair === c.label);
  return (
    <View style={{ gap: 8 }}>
      <List>
        {sorted.map((c, i) => {
          const sitting = who(c);
          const isOpen = edit === c.id;
          return (
            <Item key={c.id} last={i === sorted.length - 1} style={{ flexDirection: 'column', alignItems: 'stretch' }}>
              <Row style={{ justifyContent: 'space-between' }}>
                <View style={{ flex: 1 }}>
                  <T strong>{c.label}</T>
                  <T tiny muted>{sitting ? sitting.name : 'Empty'}</T>
                </View>
                <Button small title={isOpen ? 'Done' : 'Edit'} onPress={() => { setEdit(isOpen ? null : c.id); setLabel(c.label); }} />
              </Row>
              {isOpen ? (
                <View style={{ gap: 8, paddingTop: 8 }}>
                  <Row style={{ alignItems: 'flex-end' }}>
                    <Field label="Chair name" value={label} onChangeText={setLabel} style={{ flex: 1 }} />
                    <Button small title="Rename" disabled={!label.trim() || label.trim() === c.label} onPress={() => onRename(c.id, label.trim())} />
                  </Row>
                  <Picker
                    label="Who sits here"
                    value={sitting ? sitting.membership_id : null}
                    onChange={(mid) => onAssign(c.id, mid)}
                    options={[{ value: null, label: 'Nobody' }, ...staff.map((m) => ({ value: m.membership_id, label: m.chair && m.chair !== c.label ? `${m.name} (now ${m.chair})` : m.name }))]}
                  />
                  {sitting ? (
                    <T tiny muted>To remove this chair, set Who sits here to Nobody first.</T>
                  ) : (
                    <Button small title="Remove chair" onPress={() => { setEdit(null); onRemove(c.id); }} />
                  )}
                </View>
              ) : null}
            </Item>
          );
        })}
        {sorted.length === 0 ? <Item last><T small muted>No chairs yet.</T></Item> : null}
      </List>
      <Row style={{ alignItems: 'flex-end' }}>
        <Field label="Add numbered chairs" value={count} onChangeText={setCount} keyboardType="number-pad" style={{ flex: 1 }} />
        <Button title="Add" disabled={!(parseInt(count, 10) > 0 && parseInt(count, 10) <= 30)} onPress={() => { onAddNumbered(parseInt(count, 10)); setCount('1'); }} />
      </Row>
      <T tiny muted>Chairs are numbered (Chair 1, Chair 2, …). Tap Edit on a chair to rename it, seat a barber in it, or remove it. You can also pick a barber&apos;s chair from their Edit.</T>
    </View>
  );
}

function OneField({ label, placeholder, button, onSubmit }) {
  const [v, setV] = useState('');
  return (
    <Row style={{ alignItems: 'flex-end' }}>
      <Field label={label} placeholder={placeholder} value={v} onChangeText={setV} style={{ flex: 1 }} />
      <Button title={button} disabled={!v.trim()} onPress={() => { onSubmit(v.trim()); setV(''); }} />
    </Row>
  );
}

function ServiceForm({ onAdd, renter }) {
  const [name, setName] = useState('');
  const [price, setPrice] = useState('');
  const [minutes, setMinutes] = useState('30');
  return (
    <Card>
      <Field label={renter ? 'Your service' : 'Service'} value={name} onChangeText={setName} placeholder="Haircut" />
      <Row>
        <Field label="Price ($)" value={price} onChangeText={setPrice} keyboardType="decimal-pad" style={{ flex: 1 }} />
        <Field label="Minutes" value={minutes} onChangeText={setMinutes} keyboardType="number-pad" style={{ flex: 1 }} />
      </Row>
      <Button kind="dark" title="Add service" disabled={!name.trim() || !price} onPress={() => { onAdd(name.trim(), price, minutes); setName(''); setPrice(''); }} />
    </Card>
  );
}

function ChangePassword({ sb }) {
  const [open, setOpen] = useState(false);
  const [pw, setPw] = useState('');
  const [msg, setMsg] = useState('');
  if (!open) return <Button title="Change password" onPress={() => { setOpen(true); setMsg(''); }} />;
  return (
    <View style={{ gap: 8 }}>
      <Field label="New password (8+ characters)" value={pw} onChangeText={setPw} secureTextEntry autoCapitalize="none" autoComplete="new-password" textContentType="newPassword" />
      <Row>
        <Button small kind="dark" title="Save password" disabled={pw.length < 8} onPress={async () => {
          const { error: err } = await sb.auth.updateUser({ password: pw });
          if (err) setMsg(err.message); else { setMsg('Password changed.'); setPw(''); setOpen(false); }
        }} />
        <Button small title="Cancel" onPress={() => { setOpen(false); setPw(''); }} />
      </Row>
      {msg ? <T small muted>{msg}</T> : null}
    </View>
  );
}

function ShopSettings() {
  const { sb, current } = useShop();
  const [v, setV] = useState(null);
  const [msg, setMsg] = useState('');
  const loc = current.location_id;
  useEffect(() => {
    sb.from('locations').select('name, address, review_url, policies_text, barber_reminder_minutes').eq('id', loc).maybeSingle()
      .then(({ data }) => setV(data || { name: '', address: '', review_url: '', policies_text: '' }));
  }, [sb, loc]);
  if (!v) return null;
  const set = (k) => (x) => setV({ ...v, [k]: x });
  const urlOk = !v.review_url || /^https?:\/\//i.test(v.review_url.trim());
  return (
    <View style={{ gap: 8, marginBottom: 18 }}>
      <H2>Shop settings</H2>
      <Card>
        <Field label="Location name" value={v.name || ''} onChangeText={set('name')} />
        <Field label="Address" value={v.address || ''} onChangeText={set('address')} />
        <Field label="Review link (Google, Yelp, Booksy, Instagram…)" value={v.review_url || ''} onChangeText={set('review_url')}
          autoCapitalize="none" autoCorrect={false} keyboardType="url" placeholder="https://" />
        <Field label="Booking policy shown to clients" value={v.policies_text || ''} onChangeText={set('policies_text')} multiline
          inputStyle={{ minHeight: 70 }} placeholder="e.g. Free cancellation up to 24 hours before." />
        <Picker label="Barbers get a heads-up before each appointment" value={v.barber_reminder_minutes == null ? 60 : v.barber_reminder_minutes}
          onChange={set('barber_reminder_minutes')}
          options={[{ value: 15, label: '15 min' }, { value: 30, label: '30 min' }, { value: 60, label: '1 hour' }, { value: 120, label: '2 hours' }, { value: 0, label: 'Off' }]} />
        <Button kind="dark" title="Save settings" disabled={!urlOk || !String(v.name || '').trim()} onPress={async () => {
          const r = await sb.from('locations').update({
            name: v.name.trim(), address: (v.address || '').trim() || null,
            review_url: (v.review_url || '').trim() || null, policies_text: (v.policies_text || '').trim() || null,
            barber_reminder_minutes: v.barber_reminder_minutes == null ? 60 : v.barber_reminder_minutes,
          }).eq('id', loc);
          setMsg(r.error ? r.error.message : 'Saved.');
        }} />
        {!urlOk ? <T small muted>The review link should start with https://</T> : null}
        {msg ? <T small muted>{msg}</T> : null}
      </Card>
    </View>
  );
}
