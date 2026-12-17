import { useRef, useState } from 'preact/hooks';
import { useI18n } from '../i18n';
import type { Actor } from '../desksync/ctx';
import { openSession, shiftReport } from '../desksync/cash';
import { listExpenses, recordExpense, voidExpense, type ExpensePeriod } from '../desksync/expenses';
import { DeskError } from '../desksync/errors';
import { listProducts } from '../desksync/products';
import { recordPurchase } from '../desksync/purchases';
import { loadSettings } from '../desksync/settings';
import { can, type Permission } from '../desksync/staff';
import { useActionDialog } from './ActionDialog';
import { errorField, errorKey } from './errorText';
import { ExpensesView, type ExpenseForm, type PurchaseForm } from './ExpensesView';
import { formatMoney, parseMoney } from './format';
import { toLatinDigits } from '../desksync/text';
import { useLoad } from './hooks';
import type { PageEnv } from './pageEnv';
import { LoadingBlock, PageError } from './StateViews';

const EMPTY: ExpenseForm = { category: 'cleaning', amountText: '', fromDrawer: true, note: '', error: null, busy: false };

interface PurchaseDraft {
  productId: string;
  qtyText: string;
  unitText: string;
  fromDrawer: boolean;
  error: PurchaseForm['error'];
  busy: boolean;
}

const EMPTY_PURCHASE: PurchaseDraft = { productId: '', qtyText: '', unitText: '', fromDrawer: true, error: null, busy: false };

/** A whole quantity typed in the card, or null. */
const wholeQty = (text: string): number | null => {
  const typed = toLatinDigits(text.trim());
  return /^\d{1,7}$/.test(typed) ? Number(typed) : null;
};

/** Wires board Expenses: the list of a period, the new-expense form, voiding. */
export function ExpensesPage({ env }: { readonly env: PageEnv }) {
  const { t, lang } = useI18n();
  const { ctx, staff, readOnly } = env;
  const [period, setPeriod] = useState<ExpensePeriod>('today');
  const [form, setForm] = useState<ExpenseForm>(EMPTY);
  const [purchase, setPurchase] = useState<PurchaseDraft>(EMPTY_PURCHASE);
  const running = useRef(false);
  const buying = useRef(false);
  const { ask, dialog } = useActionDialog();

  const { state, retry } = useLoad(
    async () => {
      const settings = await loadSettings(ctx.store);
      const open = await openSession(ctx.store, settings);
      return {
      list: await listExpenses(ctx.store, settings, period, ctx.clock()),
      /** What the open shift's drawer should hold now (the cash page's own number), or null with no shift. */
      drawer: open === null ? null : ((await shiftReport(ctx.store, settings, open.id))?.expected ?? null),
      products: await listProducts(ctx.store, { activeOnly: true }),
      };
    },
    [ctx.store, env.refresh, period],
  );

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
      // More than the drawer holds needs the owner (one PIN, which also covers the `expenses` permission).
      const have = state.kind === 'ready' && state.data.drawer !== null ? Math.max(0, state.data.drawer) : null;
      const over = form.fromDrawer && have !== null && amount > have;
      const actor =
        over && staff.role !== 'owner'
          ? (await env.requestOwner({ code: 'expense_over_drawer', label: t('dk.owner.action.expenseOverDrawer'), warning: t('dk.exp.drawerShort', { have: formatMoney(lang, have), short: formatMoney(lang, amount - have) }) }))
            ? ({ staff, ownerApproved: true } satisfies Actor)
            : null
          : await actorFor('expenses', 'expenses', t('dk.owner.action.expense'));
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

  const qty = wholeQty(purchase.qtyText);
  const unit = purchase.unitText.trim() === '' ? null : parseMoney(purchase.unitText);
  const purchaseTotal = qty === null || unit === null ? null : qty * unit;

  const buy = async (): Promise<void> => {
    if (readOnly || buying.current) return;
    const fail = (key: PurchaseForm['error'] & object): void => {
      setPurchase((now) => ({ ...now, busy: false, error: key }));
    };
    if (purchase.productId === '') {
      fail({ key: 'dk.err.required', field: 'product' });
      return;
    }
    if (qty === null) {
      fail({ key: purchase.qtyText.trim() === '' ? 'dk.err.required' : 'dk.err.invalid', field: 'qty' });
      return;
    }
    if (unit === null) {
      fail({ key: purchase.unitText.trim() === '' ? 'dk.err.required' : 'dk.err.invalid', field: 'unit' });
      return;
    }
    buying.current = true;
    setPurchase((now) => ({ ...now, busy: true, error: null }));
    try {
      const actor = await actorFor('stock', 'stock', t('dk.owner.action.stock'));
      if (actor === null) {
        setPurchase((now) => ({ ...now, busy: false }));
        return;
      }
      await recordPurchase(ctx, actor, { productId: purchase.productId, qty, unitCost: unit, fromDrawer: purchase.fromDrawer });
      setPurchase((now) => ({ ...EMPTY_PURCHASE, fromDrawer: now.fromDrawer }));
      env.changed();
      env.notify(t('dk.pur.recorded'));
    } catch (failure: unknown) {
      const field = errorField(failure);
      const free = failure instanceof DeskError && field === 'total' && purchaseTotal !== null && purchaseTotal < 1;
      fail({ key: free ? 'dk.pur.err.free' : errorKey(failure), field: free ? 'unit' : field === 'qty' ? 'qty' : field === 'unitCost' ? 'unit' : null });
    } finally {
      buying.current = false;
    }
  };

  const voidIt = async (id: string): Promise<void> => {
    if (readOnly) return;
    const actor = await actorFor('void', 'void_expense', t('dk.owner.action.voidExpense'));
    if (actor === null) return;
    const isPurchase = state.kind === 'ready' && state.data.list.rows.some((r) => r.id === id && r.category === 'stock_purchase');
    const done = await ask({
      title: t('dk.exp.void.title'),
      body: t(isPurchase ? 'dk.exp.void.purchaseBody' : 'dk.exp.void.body'),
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
        list={state.data.list}
        products={state.data.products}
        purchase={{ ...purchase, total: purchaseTotal }}
        now={ctx.clock()}
        form={form}
        drawerHave={state.data.drawer === null ? null : Math.max(0, state.data.drawer)}
        readOnly={readOnly}
        onPeriod={setPeriod}
        onCategory={(category) => { edit({ category }); }}
        onAmount={(amountText) => { edit({ amountText }); }}
        onDrawer={(fromDrawer) => { edit({ fromDrawer }); }}
        onNote={(note) => { edit({ note }); }}
        onSubmit={() => { void submit(); }}
        onVoid={(id) => { void voidIt(id); }}
        onPurchase={(patch) => {
          setPurchase((now) => ({ ...now, error: null, ...patch }));
        }}
        onBuy={() => { void buy(); }}
      />
      {dialog}
    </>
  );
}
