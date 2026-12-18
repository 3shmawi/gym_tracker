import type { ComponentChildren } from 'preact';
import { useI18n, type MessageKey } from '../i18n';
import type { PartOfDay, PastShift, ShiftReport, Tally } from '../desksync/cash';
import { StateBlock } from '../ui/states';
import { UpdateCard, type UpdateUi } from './updateUi';
import { formatMoney, formatWhen, parseMoney, shortDay, timeOf } from './format';
import { Money } from './Money';

/** What the Cash page shows: the open shift with its report, or none; the past shifts. */
export interface CashData {
  report: ShiftReport | null;
  past: PastShift[];
  /** What the gym's cash-difference alert is (piastres). */
  alertLimit: number;
}

export interface CashViewProps {
  data: CashData;
  readOnly: boolean;
  countedText: string;
  note: string;
  error: MessageKey | null;
  busy: boolean;
  onCounted: (value: string) => void;
  onNote: (value: string) => void;
  onClose: () => void;
  onOpen: () => void;
  /** An update is ready: with no shift open it is offered here (a closed shift is the best time to restart). */
  update?: UpdateUi | null | undefined;
}

export const PART_LABEL: Record<PartOfDay, MessageKey> = { morning: 'dk.cash.part.morning', afternoon: 'dk.cash.part.afternoon', night: 'dk.cash.part.night' };

/** The three looks of the live difference. */
export type DiffTone = 'ok' | 'short' | 'over';
export const diffTone = (difference: number): DiffTone => (difference === 0 ? 'ok' : difference < 0 ? 'short' : 'over');

function Line({ label, value, tone }: { readonly label: string; readonly value: ComponentChildren; readonly tone?: 'plus' | 'minus' }) {
  return (
    <div class="dk-cash-line">
      <dt>{label}</dt>
      <dd class={tone ?? ''}>{value}</dd>
    </div>
  );
}

/** The lines of the "what should be in the drawer" card, shared with the printed report. */
export function ExpectedLines({ report, plain }: { readonly report: ShiftReport; readonly plain?: boolean }) {
  const { t, lang } = useI18n();
  const bare = plain === true;
  const money = (n: number, signed = false) => <Money lang={lang} piastres={n} signed={signed} bare={bare} />;
  const plus = (tally: Tally) => money(tally.sum, true);
  const minus = (n: number) => money(-n, true);
  return (
    <dl class="dk-cash-lines">
      <Line label={t('dk.cash.float')} value={money(report.float)} />
      <Line label={t('dk.cash.subs', { n: report.subscriptions.count })} value={plus(report.subscriptions)} tone="plus" />
      <Line label={t('dk.cash.sales', { n: report.sales.count })} value={plus(report.sales)} tone="plus" />
      <Line label={t('dk.cash.collections', { n: report.collections.count })} value={plus(report.collections)} tone="plus" />
      <Line label={t('dk.cash.refunds', { n: report.refunds.count })} value={minus(report.refunds.sum)} tone="minus" />
      <Line label={t('dk.cash.expenses', { n: report.expenses.count })} value={minus(report.expenses.sum)} tone="minus" />
    </dl>
  );
}

