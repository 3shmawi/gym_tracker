// What the owner can change on the Review step: which table and which column
// of the old file means what. `null` = unmapped. Column refs are column names
// of the chosen table. docs/designs/gym_desk.md §6.9.
import type { SourceDb } from './source';

export interface MembersMap {
  table: string;
  key: string | null;
  name: string | null;
  phone: string | null;
  barcode: string | null;
  gender: string | null;
  notes: string | null;
}

export interface SubscriptionsMap {
  table: string;
  /** The subscription's own id, when the old program has one (payments may point at it). */
  key: string | null;
  member: string | null;
  package: string | null;
  start: string | null;
  end: string | null;
  days: string | null;
  price: string | null;
  paid: string | null;
  remaining: string | null;
  sessionsLeft: string | null;
}

export interface PaymentsMap {
  table: string;
  member: string | null;
  amount: string | null;
  date: string | null;
  /** Points at the subscription's key column, when the old program links them. */
  subscription: string | null;
}

export interface Mapping {
  members: MembersMap;
  subscriptions?: SubscriptionsMap | undefined;
  payments?: PaymentsMap | undefined;
}

/** One entry per known old program. The pilot's own mapper is added later as a second entry. */
export interface Mapper {
  id: string;
  detect: (tables: { name: string; rows: number }[]) => boolean;
  guess: (db: SourceDb) => Mapping;
}

export type MemberField = Exclude<keyof MembersMap, 'table'>;
export type SubscriptionField = Exclude<keyof SubscriptionsMap, 'table'>;
export type PaymentField = Exclude<keyof PaymentsMap, 'table'>;

export const MEMBER_FIELDS: readonly MemberField[] = ['key', 'name', 'phone', 'barcode', 'gender', 'notes'];
export const SUBSCRIPTION_FIELDS: readonly SubscriptionField[] = ['key', 'member', 'package', 'start', 'end', 'days', 'price', 'paid', 'remaining', 'sessionsLeft'];
export const PAYMENT_FIELDS: readonly PaymentField[] = ['member', 'amount', 'date', 'subscription'];

/** A change the owner made in the Columns section: a new table for a group, or a new column for one field. */
export type MappingChange =
  | { group: 'members' | 'subscriptions' | 'payments'; table: string | null }
  | { group: 'members' | 'subscriptions' | 'payments'; field: string; column: string | null };
