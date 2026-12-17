import { useEffect, useLayoutEffect, useRef, useState } from 'preact/hooks';
import { useI18n } from '../i18n';
import { checkInByBarcode, checkInCustomer, overrideCheckIn, todayCheckIns, voidCheckIn, type CheckInOutcome, type OverrideOutcome, type TodayCheckIn } from '../desksync/checkin';
import type { Actor } from '../desksync/ctx';
import { customerOverview, listCustomers, type CustomerRow } from '../desksync/customers';
import { businessDate } from '../desksync/days';
import { latest, pickForCheckIn } from '../desksync/derive';
import { loadDoorCode, loadDoorPanelOpen, recheckDoorCode, setDoorPanelOpen } from '../desksync/doorCode';
import { loadSettings } from '../desksync/settings';
import { can } from '../desksync/staff';
import { normalizeBarcode } from '../desksync/text';
import { useActionDialog } from './ActionDialog';
import { type DoorState } from './DoorQrView';
import { CheckInView, offersRenewal, type CardCustomer, type CheckInTab, type ResultCard } from './CheckInView';
import { errorKey } from './errorText';
import { useLoad } from './hooks';
import type { PageEnv } from './pageEnv';

/** A scanner types a card number and ends with Enter: letters and digits, with at least one digit. */
export const looksLikeBarcode = (code: string): boolean => /^[A-Z0-9-]{3,64}$/.test(code) && /\d/.test(code);

const PICKS = 8;

/** The customer block of a card: package, end date, debt, read after the check-in was written. */
async function describe(env: PageEnv, customer: CustomerRow, viewId: string | null): Promise<CardCustomer> {
  const { ctx } = env;
  const today = businessDate(ctx, await loadSettings(ctx.store));
  const overview = await customerOverview(ctx, customer.id);
  const live = (overview?.subscriptions ?? []).filter((s) => s.view.status !== 'voided');
  const wanted = viewId === null ? (pickForCheckIn(live.map((s) => s.view)) ?? latest(live.map((s) => s.view))) : (live.find((s) => s.id === viewId)?.view ?? null);
  const found = wanted === null ? undefined : live.find((s) => s.id === wanted.id);
  return {
    customer,
    sub: found === undefined || wanted === null ? null : { name: found.name, view: wanted, pkgSessions: found.pkgSessions },
    debt: overview?.debt ?? 0,
    today,
  };
}

