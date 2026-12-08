import { money } from './format';

// Badge for a renter's rent, from a rent_board row: [kind, label]
export function rentBadge(r) {
  if (!r) return null;
  const st = r.status;
  if (st === 'late' || r.weeks_late > 0) return ['bad', `Overdue · ${money(r.late_cents)}`];
  if (st === 'grace') return ['warn', 'Grace period'];
  if (st === 'paid' || st === 'waived') return ['good', 'Rent current'];
  if (st === 'due') return ['plain', 'Rent due Sat'];
  return ['plain', 'No rent set'];
}
