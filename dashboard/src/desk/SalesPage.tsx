import { useEffect, useRef, useState } from 'preact/hooks';
import { useI18n } from '../i18n';
import type { Actor } from '../desksync/ctx';
import { listCustomers } from '../desksync/customers';
import { DeskError } from '../desksync/errors';
import { findProductByBarcode, listProducts } from '../desksync/products';
import { lastSale, overLimit, receiptOf, sellProducts, voidSale, type SaleMethod } from '../desksync/sales';
import { loadSettings } from '../desksync/settings';
import { can } from '../desksync/staff';
import { useActionDialog } from './ActionDialog';
import { errorKey } from './errorText';
import { formatMoney, parseMoney } from './format';
import { useLoad } from './hooks';
import type { PageEnv } from './pageEnv';
import { usePrintHost } from './printHost';
import { ReceiptSheet } from './ReceiptView';
import { CustomerPickerView, filterProducts, SalesView, shortOf, type BasketLine, type Note } from './SalesView';
import { LoadingBlock, PageError } from './StateViews';

interface Basket {
  /** product id → quantity, in the order added. */
  qty: Map<string, number>;
}

const MAX_QTY = 1000;

/** Wires board Sales: reads the products, keeps the bill in memory, sells, voids the last sale, prints the receipt. */
export function SalesPage({ env }: { readonly env: PageEnv }) {
  const { t, lang } = useI18n();
  const { ctx, staff, readOnly } = env;
  const [query, setQuery] = useState('');
  const [basket, setBasket] = useState<Basket>({ qty: new Map() });
  const [customer, setCustomer] = useState<{ id: string; name: string } | null>(null);
  const [discountText, setDiscountText] = useState('');
  const [note, setNote] = useState<Note | null>(null);
  const [busy, setBusy] = useState(false);
  const [picking, setPicking] = useState(false);
  const [pickQuery, setPickQuery] = useState('');
  const running = useRef(false);
  const scanRef = useRef<HTMLInputElement>(null);
  const { ask, dialog } = useActionDialog();
  const printNode = usePrintHost(env.deps.print);

  const { state, retry } = useLoad(async () => ({
    products: await listProducts(ctx.store, { activeOnly: true }),
    last: await lastSale(ctx),
    settings: await loadSettings(ctx.store),
  }), [ctx.store, env.refresh]);

  const { state: picked } = useLoad(async () => {
    if (!picking) return null;
    const result = await listCustomers(ctx, { query: pickQuery, filter: 'all', limit: 8 });
    return result.rows.filter((row) => !row.archived);
  }, [ctx.store, picking, pickQuery]);

  const data = state.kind === 'ready' ? state.data : null;
  const byId = new Map((data?.products ?? []).map((p) => [p.id, p]));

  const lines: BasketLine[] = [];
  for (const [productId, qty] of basket.qty) {
    const p = byId.get(productId);
    if (p !== undefined) lines.push({ productId, name: p.name, price: p.price, qty, stock: p.stock });
  }
  const subtotal = lines.reduce((sum, l) => sum + l.price * l.qty, 0);
  const typed = parseMoney(discountText);
  const discountError = typed === null ? 'dk.err.invalid' : typed > subtotal ? 'dk.err.out_of_range' : null;
  const discount = typed ?? 0;
  const total = discountError === null ? subtotal - discount : null;

  // The scan field has the cursor whenever nothing else asks for it.
  useEffect(() => {
    if (state.kind === 'ready' && !picking) scanRef.current?.focus();
  }, [state.kind, picking]);

  const add = (productId: string, by = 1): void => {
    setNote(null);
    setBasket((now) => {
      const next = new Map(now.qty);
      const qty = Math.min(MAX_QTY, (next.get(productId) ?? 0) + by);
      if (qty < 1) next.delete(productId);
      else next.set(productId, qty);
      return { qty: next };
    });
  };

  const remove = (productId: string): void => {
    setBasket((now) => {
      const next = new Map(now.qty);
      next.delete(productId);
      return { qty: next };
    });
    scanRef.current?.focus();
  };

  const scan = (): void => {
    const code = query.trim();
    if (code === '') return;
    void findProductByBarcode(ctx.store, code).then(
      (product) => {
        if (product !== null) {
          add(product.id);
          setQuery('');
          setNote(null);
        } else if (data !== null) {
          // No exact barcode: one product left by the search is what was meant (Enter adds it).
          const left = filterProducts(data.products, code);
          if (left.length === 1 && left[0] !== undefined) {
            add(left[0].id);
            setQuery('');
            setNote(null);
          } else if (left.length === 0) {
            setNote({ key: 'dk.sale.unknownCode', error: true });
          }
        }
      },
      () => {
        setNote({ key: 'dk.err.generic', error: true });
      },
    );
  };

  const printReceipt = async (saleId: string): Promise<void> => {
    const receipt = await receiptOf(ctx.store, saleId);
    if (receipt === null) return;
    const settings = await loadSettings(ctx.store);
    await printNode(<ReceiptSheet header={settings.receipt_header} gymName={env.gymName} receipt={receipt} />);
  };

  const pay = async (method: SaleMethod): Promise<void> => {
    if (readOnly || running.current || lines.length === 0 || total === null || data === null) return;
    if (method === 'credit' && customer === null) {
      setNote({ key: 'dk.err.customer_required', error: true });
      setPicking(true);
      return;
    }
    running.current = true;
    setBusy(true);
    setNote(null);
    try {
      // One PIN for everything this sale needs: the `sell` permission and a discount past the limit.
      const over = overLimit(discount, subtotal, data.settings.discount_limit_pct);
      // Selling more than the count says is in stock needs the owner too (the same single PIN).
      const short = lines.filter((l) => shortOf(l) > 0);
      const needsStock = short.length > 0 && staff.role !== 'owner';
      const needsOwner = !can(staff, 'sell') || (over && !can(staff, 'discount_over_limit')) || needsStock;
      let actor: Actor = { staff };
      if (needsOwner) {
        const code = over && !can(staff, 'discount_over_limit') ? 'discount_over_limit' : needsStock ? 'sell_over_stock' : 'sell';
        const label = code === 'sell' ? t('dk.owner.action.sell') : code === 'sell_over_stock' ? t('dk.owner.action.sellOverStock') : t('dk.owner.action.discountSale');
        const warning = needsStock ? short.map((l) => (l.stock > 0 ? t('dk.sale.short.some', { stock: l.stock, name: l.name, n: shortOf(l) }) : t('dk.sale.short.none', { name: l.name, n: shortOf(l) }))).join('\n') : undefined;
        if (!(await env.requestOwner({ code, label, ...(warning === undefined ? {} : { warning }) }))) return;
        actor = { staff, ownerApproved: true };
      }
      const result = await sellProducts(ctx, actor, { lines: lines.map((l) => ({ productId: l.productId, qty: l.qty })), discount, method, customerId: customer?.id });
      setBasket({ qty: new Map() });
      setCustomer(null);
      setDiscountText('');
      setQuery('');
      env.changed();
      env.notify(t('dk.sale.done', { total: formatMoney(lang, result.total) }), { undo: { label: t('dk.sale.print'), run: () => { void printReceipt(result.saleId); } } });
      scanRef.current?.focus();
    } catch (failure: unknown) {
      setNote({ key: errorKey(failure), error: true });
      if (failure instanceof DeskError && failure.code === 'customer_required') setPicking(true);
    } finally {
      running.current = false;
      setBusy(false);
    }
  };

  const voidLast = async (): Promise<void> => {
    const last = data?.last;
    if (readOnly || last === null || last === undefined) return;
    let actor: Actor = { staff };
    if (!can(staff, 'void')) {
      if (!(await env.requestOwner({ code: 'void_sale', label: t('dk.owner.action.voidSale') }))) return;
      actor = { staff, ownerApproved: true };
    }
    const done = await ask({
      title: t('dk.sale.void.title'),
      body: t('dk.sale.void.body'),
      reasonLabel: t('dk.sale.void.reason'),
      confirm: t('dk.sale.void.confirm'),
      danger: true,
      run: async (reason) => {
        await voidSale(ctx, actor, last.saleId, reason);
      },
    });
    if (done) {
      env.changed();
      env.notify(t('dk.sale.voided'));
    }
  };

  // F9 pays cash from anywhere on the page (not behind a dialog).
  const latest = useRef(pay);
  latest.current = pay;
  useEffect(() => {
    const onKey = (event: KeyboardEvent): void => {
      if (event.key !== 'F9' || document.querySelector('[role="dialog"]') !== null) return;
      event.preventDefault();
      void latest.current('cash');
    };
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('keydown', onKey);
    };
  }, []);

  if (state.kind === 'loading') return <LoadingBlock />;
  if (state.kind === 'error') return <PageError onRetry={retry} />;
  return (
    <>
      <SalesView
        products={state.data.products}
        query={query}
        lines={lines}
        customer={customer}
        discountText={discountText}
        discountError={discountError}
        subtotal={subtotal}
        total={total}
        note={note}
        last={state.data.last}
        busy={busy}
        readOnly={readOnly}
        owner={staff.role === 'owner'}
        scanRef={scanRef}
        onQuery={(value) => {
          setNote(null);
          setQuery(value);
        }}
        onScan={scan}
        onAdd={(id) => { add(id); }}
        onQty={(id, delta) => { add(id, delta); }}
        onRemove={remove}
        onDiscount={(value) => {
          setDiscountText(value);
        }}
        onPay={(method) => { void pay(method); }}
        onPickCustomer={() => {
          setPickQuery('');
          setPicking(true);
        }}
        onClearCustomer={() => { setCustomer(null); }}
        onVoidLast={() => { void voidLast(); }}
        onPrintLast={() => {
          const last = state.data.last;
          if (last !== null) void printReceipt(last.saleId);
        }}
        onOpenSettings={env.openSettings}
      />
      {picking ? (
        <CustomerPickerView
          query={pickQuery}
          rows={picked.kind === 'ready' ? picked.data : null}
          onQuery={setPickQuery}
          onPick={(row) => {
            setCustomer({ id: row.id, name: row.name });
            setNote(null);
            setPicking(false);
          }}
          onCancel={() => { setPicking(false); }}
        />
      ) : null}
      {dialog}
    </>
  );
}
