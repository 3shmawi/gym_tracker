import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import { useAutoRefresh } from '../desk-owner/useAutoRefresh';
import { useOnline } from '../core/online';
import type { ManagedGym } from '../gyms/gyms';
import { useI18n } from '../i18n';
import type { Load } from './ClientsView';
import { coachingFailureText } from './coachingText';
import { PaymentsView, type PaymentsData } from './PaymentsView';
import type { FeesRepository, Payment, PaymentsPage } from './fees';
import { feeErrorText } from './feesText';

/** Newest first: the day paid, then when it was recorded, then the id. */
const newest = (a: Payment, b: Payment): number => (a.paidOn === b.paidOn ? b.createdAt.getTime() - a.createdAt.getTime() || (a.id < b.id ? 1 : -1) : a.paidOn < b.paidOn ? 1 : -1);
const localDay = (): string => {
  const d = new Date();
  return `${String(d.getFullYear())}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
};

/**
 * The client's Payments tab: loads the newest page and the coach's "today" (from the fees summary; this browser's date
 * when that fails), reloads quietly every 30 s (the server signals the client, not the coach's web, so there is no
 * signal to wait for) and after each own write, and loads older pages with the keyset. A page already loaded stays.
 * Amounts and notes are never logged or put in an error.
 */
export function PaymentsTab({ gym, membershipId, clientName, fees }: { readonly gym: ManagedGym; readonly membershipId: string; readonly clientName: string; readonly fees: FeesRepository }) {
  const { t } = useI18n();
  const online = useOnline();
  const [data, setData] = useState<Load<PaymentsData>>({ state: 'loading' });
  const [earlier, setEarlier] = useState<'idle' | 'loading' | 'failed'>('idle');
  const token = useRef(0);
  const alive = useRef(true);
  const held = useRef<readonly Payment[]>([]);
  const olderLoaded = useRef(false);
  const moreRef = useRef(false);
  const today = useRef(localDay());
  const say = useRef({ t });
  say.current = { t };

  const show = (page: PaymentsPage, more: boolean) => {
    const byId = new Map(held.current.map((p) => [p.id, p]));
    for (const p of page.payments) byId.set(p.id, p);
    const merged = [...byId.values()].sort(newest);
    held.current = merged;
    setData({ state: 'ready', value: { fee: page.fee, today: today.current, more, payments: merged } });
  };

  const load = useCallback(
    async (quiet: boolean) => {
      const mine = ++token.current;
      if (!quiet) setData({ state: 'loading' });
      const [result, summary] = await Promise.all([fees.page(membershipId), fees.summary(gym.id)]);
      if (!alive.current || mine !== token.current) return;
      if (!result.ok) {
        if (!quiet) setData({ state: 'failed', failure: result.failure });
        return;
      }
      if (summary.ok) today.current = summary.value.today;
      if (!quiet) {
        held.current = [];
        olderLoaded.current = false;
      }
      // Pages loaded earlier stay: their "more" is not the newest page's.
      if (!(olderLoaded.current && quiet)) moreRef.current = result.value.more;
      show(result.value, moreRef.current);
    },
    [fees, membershipId, gym.id],
  );

  useEffect(() => {
    alive.current = true;
    void load(false);
    return () => {
      alive.current = false;
      token.current++;
    };
  }, [load]);

  useAutoRefresh(() => load(true), { gymId: gym.id, kinds: ['fees'] });

  const loadEarlier = async () => {
    const oldest = held.current[held.current.length - 1];
    if (!oldest || earlier === 'loading') return;
    setEarlier('loading');
    const result = await fees.page(membershipId, { paidOn: oldest.paidOn, at: oldest.cursorAt });
    if (!alive.current) return;
    if (!result.ok) {
      setEarlier('failed');
      return;
    }
    setEarlier('idle');
    olderLoaded.current = true;
    moreRef.current = result.value.more;
    show(result.value, result.value.more);
  };

  const answered = async (run: () => ReturnType<FeesRepository['setFee']>): Promise<string | null> => {
    const result = await run();
    if (!result.ok) return coachingFailureText(say.current.t, result.failure);
    if (!result.value.ok) return feeErrorText(say.current.t, result.value.error);
    // Show what is true now: "paid until" is worked out by the server.
    await load(true);
    return null;
  };

  return (
    <PaymentsView
      online={online}
      clientName={clientName}
      data={data}
      earlier={earlier}
      onRetry={() => void load(false)}
      onEarlier={() => void loadEarlier()}
      onSetFee={(piastres) => answered(() => fees.setFee(membershipId, piastres))}
      onRecord={async (form) => {
        const result = await fees.record({ ...form, membershipId }, today.current);
        if (!result.ok) return coachingFailureText(say.current.t, result.failure);
        if (!result.value.ok) return feeErrorText(say.current.t, result.value.error);
        await load(true);
        return null;
      }}
      onVoid={async (payment) => {
        // The row may sit in an older page the quiet reload doesn't fetch: mark it here too.
        const message = await answered(() => fees.void(payment.id));
        if (message === null && alive.current) {
          held.current = held.current.map((p) => (p.id === payment.id ? { ...p, voided: true } : p));
          setData((cur) => (cur.state === 'ready' ? { state: 'ready', value: { ...cur.value, payments: held.current } } : cur));
        }
        return message;
      }}
    />
  );
}
