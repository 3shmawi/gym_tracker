import type { Ref } from 'preact';
import { Icon } from '../ui/icons';
import { Dialog } from '../ui/Dialog';
import { StateBlock } from '../ui/states';
import { useI18n, type MessageKey } from '../i18n';
import type { CustomerSummary } from '../desksync/customers';
import type { ProductStock } from '../desksync/products';
import type { SaleMethod, SaleSummary } from '../desksync/sales';
import { timeOf } from './format';
import { Money } from './Money';
import { initialOf } from './memberText';
import { barcodeCandidates, searchKey } from '../desksync/text';

export interface BasketLine {
  productId: string;
  name: string;
  /** Piastres per unit. */
  price: number;
  qty: number;
  /** What the desk's count says is in stock (may be zero or below). */
  stock: number;
}

/** How many of the line the count cannot cover (0 when it all fits). */
export function shortOf(line: Pick<BasketLine, 'qty' | 'stock'>): number {
  return Math.max(0, line.qty - Math.max(line.stock, 0));
}

/** "300 g" stays on one line: a number and a short unit are joined with a no-break space. */
export function keepTogether(name: string): string {
  return name.replace(/(\d)\s+(\p{L}{1,3})(?![\p{L}\d])/gu, '$1\u00A0$2');
}

export interface Note {
  key: MessageKey;
  error: boolean;
}

export interface SalesViewProps {
  products: ProductStock[];
  query: string;
  lines: BasketLine[];
  customer: { id: string; name: string } | null;
  discountText: string;
  discountError: MessageKey | null;
  subtotal: number;
  /** Piastres to pay; null while the discount is wrong. */
  total: number | null;
  note: Note | null;
  last: SaleSummary | null;
  busy: boolean;
  readOnly: boolean;
  /** The person at the counter is the owner (the empty state offers Settings). */
  owner: boolean;
  scanRef: Ref<HTMLInputElement>;
  onQuery: (value: string) => void;
  onScan: () => void;
  onAdd: (productId: string) => void;
  onQty: (productId: string, delta: number) => void;
  onRemove: (productId: string) => void;
  onDiscount: (value: string) => void;
  onPay: (method: SaleMethod) => void;
  onPickCustomer: () => void;
  onClearCustomer: () => void;
  onVoidLast: () => void;
  onPrintLast: () => void;
  onOpenSettings: () => void;
}

/** What a tile says about the stock: the count, "only n" in the warning colour when low, "out" at zero, "n short" below zero. */
export function stockText(product: Pick<ProductStock, 'stock' | 'low'>): { key: MessageKey; n: number; tone: 'ok' | 'low' | 'out' | 'short' } {
  if (product.stock < 0) return { key: 'dk.sale.stock.short', n: -product.stock, tone: 'short' };
  if (product.stock === 0) return { key: 'dk.sale.stock.out', n: 0, tone: 'out' };
  if (product.low) return { key: 'dk.sale.stock.low', n: product.stock, tone: 'low' };
  return { key: 'dk.sale.stock.in', n: product.stock, tone: 'ok' };
}

/** The products the search leaves: the typed text is in the name or the barcode. */
export function filterProducts(products: readonly ProductStock[], query: string): ProductStock[] {
  const key = searchKey(query);
  if (key === '') return [...products];
  const codes = barcodeCandidates(query);
  return products.filter((p) => {
    if (searchKey(p.name).includes(key)) return true;
    const barcode = p.barcode?.toUpperCase();
    return barcode !== undefined && codes.some((code) => barcode.includes(code));
  });
}

