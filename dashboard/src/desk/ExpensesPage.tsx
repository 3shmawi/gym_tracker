import { useRef, useState } from 'preact/hooks';
import { useI18n } from '../i18n';
import type { Actor } from '../desksync/ctx';
import { listExpenses, recordExpense, voidExpense, type ExpensePeriod } from '../desksync/expenses';
import { loadSettings } from '../desksync/settings';
import { can, type Permission } from '../desksync/staff';
import { useActionDialog } from './ActionDialog';
import { errorField, errorKey } from './errorText';
import { ExpensesView, type ExpenseForm } from './ExpensesView';
import { parseMoney } from './format';
import { useLoad } from './hooks';
import type { PageEnv } from './pageEnv';
import { LoadingBlock, PageError } from './StateViews';

const EMPTY: ExpenseForm = { category: 'cleaning', amountText: '', fromDrawer: true, note: '', error: null, busy: false };

/** Wires board Expenses: the list of a period, the new-expense form, voiding. */
export function ExpensesPage({ env }: { readonly env: PageEnv }) {
  const { t } = useI18n();
  const { ctx, staff, readOnly } = env;
  const [period, setPeriod] = useState<ExpensePeriod>('today');
  const [form, setForm] = useState<ExpenseForm>(EMPTY);
  const running = useRef(false);
  const { ask, dialog } = useActionDialog();

  const { state, retry } = useLoad(async () => listExpenses(ctx.store, await loadSettings(ctx.store), period, ctx.clock()), [ctx.store, env.refresh, period]);

  /** The permission itself, or the owner's PIN once for this action. */
  const actorFor = async (permission: Permission, code: string, label: string): Promise<Actor | null> => {
    if (can(staff, permission)) return { staff };
    return (await env.requestOwner({ code, label })) ? { staff, ownerApproved: true } : null;
  };

  const edit = (patch: Partial<ExpenseForm>): void => {
    setForm((now) => ({ ...now, error: null, ...patch }));
  };

  const submit = async (): Promise<void> => {
    if (readOnly || running.current) return;
    const amount = parseMoney(form.amountText);
    if (amount === null) {
      setForm((now) => ({ ...now, error: { key: 'dk.err.invalid', field: 'amount' } }));
      return;
    }
    running.current = true;
    setForm((now) => ({ ...now, busy: true, error: null }));
    try {
      const actor = await actorFor('expenses', 'expenses', t('dk.owner.action.expense'));
      if (actor === null) {
        setForm((now) => ({ ...now, busy: false }));
        return;
      }
      await recordExpense(ctx, actor, { category: form.category, amount, fromDrawer: form.fromDrawer, note: form.note });
      setForm((now) => ({ ...EMPTY, category: now.category, fromDrawer: now.fromDrawer }));
      env.changed();
      env.notify(t('dk.exp.recorded'));
    } catch (failure: unknown) {
      const field = errorField(failure);
      setForm((now) => ({ ...now, busy: false, error: { key: errorKey(failure), field: field === 'amount' ? 'amount' : field === 'note' ? 'note' : null } }));
    } finally {
      running.current = false;
    }
  };

  const voidIt = async (id: string): Promise<void> => {
    if (readOnly) return;
    const actor = await actorFor('void', 'void_expense', t('dk.owner.action.voidExpense'));
    if (actor === null) return;
    const done = await ask({
      title: t('dk.exp.void.title'),
      body: t('dk.exp.void.body'),
      reasonLabel: t('dk.exp.void.reason'),
      confirm: t('dk.exp.void.confirm'),
      danger: true,
      run: async (reason) => {
        await voidExpense(ctx, actor, id, reason);
      },
    });
    if (done) {
      env.changed();
      env.notify(t('dk.exp.voidedNote'));
    }
  };

  if (state.kind === 'loading') return <LoadingBlock />;
  if (state.kind === 'error') return <PageError onRetry={retry} />;
  return (
    <>
      <ExpensesView
        period={period}
        list={state.data}
        now={ctx.clock()}
        form={form}
        readOnly={readOnly}
        onPeriod={setPeriod}
        onCategory={(category) => { edit({ category }); }}
        onAmount={(amountText) => { edit({ amountText }); }}
        onDrawer={(fromDrawer) => { edit({ fromDrawer }); }}
        onNote={(note) => { edit({ note }); }}
        onSubmit={() => { void submit(); }}
        onVoid={(id) => { void voidIt(id); }}
      />
      {dialog}
    </>
  );
}
