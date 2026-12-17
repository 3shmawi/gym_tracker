// The words of the desk permissions (docs/designs/gym_desk.md §6.3).
import type { Permission } from '../desksync/staff';
import type { MessageKey } from '../i18n';

export const PERM_TEXT: Record<Permission, { label: MessageKey; hint: MessageKey }> = {
  sell: { label: 'dk.perm.sell', hint: 'dk.perm.sell.hint' },
  subscribe: { label: 'dk.perm.subscribe', hint: 'dk.perm.subscribe.hint' },
  check_in_override: { label: 'dk.perm.check_in_override', hint: 'dk.perm.check_in_override.hint' },
  void: { label: 'dk.perm.void', hint: 'dk.perm.void.hint' },
  discount_over_limit: { label: 'dk.perm.discount_over_limit', hint: 'dk.perm.discount_over_limit.hint' },
  expenses: { label: 'dk.perm.expenses', hint: 'dk.perm.expenses.hint' },
  cash: { label: 'dk.perm.cash', hint: 'dk.perm.cash.hint' },
  stock: { label: 'dk.perm.stock', hint: 'dk.perm.stock.hint' },
  reports: { label: 'dk.perm.reports', hint: 'dk.perm.reports.hint' },
  remind: { label: 'dk.perm.remind', hint: 'dk.perm.remind.hint' },
  requests: { label: 'dk.perm.requests', hint: 'dk.perm.requests.hint' },
};