/** Board Sales: the product grid on the start side, the bill on the end side. */
export function SalesView(props: SalesViewProps) {
  const { t, lang } = useI18n();
  const { products, query, lines, customer, last, busy, readOnly, note } = props;
  const shown = filterProducts(products, query);
  const empty = lines.length === 0;
  const blocked = busy || readOnly || empty || props.total === null;

  if (products.length === 0) {
    return (
      <div class="dk-sales">
        <h1 class="dk-title">{t('dk.sale.title')}</h1>
        <section class="dk-card-s dk-cash-none">
          <StateBlock icon="cart" title={t('dk.sale.empty.title')}>
            <p class="sub">{t(props.owner ? 'dk.sale.empty.body' : 'dk.sale.empty.staff')}</p>
            {props.owner ? (
              <button type="button" class="btn pri" onClick={props.onOpenSettings}>
                {t('dk.sale.empty.action')}
              </button>
            ) : null}
          </StateBlock>
        </section>
      </div>
    );
  }

  return (
    <div class="dk-sales">
      <section class="dk-sales-main" aria-label={t('dk.sale.grid')}>
        <div class="dk-pagehead">
          <h1 class="dk-title">{t('dk.sale.title')}</h1>
          <form
            class="dk-sale-scan"
            onSubmit={(event) => {
              event.preventDefault();
              props.onScan();
            }}
          >
            <Icon name="scan" />
            <input
              ref={props.scanRef}
              data-scan="1"
              type="text"
              dir="auto"
              autoComplete="off"
              maxLength={100}
              aria-label={t('dk.sale.scan.label')}
              placeholder={t('dk.sale.scan.placeholder')}
              value={query}
              onInput={(event) => {
                props.onQuery(event.currentTarget.value);
              }}
              onKeyDown={(event) => {
                if (event.key === 'Escape' && query !== '') {
                  event.preventDefault();
                  props.onQuery('');
                }
              }}
            />
          </form>
        </div>
        <div class="dk-chips" role="group" aria-label={t('dk.sale.chips')}>
          <button type="button" class="dk-chip-btn on" aria-pressed="true">
            {t('dk.sale.chip.all')}
          </button>
        </div>
        {note === null ? null : (
          <p class={note.error ? 'errt' : 'sub'} role={note.error ? 'alert' : 'status'}>
            {t(note.key)}
          </p>
        )}
        {shown.length === 0 ? (
          <p class="sub dk-empty-line">{t('dk.sale.noMatch')}</p>
        ) : (
          <ul class="dk-tiles">
            {shown.map((p, index) => {
              const stock = stockText(p);
              const inBill = lines.find((l) => l.productId === p.id)?.qty ?? 0;
              return (
                <li key={p.id}>
                  <button
                    type="button"
                    class={`dk-tile${inBill > 0 ? ' sel' : ''}`}
                    disabled={readOnly || busy}
                    onClick={() => { props.onAdd(p.id); }}
                  >
                    <span class="dk-tile-top">
                      <span class={`dk-tile-ini t${String(index % 3)}`} aria-hidden="true">
                        {initialOf(p.name)}
                      </span>
                      <span key={inBill} class={`dk-tile-add${inBill > 0 ? ' has' : ''}`} aria-hidden="true">
                        {inBill > 0 ? <span class="num">×{inBill}</span> : <Icon name="plus" />}
                      </span>
                    </span>
                    <span class="sr-only">{t('dk.sale.tile.add')} </span>
                    <span class="dk-tile-name">
                      <bdi>{p.name}</bdi>
                    </span>
                    <span class="dk-tile-row">
                      <Money lang={lang} piastres={p.price} />
                      <span class={`dk-stock ${stock.tone}`}>{t(stock.key, { n: stock.n })}</span>
                    </span>
                    {inBill > 0 ? <span class="sr-only">{`, ${t('dk.sale.tile.inBill', { n: inBill })}`}</span> : null}
                  </button>
                </li>
              );
            })}
          </ul>
        )}
      </section>

      <aside class="dk-bill" aria-label={t('dk.sale.bill')}>
        <div class="dk-bill-head">
          <h2 class="h2">{t('dk.sale.bill')}</h2>
          {customer === null ? (
            <button type="button" class="btn sm" disabled={readOnly} onClick={props.onPickCustomer}>
              {t('dk.sale.customer.add')}
            </button>
          ) : (
            <span class="dk-bill-cust">
              <button type="button" class="btn sm" disabled={readOnly} onClick={props.onPickCustomer}>
                <bdi>{t('dk.sale.customer.set', { name: customer.name })}</bdi>
              </button>
              <button type="button" class="ib" aria-label={t('dk.sale.customer.remove')} onClick={props.onClearCustomer}>
                <Icon name="close" />
              </button>
            </span>
          )}
        </div>
        {empty ? (
          <p class="sub dk-empty-line">{t('dk.sale.empty.hint')}</p>
        ) : (
          <ul class="dk-bill-lines">
            {lines.map((line) => (
              <li
                key={line.productId}
                onKeyDown={(event) => {
                  if (event.key === 'Delete') {
                    event.preventDefault();
                    props.onRemove(line.productId);
                  }
                }}
              >
                <div class="dk-bill-name">
                  <b><bdi>{keepTogether(line.name)}</bdi></b>
                  <span class="cap">
                    <Money lang={lang} piastres={line.price} /> × <bdi class="num">{line.qty}</bdi>
                  </span>
                  {shortOf(line) === 0 ? null : (
                    <span class="errt dk-line-short" role="status">
                      {line.stock > 0
                        ? t('dk.sale.short.some', { stock: line.stock, name: line.name, n: shortOf(line) })
                        : t('dk.sale.short.none', { name: line.name, n: shortOf(line) })}
                    </span>
                  )}
                </div>
                <div class="dk-qty">
                  <button type="button" class="btn sm" aria-label={`${t('dk.sale.line.minus')}: ${line.name}`} onClick={() => { props.onQty(line.productId, -1); }}>
                    −
                  </button>
                  <b class="num">{line.qty}</b>
                  <button type="button" class="btn sm" aria-label={`${t('dk.sale.line.plus')}: ${line.name}`} onClick={() => { props.onQty(line.productId, 1); }}>
                    +
                  </button>
                </div>
                <b class="dk-line-total">
                  <Money lang={lang} piastres={line.price * line.qty} />
                </b>
              </li>
            ))}
          </ul>
        )}
        {empty ? null : (
        <dl class="dk-bill-sums">
          <div>
            <dt>{t('dk.sale.subtotal')}</dt>
            <dd>
              <Money lang={lang} piastres={props.subtotal} />
            </dd>
          </div>
          <div>
            <dt>
              <label for="dk-sale-discount">{t('dk.sale.discount')}</label>
            </dt>
            <dd>
              <input
                id="dk-sale-discount"
                class={`in dk-money-in dk-disc-in${props.discountError === null ? '' : ' bad'}`}
                dir="ltr"
                inputMode="decimal"
                autoComplete="off"
                disabled={readOnly || empty}
                value={props.discountText}
                aria-invalid={props.discountError !== null}
                aria-describedby={props.discountError === null ? undefined : 'dk-sale-discount-err'}
                onInput={(event) => {
                  props.onDiscount(event.currentTarget.value);
                }}
              />
            </dd>
          </div>
          <div class="grand">
            <dt>{t('dk.sale.total')}</dt>
            <dd>{props.total === null ? '—' : <Money lang={lang} piastres={props.total} />}</dd>
          </div>
        </dl>
        )}
        {props.discountError === null ? null : (
          <p id="dk-sale-discount-err" class="errt" role="alert">
            {t(props.discountError)}
          </p>
        )}
        <div class="dk-pay-grid" role="group" aria-label={t('dk.sale.pay')}>
          <button type="button" class="btn pri" disabled={blocked} onClick={() => { props.onPay('cash'); }}>
            {t('dk.sale.pay.cash')} <kbd>F9</kbd>
          </button>
          <button type="button" class="btn" disabled={blocked} onClick={() => { props.onPay('card'); }}>
            {t('dk.sale.pay.card')}
          </button>
          <button type="button" class="btn danger" disabled={blocked} onClick={() => { props.onPay('credit'); }}>
            {t('dk.sale.pay.credit')}
          </button>
        </div>
        <p class="cap">{t('dk.sale.creditNote')}</p>
        <div class="dk-last-sale">
          {last === null ? (
            <span class="cap">{t('dk.sale.last.none')}</span>
          ) : (
            <>
              <span class="cap dk-grow dk-last-text">
                {t('dk.sale.lastLabel')} · <span class="dk-nw">{timeOf(lang, last.at)}</span> · <Money lang={lang} piastres={last.total} />
              </span>
              <button type="button" class="btn sm" onClick={props.onPrintLast}>
                {t('dk.sale.print')}
              </button>
              <button type="button" class="btn sm danger" disabled={readOnly} onClick={props.onVoidLast}>
                {t('dk.sale.void')}
              </button>
            </>
          )}
        </div>
      </aside>
    </div>
  );
}

