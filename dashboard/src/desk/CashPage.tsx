import { useRef, useState } from 'preact/hooks';
import { useI18n, type MessageKey } from '../i18n';
import type { Actor } from '../desksync/ctx';
import { closeShift, lastCounted, openSession, openShift, pastShifts, shiftReport } from '../desksync/cash';
import { loadSettings } from '../desksync/settings';
import { can } from '../desksync/staff';
import { useAmountDialog } from './AmountDialog';
import { CashView, ShiftSheet, type CashData } from './CashView';
import { errorKey } from './errorText';
import { useLoad } from './hooks';
import { parseMoney } from './format';
import type { PageEnv } from './pageEnv';
import { usePrintHost } from './printHost';
import { LoadingBlock, PageError } from './StateViews';

/** Wires board Cash: reads the open shift and the past ones; opens and closes the shift, prints the report. */
export function CashPage({ env }: { readonly env: PageEnv }) {
  const { t } = useI18n();
  const { ctx, staff, readOnly } = env;
  const [counted, setCounted] = useState('');
  const [note, setNote] = useState('');
  const [error, setError] = useState<MessageKey | null>(null);
  const [busy, setBusy] = useState(false);
  const running = useRef(false);
  const { ask, dialog } = useAmountDialog();
  const printNode = usePrintHost(env.deps.print);

  const { state, retry } = useLoad(async () => {
    const settings = await loadSettings(ctx.store);
    const open = await openSession(ctx.store, settings);
    const data: CashData & { last: number | null } = {
      report: open === null ? null : await shiftReport(ctx.store, settings, open.id),
      past: await pastShifts(ctx.store, settings),
      alertLimit: settings.cash_diff_alert,
      last: await lastCounted(ctx.store),
    };
    return data;
  }, [ctx.store, env.refresh]);

  /** The `cash` permission itself, or the owner's PIN once for this action. */
  const actorFor = async (): Promise<Actor | null> => {
    if (can(staff, 'cash')) return { staff };
    return (await env.requestOwner({ code: 'cash', label: t('dk.owner.action.cash') })) ? { staff, ownerApproved: true } : null;
  };

  const open = async (): Promise<void> => {
    if (readOnly || state.kind !== 'ready') return;
    const actor = await actorFor();
    if (actor === null) return;
    const done = await ask({
      title: t('dk.cash.open.title'),
      amountLabel: t('dk.cash.open.float'),
      amount: state.data.last ?? 0,
      confirm: t('dk.cash.open.confirm'),
      run: async ({ amount }) => {
        await openShift(ctx, actor, amount);
      },
    });
    if (done) {
      env.changed();
      env.notify(t('dk.cash.opened'));
    }
  };

  const close = async (): Promise<void> => {
    if (readOnly || state.kind !== 'ready' || state.data.report === null || running.current) return;
    const { report } = state.data;
    const amount = parseMoney(counted);
    if (amount === null) {
      setError('dk.err.invalid');
      return;
    }
    running.current = true;
    setBusy(true);
    setError(null);
    try {
      const actor = await actorFor();
      if (actor === null) return;
      const result = await closeShift(ctx, actor, report.sessionId, amount, note, env.deps.backup);
      setCounted('');
      setNote('');
      env.changed();
      env.notify(t('dk.cash.closed'));
      void env.deps.syncer.refresh();
      await printNode(<ShiftSheet gymName={env.gymName} report={report} counted={result.counted} difference={result.difference} note={note.trim()} closedAt={ctx.clock()} />);
    } catch (failure: unknown) {
      setError(errorKey(failure));
    } finally {
      running.current = false;
      setBusy(false);
    }
  };

  if (state.kind === 'loading') return <LoadingBlock />;
  if (state.kind === 'error') return <PageError onRetry={retry} />;
  return (
    <>
      <CashView
        data={state.data}
        readOnly={readOnly}
        countedText={counted}
        note={note}
        error={error}
        busy={busy}
        onCounted={(value) => {
          setError(null);
          setCounted(value);
        }}
        onNote={(value) => {
          setError(null);
          setNote(value);
        }}
        onClose={() => {
          void close();
        }}
        onOpen={() => {
          void open();
        }}
        update={env.update}
      />
      {dialog}
    </>
  );
}