/** Wires board 3: scan or search, show the result, override and void with their permissions. */
export function CheckInPage({ env, focusTick }: { readonly env: PageEnv; readonly focusTick: number }) {
  const { t } = useI18n();
  const { ctx, staff, readOnly } = env;
  const [text, setText] = useState('');
  const [busy, setBusy] = useState(false);
  const running = useRef(false);
  const [card, setCard] = useState<ResultCard | null>(null);
  const [matches, setMatches] = useState<{ query: string; rows: Awaited<ReturnType<typeof listCustomers>>['rows'] } | null>(null);
  const [tab, setTab] = useState<CheckInTab>('all');
  const scan = useRef<HTMLInputElement>(null);
  const { state: list, retry } = useLoad(() => todayCheckIns(ctx), [ctx.store, env.refresh]);
  const { ask, dialog } = useActionDialog();

  // The door check-in QR panel: open or closed is remembered on this PC (a reception screen can leave it open).
  const { deps } = env;
  const [doorOpen, setDoorOpen] = useState(false);
  const [door, setDoor] = useState<DoorState>({ kind: 'loading' });
  useEffect(() => {
    const live = { current: true };
    void loadDoorPanelOpen(deps.store).then((open) => {
      if (live.current) setDoorOpen(open);
    }, () => undefined);
    return () => {
      live.current = false;
    };
  }, [deps.store]);
  useEffect(() => {
    if (!doorOpen) return;
    const live = { current: true };
    const gone = (): boolean => !live.current;
    setDoor({ kind: 'loading' });
    void (async () => {
      const code = await loadDoorCode(deps.store);
      if (gone()) return;
      if (code === null) {
        setDoor({ kind: 'none' });
        return;
      }
      setDoor({ kind: 'qr', code });
      // At most once in 10 minutes, and only if the desk is online: the owner may have made a new code on the website.
      const checked = await recheckDoorCode({ store: deps.store, api: { doorCodeCheck: deps.doorCodeCheck } }, code);
      if (!gone() && checked === 'changed') setDoor({ kind: 'changed' });
    })().catch(() => {
      if (live.current) setDoor({ kind: 'none' });
    });
    return () => {
      live.current = false;
    };
  }, [doorOpen, deps.store, deps.doorCodeCheck]);
  const toggleDoor = (open: boolean): void => {
    setDoorOpen(open);
    void setDoorPanelOpen(deps.store, open).catch(() => undefined);
  };
  const onToggleDoor = (): void => {
    toggleDoor(!doorOpen);
  };
  const onCloseDoor = (): void => {
    toggleDoor(false);
  };

  // F2 (also while already here) and opening the page put the cursor in the scan field.
  useLayoutEffect(() => {
    scan.current?.focus();
  }, [focusTick]);

  const refocus = (): void => {
    setTimeout(() => scan.current?.focus(), 0);
  };

  const show = async (outcome: CheckInOutcome | OverrideOutcome): Promise<void> => {
    if (outcome.kind === 'unknown') {
      setCard({ kind: 'unknown', barcode: outcome.barcode, at: Date.now() });
      return;
    }
    if (outcome.kind === 'already') {
      setCard({ kind: 'already', at: outcome.at, ...(await describe(env, outcome.customer, null)) });
      return;
    }
    const at = Date.now();
    if (outcome.kind === 'refused') {
      setCard({ kind: 'refused', at, result: outcome.result, subscriptionId: outcome.subscriptionId, ...(await describe(env, outcome.customer, outcome.view?.id ?? null)) });
    } else {
      setCard({ kind: outcome.kind, at, ...(await describe(env, outcome.customer, outcome.view?.id ?? null)) });
    }
    env.changed();
  };

  /** One check-in at a time: a double Enter from a scanner writes once. */
  const guarded = async (job: () => Promise<void>): Promise<void> => {
    if (running.current || readOnly) return;
    running.current = true;
    setBusy(true);
    setMatches(null);
    try {
      await job();
    } catch (error: unknown) {
      setCard({ kind: 'failed', message: t(errorKey(error)) });
    } finally {
      running.current = false;
      setBusy(false);
      setText('');
      refocus();
    }
  };

  const submit = (): void => {
    const typed = text.trim();
    if (typed === '') return;
    void guarded(async () => {
      const code = normalizeBarcode(typed);
      if (looksLikeBarcode(code)) {
        const outcome = await checkInByBarcode(ctx, { staff }, code);
        if (outcome.kind === 'unknown' && /^\d{6,}$/.test(code)) {
          // A phone number is digits too: show its owners when the card number is unknown.
          const found = await listCustomers(ctx, { query: typed, limit: PICKS });
          if (found.rows.length > 0) {
            setCard(null);
            setMatches({ query: typed, rows: found.rows });
            return;
          }
        }
        await show(outcome);
        return;
      }
      const found = await listCustomers(ctx, { query: typed, limit: PICKS });
      setCard(null);
      setMatches({ query: typed, rows: found.rows });
    });
  };

  const pick = (customerId: string): void => {
    void guarded(async () => {
      await show(await checkInCustomer(ctx, { staff }, customerId));
    });
  };

  /** The permission itself, or the owner's PIN once for this action. */
  const actorFor = async (permission: 'check_in_override' | 'void', label: string): Promise<Actor | null> => {
    if (can(staff, permission)) return { staff };
    return (await env.requestOwner({ code: permission, label })) ? { staff, ownerApproved: true } : null;
  };

  const override = (): void => {
    if (card?.kind !== 'refused' || readOnly) return;
    const target = card;
    void (async () => {
      const actor = await actorFor('check_in_override', t('dk.owner.action.override'));
      if (actor === null) return;
      await ask({
        title: t('dk.ci.override.title', { name: target.customer.name }),
        body: t('dk.ci.override.body'),
        reasonLabel: t('dk.ci.reason'),
        confirm: t('dk.ci.override.confirm'),
        run: async (reason) => {
          await show(await overrideCheckIn(ctx, actor, target.customer.id, target.subscriptionId, reason));
        },
      });
      refocus();
    })();
  };

  const voidRow = (row: TodayCheckIn): void => {
    if (readOnly) return;
    void (async () => {
      const actor = await actorFor('void', t('dk.owner.action.void'));
      if (actor === null) return;
      await ask({
        title: t('dk.ci.void.title', { name: row.name }),
        body: t('dk.ci.void.body'),
        reasonLabel: t('dk.ci.reason'),
        confirm: t('dk.ci.void.confirm'),
        danger: true,
        run: async (reason) => {
          await voidCheckIn(ctx, actor, row.id, reason);
          env.changed();
        },
      });
      refocus();
    })();
  };

  // F4 opens the member of the card, F5 renews a refused one, F8 lets it in. Not while a dialog is open, nor while typing in another field.
  const keys = useRef({ card, override, readOnly });
  keys.current = { card, override, readOnly };
  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (event.key !== 'F4' && event.key !== 'F5' && event.key !== 'F8') return;
      if (document.querySelector('[role="dialog"]') !== null) return;
      const target = event.target instanceof HTMLElement ? event.target : null;
      if (target !== null && /^(INPUT|TEXTAREA|SELECT)$/.test(target.tagName) && !target.hasAttribute('data-scan')) return;
      const current = keys.current.card;
      if (current === null || current.kind === 'unknown' || current.kind === 'failed') return;
      event.preventDefault();
      if (event.key === 'F4') env.openMember(current.customer.id);
      else if (event.key === 'F5') {
        if (offersRenewal(current) && !keys.current.readOnly) env.sell(current.customer.id);
      } else if (current.kind === 'refused') keys.current.override();
    };
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('keydown', onKey);
    };
  }, []);

  return (
    <>
      <CheckInView
        scanRef={scan}
        text={text}
        busy={busy}
        readOnly={readOnly}
        card={card}
        matches={matches}
        list={list}
        tab={tab}
        onText={setText}
        onSubmit={submit}
        onEscape={() => {
          setText('');
          setMatches(null);
        }}
        onPick={pick}
        onTab={setTab}
        onOpenMember={env.openMember}
        onSell={env.sell}
        onOverride={override}
        onNewMember={env.newMember}
        onVoid={voidRow}
        onRetryList={retry}
        door={{ open: doorOpen, state: door, canOpenSettings: staff.role === 'owner', onToggle: onToggleDoor, onClose: onCloseDoor, onSettings: env.openSettings }}
      />
      {dialog}
    </>
  );
}
