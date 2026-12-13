import { useI18n, type MessageKey } from '../i18n';
import type { Receipt, SaleMethod } from '../desksync/sales';
import { formatPlain, formatWhen } from './format';

export const METHOD_LABEL: Record<SaleMethod, MessageKey> = { cash: 'dk.sale.pay.cash', card: 'dk.sale.pay.card', credit: 'dk.sale.pay.credit' };

/** The first word of a name ("Sara Ali" prints "Sara"). */
const firstName = (name: string): string => name.trim().split(' ')[0] ?? '';

/**
 * What prints for a sale: a narrow 80 mm receipt (hidden on screen). The gym's
 * receipt header, the time, the lines, the discount, the total, the method and
 * the staff's first name. No customer phone, no customer at all.
 */
export function ReceiptSheet({ header, gymName, receipt }: { readonly header: string; readonly gymName: string; readonly receipt: Receipt }) {
  const { t, lang } = useI18n();
  return (
    <section class="dk-print" aria-hidden="true">
      <article class="dk-receipt">
        <header>
          <p class="gym" dir="auto">
            {gymName}
          </p>
          {header === '' ? null : (
            <p class="head" dir="auto">
              {header}
            </p>
          )}
          <p class="when">{formatWhen(lang, receipt.at)}</p>
        </header>
        <table>
          <thead>
            <tr>
              <th scope="col">{t('dk.sale.receipt.item')}</th>
              <th scope="col" class="end">
                {t('dk.sale.total')}
              </th>
            </tr>
          </thead>
          <tbody>
            {receipt.lines.map((line, index) => (
              <tr key={`${line.name}:${String(index)}`}>
                <td dir="auto">
                  {line.name}
                  <span class="qty">{t('dk.sale.line.price', { price: formatPlain(lang, line.unitPrice), qty: line.qty })}</span>
                </td>
                <td class="end">{formatPlain(lang, line.total)}</td>
              </tr>
            ))}
          </tbody>
        </table>
        <dl>
          {receipt.discount > 0 ? (
            <div>
              <dt>{t('dk.sale.receipt.discount')}</dt>
              <dd>{formatPlain(lang, receipt.discount)}</dd>
            </div>
          ) : null}
          <div class="tot">
            <dt>{t('dk.sale.total')}</dt>
            <dd>{formatPlain(lang, receipt.total)}</dd>
          </div>
          <div>
            <dt>{t('dk.sale.receipt.method')}</dt>
            <dd>{t(METHOD_LABEL[receipt.method])}</dd>
          </div>
        </dl>
        <p class="who" dir="auto">
          {t('dk.sale.receipt.staff', { name: firstName(receipt.staffName) })}
        </p>
        <p class="thanks">{t('dk.sale.receipt.thanks')}</p>
      </article>
    </section>
  );
}