/** Board "Cash": the expected amount, the count and its difference, the past shifts. */
export function CashView({ data, readOnly, countedText, note, error, busy, onCounted, onNote, onClose, onOpen, update }: CashViewProps) {
  const { t, lang } = useI18n();
  const { report } = data;
  const [first = '', ...rest] = t('dk.cash.title').split(' ');
  const heading = (
    <h1 class="dk-title">
      {first} <span class="acc">{rest.join(' ')}</span>
    </h1>
  );

  let body: ComponentChildren;
  if (report === null) {
    body = (
      <section class="dk-card-s dk-cash-none" aria-labelledby="dk-cash-none-h">
        <StateBlock icon="clock" title={t('dk.cash.none.title')}>
          <p class="sub" id="dk-cash-none-h">
            {t('dk.cash.none.body')}
          </p>
          <button type="button" class="btn pri" disabled={readOnly} onClick={onOpen}>
            {t('dk.cash.open')}
          </button>
        </StateBlock>
      </section>
    );
  } else {
    const typed = countedText.trim() === '' ? null : parseMoney(countedText);
    const difference = typed === null ? null : typed - report.expected;
    const tone = difference === null ? null : diffTone(difference);
    const over = difference !== null && Math.abs(difference) > data.alertLimit;
    body = (
      <div class="dk-split dk-cash-cols">
        <section class="dk-card-s dk-cash-card" aria-labelledby="dk-cash-exp-h">
          <h2 id="dk-cash-exp-h" class="h2">
            {t('dk.cash.expected.title')}
          </h2>
          <ExpectedLines report={report} />
          <hr class="dk-cash-rule" />
          <div class="dk-cash-total">
            <span>{t('dk.cash.expected')}</span>
            <b data-testid="cash-expected" class={report.expected < 0 ? 'dk-d-short' : ''}>
              <Money lang={lang} piastres={report.expected} />
            </b>
          </div>
          {report.expected < 0 ? (
            <p class="errt dk-cash-neg" role="status" data-testid="cash-expected-negative">
              {t('dk.cash.expected.negative', { amount: formatMoney(lang, -report.expected) })}
            </p>
          ) : null}
          <div class="dk-cash-nc">
            <span>{t('dk.cash.noncash')}</span>
            <b>
              <Money lang={lang} piastres={report.nonCash} />
            </b>
          </div>
        </section>

        <form
          class="dk-cash-card ink dk-count"
          aria-labelledby="dk-cash-count-h"
          onSubmit={(event) => {
            event.preventDefault();
            onClose();
          }}
        >
          <h2 id="dk-cash-count-h" class="h2">
            {t('dk.cash.count.title')}
          </h2>
          <div class="field">
            <label for="dk-cash-counted">{t('dk.cash.count.label')}</label>
            <input id="dk-cash-counted" class={`in dk-money-in big${error === 'dk.err.invalid' || error === 'dk.err.out_of_range' ? ' bad' : ''}`} dir="ltr" inputMode="decimal" autoComplete="off" value={countedText} disabled={readOnly} onInput={(e) => { onCounted(e.currentTarget.value); }} />
          </div>
          {difference === null || tone === null ? (
            <p class="dk-diff idle" role="status">
              {t('dk.cash.diff.idle')}
            </p>
          ) : (
            <div class={`dk-diff ${tone}`} role="status">
              <b>
                <Money lang={lang} piastres={difference} signed />
              </b>
              <span>
                {report.expected < 0 ? t('dk.cash.expected.negative', { amount: formatMoney(lang, -report.expected) }) : tone === 'ok' ? t('dk.cash.diff.ok') : t(tone === 'short' ? 'dk.cash.diff.short' : 'dk.cash.diff.over', { amount: formatMoney(lang, Math.abs(difference)) })}
                {over && report.expected >= 0 ? ` ${t('dk.cash.diff.alert', { limit: formatMoney(lang, data.alertLimit) })}` : ''}
              </span>
            </div>
          )}
          <div class="field">
            <label for="dk-cash-note">{t('dk.cash.note.label')}</label>
            <input id="dk-cash-note" class={`in${error === 'dk.err.required' ? ' bad' : ''}`} autoComplete="off" placeholder={t('dk.cash.note.ph')} value={note} disabled={readOnly} onInput={(e) => { onNote(e.currentTarget.value); }} />
          </div>
          {error === null ? null : (
            <p class="errt" role="alert">
              {t(error === 'dk.err.required' ? 'dk.cash.noteRequired' : error)}
            </p>
          )}
          <button type="submit" class="btn pri dk-close-btn" disabled={readOnly || busy || countedText.trim() === ''}>
            {t('dk.cash.close')}
          </button>
          <p class="cap">{t('dk.cash.backupNote')}</p>
        </form>
      </div>
    );
  }

  return (
    <div class="dk-cash">
      <div class="dk-pagehead">
        <div>
          {report === null ? null : (
            <p class="dk-lead dk-cash-kicker">
              {t('dk.cash.sub', { part: t(PART_LABEL[report.partOfDay]), staff: report.staffName, time: timeOf(lang, report.openedAt) })}
            </p>
          )}
          {heading}
        </div>
        {report === null ? null : <span class="badge ok">{t('dk.cash.ops', { n: report.operations })}</span>}
      </div>
      {body}
      {report === null && update !== null && update !== undefined ? <UpdateCard update={update} /> : null}
      <section class="dk-card-s" aria-labelledby="dk-cash-past-h">
        <h2 id="dk-cash-past-h" class="h2">
          {t('dk.cash.past')}
        </h2>
        {data.past.length === 0 ? (
          <p class="sub dk-empty-line">{t('dk.cash.past.none')}</p>
        ) : (
          <div class="dk-tablebox flat">
            <table class="dk-table cash">
              <thead>
                <tr>
                  <th scope="col">{t('dk.cash.col.shift')}</th>
                  <th scope="col">{t('dk.cash.col.staff')}</th>
                  <th scope="col">{t('dk.cash.col.expected')}</th>
                  <th scope="col">{t('dk.cash.col.counted')}</th>
                  <th scope="col">{t('dk.cash.col.diff')}</th>
                </tr>
              </thead>
              <tbody>
                {data.past.map((shift) => (
                  <tr key={shift.sessionId}>
                    <th scope="row">
                      {t(PART_LABEL[shift.partOfDay])} · {shortDay(lang, shift.businessDate)}
                    </th>
                    <td><bdi>{shift.staffName}</bdi></td>
                    <td>
                      <Money lang={lang} piastres={shift.expected} />
                    </td>
                    <td>
                      <Money lang={lang} piastres={shift.counted} />
                    </td>
                    <td class={`dk-d-${diffTone(shift.difference)}`}>
                      <Money lang={lang} piastres={shift.difference} signed />
                      {shift.flagged ? (
                        <span class="dk-flag" role="img" aria-label={t('dk.cash.flag')} title={t('dk.cash.flag')}>
                          {' '}
                          ⚑
                        </span>
                      ) : null}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </div>
  );
}

export interface ShiftPrint {
  gymName: string;
  report: ShiftReport;
  counted: number;
  difference: number;
  note: string;
  closedAt: number;
}

/** What prints at close: a small A4 report of the shift. Hidden on screen. */
export function ShiftSheet({ gymName, report, counted, difference, note, closedAt }: ShiftPrint) {
  const { t, lang } = useI18n();
  return (
    <section class="dk-print" aria-hidden="true">
      <article class="dk-shiftrep">
        <header>
          <p class="gym" dir="auto">
            {gymName}
          </p>
          <h1>{t('dk.cash.rep.title')}</h1>
          <p>
            {t(PART_LABEL[report.partOfDay])} · {shortDay(lang, report.businessDate)}
          </p>
        </header>
        <dl class="dk-cash-lines meta">
          <Line label={t('dk.cash.rep.staff')} value={report.staffName} />
          <Line label={t('dk.cash.rep.opened')} value={formatWhen(lang, report.openedAt)} />
          <Line label={t('dk.cash.rep.closed')} value={formatWhen(lang, closedAt)} />
        </dl>
        <ExpectedLines report={report} plain />
        <hr class="dk-cash-rule" />
        <dl class="dk-cash-lines">
          <Line label={t('dk.cash.expected')} value={<Money lang={lang} piastres={report.expected} bare />} />
          <Line label={t('dk.cash.rep.counted')} value={<Money lang={lang} piastres={counted} bare />} />
          <Line label={t('dk.cash.rep.diff')} value={<Money lang={lang} piastres={difference} signed bare />} />
          <Line label={t('dk.cash.noncash')} value={<Money lang={lang} piastres={report.nonCash} bare />} />
        </dl>
        {note === '' ? null : (
          <p class="note" dir="auto">
            {t('dk.cash.rep.note')}: {note}
          </p>
        )}
        <p class="sign">{t('dk.cash.rep.sign')}</p>
      </article>
    </section>
  );
}