export interface CustomerPickerProps {
  query: string;
  rows: CustomerSummary[] | null;
  onQuery: (value: string) => void;
  onPick: (row: CustomerSummary) => void;
  onCancel: () => void;
}

/** The small member picker of the bill: a search box and the matches. */
export function CustomerPickerView({ query, rows, onQuery, onPick, onCancel }: CustomerPickerProps) {
  const { t } = useI18n();
  return (
    <Dialog titleId="dk-pick-title" onClose={onCancel} initialFocus="input" className="dk-pick">
      <div class="stack">
        <h2 id="dk-pick-title" class="h2">
          {t('dk.sale.picker.title')}
        </h2>
        <div class="field">
          <label for="dk-pick-q">{t('dk.sale.picker.label')}</label>
          <input id="dk-pick-q" class="in" type="search" dir="auto" autoComplete="off" value={query} onInput={(event) => { onQuery(event.currentTarget.value); }} />
        </div>
        {rows === null ? null : rows.length === 0 ? (
          <p class="sub">{t('dk.sale.picker.none')}</p>
        ) : (
          <ul class="dk-pick-list">
            {rows.map((row) => (
              <li key={row.id}>
                <button type="button" class="btn" onClick={() => { onPick(row); }}>
                  <b><bdi>{row.name}</bdi></b>
                  <span class="cap" dir="ltr">
                    {row.barcode}
                  </span>
                </button>
              </li>
            ))}
          </ul>
        )}
        <div class="acts">
          <button type="button" class="btn" onClick={onCancel}>
            {t('dk.cancel')} <kbd>Esc</kbd>
          </button>
        </div>
      </div>
    </Dialog>
  );
}
