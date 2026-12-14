import type { Ref } from 'preact';
import { Icon } from '../ui/icons';
import { numberLocale, useI18n, type MessageKey } from '../i18n';
import { MEMBER_FIELDS, PAYMENT_FIELDS, SUBSCRIPTION_FIELDS, type Mapping, type MappingChange } from '../importer/mapping';
import type { Plan, ProblemCode } from '../importer/plan';
import type { ImportReport, ImportState } from '../importer/run';
import type { ReadErrorCode } from '../importer/source';
import { dayWhen, formatMoney, megabytes } from './format';

export type ImportStep = 1 | 2 | 3 | 4;

/** What the Columns section lists: the tables of the old file and their columns. */
export interface TableInfo {
  name: string;
  columns: string[];
}

export type RunFailure = { done: number; total: number; key: MessageKey };

export interface ImportViewProps {
  step: ImportStep;
  state: ImportState;
  file: { name: string; size: number } | null;
  reading: boolean;
  /** A read error code, a mapping blocker, or a start-of-import refusal. */
  error: MessageKey | null;
  plan: Plan | null;
  mapping: Mapping | null;
  tables: TableInfo[];
  oldPackageName: string;
  progress: { done: number; total: number } | null;
  failure: RunFailure | null;
  report: ImportReport | null;
  busy: boolean;
  readOnly: boolean;
  now: number;
  fileInput: Ref<HTMLInputElement>;
  onChooseFile: () => void;
  onFile: (file: File) => void;
  onOtherFile: () => void;
  onMapping: (change: MappingChange) => void;
  onImport: () => void;
  onBack: () => void;
  onNext: () => void;
  onAgain: () => void;
  onLive: () => void;
}

const ERROR_KEY: Record<ReadErrorCode, MessageKey> = {
  too_big: 'dk.imp.err.too_big',
  empty: 'dk.imp.err.empty',
  password: 'dk.imp.err.password',
  corrupt: 'dk.imp.err.corrupt',
  not_access: 'dk.imp.err.not_access',
};

/** The message key of a read error code. */
export const readErrorKey = (code: ReadErrorCode): MessageKey => ERROR_KEY[code];

const PROBLEM_KEY: Record<ProblemCode, MessageKey> = {
  member_no_name: 'dk.imp.p.member_no_name',
  member_duplicate_key: 'dk.imp.p.member_duplicate_key',
  member_no_key: 'dk.imp.p.member_no_key',
  member_no_phone: 'dk.imp.p.member_no_phone',
  member_bad_phone: 'dk.imp.p.member_bad_phone',
  member_duplicate_barcode: 'dk.imp.p.member_duplicate_barcode',
  sub_unknown_member: 'dk.imp.p.sub_unknown_member',
  sub_no_start: 'dk.imp.p.sub_no_start',
  sub_bad_end: 'dk.imp.p.sub_bad_end',
  sub_bad_price: 'dk.imp.p.sub_bad_price',
  sub_no_package: 'dk.imp.p.sub_no_package',
  sub_sessions_used: 'dk.imp.p.sub_sessions_used',
  pay_unknown_member: 'dk.imp.p.pay_unknown_member',
  pay_no_subscription: 'dk.imp.p.pay_no_subscription',
  pay_bad_amount: 'dk.imp.p.pay_bad_amount',
  pay_bad_date: 'dk.imp.p.pay_bad_date',
};

const FIELD_KEY: Record<string, MessageKey> = {
  'members.key': 'dk.imp.f.key',
  'members.name': 'dk.imp.f.name',
  'members.phone': 'dk.imp.f.phone',
  'members.barcode': 'dk.imp.f.barcode',
  'members.gender': 'dk.imp.f.gender',
  'members.notes': 'dk.imp.f.notes',
  'subscriptions.key': 'dk.imp.f.subKey',
  'subscriptions.member': 'dk.imp.f.member',
  'subscriptions.package': 'dk.imp.f.package',
  'subscriptions.start': 'dk.imp.f.start',
  'subscriptions.end': 'dk.imp.f.end',
  'subscriptions.days': 'dk.imp.f.days',
  'subscriptions.price': 'dk.imp.f.price',
  'subscriptions.paid': 'dk.imp.f.paid',
  'subscriptions.remaining': 'dk.imp.f.remaining',
  'subscriptions.sessionsLeft': 'dk.imp.f.sessionsLeft',
  'payments.member': 'dk.imp.f.member',
  'payments.amount': 'dk.imp.f.amount',
  'payments.date': 'dk.imp.f.date',
  'payments.subscription': 'dk.imp.f.subscription',
};

const STEPS: { step: ImportStep; key: MessageKey }[] = [
  { step: 1, key: 'dk.imp.step1' },
  { step: 2, key: 'dk.imp.step2' },
  { step: 3, key: 'dk.imp.step3' },
  { step: 4, key: 'dk.imp.step4' },
];

function StepBar({ step, allDone }: { readonly step: ImportStep; readonly allDone: boolean }) {
  const { t } = useI18n();
  return (
    <ol class="dk-steps" aria-label={t('dk.imp.steps')}>
      {STEPS.map((s) => {
        const done = allDone || s.step < step;
        const now = !allDone && s.step === step;
        return (
          <li key={s.step} class={done ? 'done' : now ? 'now' : ''} aria-current={now ? 'step' : undefined}>
            {t(s.key)}
            {done ? (
              <>
                {' '}
                <Icon name="check" />
                <span class="sr-only">{t('dk.imp.step.done')}</span>
              </>
            ) : null}
          </li>
        );
      })}
    </ol>
  );
}

function ColumnSelect({ id, label, value, columns, onChange }: { readonly id: string; readonly label: string; readonly value: string | null; readonly columns: readonly string[]; readonly onChange: (column: string | null) => void }) {
  const { t } = useI18n();
  return (
    <div class="field">
      <label for={id}>{label}</label>
      <select id={id} class="in" dir="auto" value={value ?? ''} onChange={(e) => { onChange(e.currentTarget.value === '' ? null : e.currentTarget.value); }}>
        <option value="">{t('dk.imp.cols.none')}</option>
        {columns.map((c) => (
          <option key={c} value={c}>
            {c}
          </option>
        ))}
      </select>
    </div>
  );
}

function Group({ group, title, table, fields, mapping, tables, optional, onMapping }: { readonly group: 'members' | 'subscriptions' | 'payments'; readonly title: string; readonly table: string | null; readonly fields: readonly string[]; readonly mapping: Record<string, string | null> | null; readonly tables: TableInfo[]; readonly optional: boolean; readonly onMapping: (change: MappingChange) => void }) {
  const { t } = useI18n();
  const columns = tables.find((x) => x.name === table)?.columns ?? [];
  return (
    <fieldset class="dk-imp-group">
      <legend class="dk-h3">{title}</legend>
      <div class="field">
        <label for={`imp-${group}-table`}>{t('dk.imp.cols.table')}</label>
        <select id={`imp-${group}-table`} class="in" dir="auto" value={table ?? ''} onChange={(e) => { onMapping({ group, table: e.currentTarget.value === '' ? null : e.currentTarget.value }); }}>
          {optional ? <option value="">{t('dk.imp.cols.none')}</option> : null}
          {tables.map((x) => (
            <option key={x.name} value={x.name}>
              {x.name}
            </option>
          ))}
        </select>
      </div>
      {table === null || mapping === null
        ? null
        : fields.map((field) => (
            <ColumnSelect key={field} id={`imp-${group}-${field}`} label={t(FIELD_KEY[`${group}.${field}`] ?? 'dk.imp.f.name')} value={mapping[field] ?? null} columns={columns} onChange={(column) => { onMapping({ group, field, column }); }} />
          ))}
    </fieldset>
  );
}

function Columns({ mapping, tables, onMapping }: { readonly mapping: Mapping; readonly tables: TableInfo[]; readonly onMapping: (change: MappingChange) => void }) {
  const { t } = useI18n();
  return (
    <details class="dk-imp-cols">
      <summary class="dk-h3">{t('dk.imp.cols.title')}</summary>
      <p class="cap">{t('dk.imp.cols.body')}</p>
      <div class="dk-imp-groups">
        <Group group="members" title={t('dk.imp.cols.members')} table={mapping.members.table} fields={MEMBER_FIELDS} mapping={{ ...mapping.members }} tables={tables} optional={false} onMapping={onMapping} />
        <Group group="subscriptions" title={t('dk.imp.cols.subs')} table={mapping.subscriptions?.table ?? null} fields={SUBSCRIPTION_FIELDS} mapping={mapping.subscriptions === undefined ? null : { ...mapping.subscriptions }} tables={tables} optional onMapping={onMapping} />
        <Group group="payments" title={t('dk.imp.cols.pays')} table={mapping.payments?.table ?? null} fields={PAYMENT_FIELDS} mapping={mapping.payments === undefined ? null : { ...mapping.payments }} tables={tables} optional onMapping={onMapping} />
      </div>
    </details>
  );
}

function Report({ report }: { readonly report: ImportReport }) {
  const { t, lang } = useI18n();
  const n = (value: number): string => new Intl.NumberFormat(numberLocale(lang)).format(value);
  const nothing = report.imported + report.updated + report.replaced + report.archived === 0;
  const lines: [MessageKey, number][] = [
    ['dk.imp.report.imported', report.imported],
    ['dk.imp.report.updated', report.updated],
    ['dk.imp.report.replaced', report.replaced],
    ['dk.imp.report.unchanged', report.unchanged],
    ['dk.imp.report.archived', report.archived],
    ['dk.imp.report.kept', report.kept],
    ['dk.imp.report.skipped', report.skipped],
    ['dk.imp.report.problems', report.problems],
    ['dk.imp.report.packages', report.packages],
  ];
  return (
    <section class="panel" aria-labelledby="imp-report-title" data-testid="imp-report">
      <h2 id="imp-report-title" class="h2">
        {t('dk.imp.report.title')}
      </h2>
      {nothing ? <p class="okt">{t('dk.imp.report.nochange')}</p> : null}
      <ul class="dk-imp-report">
        {lines
          .filter(([key, count]) => count > 0 || key === 'dk.imp.report.imported' || key === 'dk.imp.report.unchanged')
          .map(([key, count]) => (
            <li key={key}>{t(key, { n: n(count) })}</li>
          ))}
      </ul>
    </section>
  );
}

/** Board 11, the import wizard: pick the file, review, import, start working. Pure: data and callbacks only. */
export function ImportView(props: ImportViewProps) {
  const i18n = useI18n();
  const { t, lang } = i18n;
  const { step, state, plan } = props;
  const live = state.goLiveAt !== null;
  const n = (value: number): string => new Intl.NumberFormat(numberLocale(lang)).format(value);

  const head = (
    <div class="dk-hero">
      <div class="dk-hero-ic" aria-hidden="true">
        <Icon name="backup" />
      </div>
      <div>
        <h1 class="dk-title">
          {t('dk.imp.title1')}
          <span class="acc">{t('dk.imp.title2')}</span>
        </h1>
        <p class="sub">{t('dk.imp.sub')}</p>
      </div>
    </div>
  );

  if (live) {
    return (
      <div class="stack dk-import">
        {head}
        <StepBar step={4} allDone />
        <section class="panel" aria-labelledby="imp-live-title">
          <h2 id="imp-live-title" class="h2">
            {t('dk.imp.live.since', { date: dayWhen(i18n, lang, props.now, state.goLiveAt ?? props.now) })}
          </h2>
          <p class="sub">{t('dk.imp.live.closed')}</p>
        </section>
        {state.last === null ? null : (
          <>
            <h2 class="dk-h3">{t('dk.imp.live.last')}</h2>
            <Report report={state.last} />
          </>
        )}
      </div>
    );
  }

  const fileCard =
    props.file === null ? null : (
      <div class="dk-imp-file">
        <Icon name="receipt" />
        <div class="grow">
          <b dir="auto" class="dk-ell">
            {props.file.name}
          </b>
          <div class="cap">{t('dk.imp.file.info', { size: megabytes(lang, props.file.size) })}</div>
        </div>
        <button type="button" class="btn sm" disabled={props.busy} onClick={props.onOtherFile}>
          {t('dk.imp.file.other')}
        </button>
      </div>
    );

  let body;
  if (step === 1 || (step === 2 && (plan === null || props.mapping === null))) {
    body = (
      <section class="panel dk-imp-pick" aria-labelledby="imp-pick-title">
        <h2 id="imp-pick-title" class="h2">
          {t('dk.imp.pick.title')}
        </h2>
        <p class="sub">{t('dk.imp.pick.body')}</p>
        <input ref={props.fileInput} type="file" accept=".accdb,.mdb" hidden aria-label={t('dk.imp.pick.label')} data-testid="imp-file" onChange={(e) => { const file = e.currentTarget.files?.[0]; e.currentTarget.value = ''; if (file !== undefined) props.onFile(file); }} />
        <div class="acts">
          <button type="button" class="btn pri" disabled={props.reading} onClick={props.onChooseFile}>
            {t('dk.imp.pick.button')}
          </button>
        </div>
        {props.reading ? (
          <p class="cap" role="status">
            {t('dk.imp.reading')}
          </p>
        ) : null}
        {props.error === null ? null : (
          <p class="errt" role="alert">
            {t(props.error)}
          </p>
        )}
      </section>
    );
  } else if (step === 2 && plan !== null && props.mapping !== null) {
    const blocked = plan.blocker !== null || plan.bundles.length === 0;
    const diff = plan.debt.file === null ? null : plan.debt.plan - plan.debt.file;
    body = (
      <div class="dk-imp-review">
        <section class="stack dk-imp-main" aria-label={t('dk.imp.step2')}>
          {fileCard}
          {plan.blocker === null ? (
            <>
              <ul class="dk-imp-tiles">
                {(
                  [
                    ['dk.imp.tile.members', plan.counts.members],
                    ['dk.imp.tile.subs', plan.counts.subscriptions],
                    ['dk.imp.tile.payments', plan.counts.payments],
                    ['dk.imp.tile.debts', plan.counts.debts],
                  ] as const
                ).map(([key, count]) => (
                  <li key={key} class="dk-imp-tile">
                    <span class="cap">{t(key)}</span>
                    <b class="num">{n(count)}</b>
                  </li>
                ))}
              </ul>
              <div class="dk-tablebox">
                <table class="dk-table imp" aria-label={t('dk.imp.sample.title', { n: plan.sample.length })}>
                  <caption class="sr-only">{t('dk.imp.sample.title', { n: plan.sample.length })}</caption>
                  <thead>
                    <tr>
                      <th scope="col">{t('dk.imp.col.name')}</th>
                      <th scope="col">{t('dk.imp.col.package')}</th>
                      <th scope="col">{t('dk.imp.col.ends')}</th>
                      <th scope="col" class="end">
                        {t('dk.imp.col.remaining')}
                      </th>
                    </tr>
                  </thead>
                  <tbody>
                    {plan.sample.map((row, i) => (
                      <tr key={i}>
                        <th scope="row">
                          <span class="dk-ell" dir="auto" title={row.name}>
                            {row.name}
                          </span>
                        </th>
                        <td>
                          <span class="dk-ell" dir="auto" title={row.packageName ?? undefined}>
                            {row.packageName ?? '—'}
                          </span>
                        </td>
                        <td>{row.endDate === null ? '—' : <bdi dir="ltr">{row.endDate}</bdi>}</td>
                        <td class="end">{row.remaining > 0 ? <b class="debt-n">{formatMoney(lang, row.remaining)}</b> : <span class="dk-quiet">0</span>}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </>
          ) : (
            <p class="errt" role="alert">
              {t(plan.blocker === 'no_members_table' ? 'dk.imp.err.no_members_table' : 'dk.imp.err.no_name_column')}
            </p>
          )}
          <Columns mapping={props.mapping} tables={props.tables} onMapping={props.onMapping} />
        </section>
        <aside class="stack-col dk-imp-side">
          <section class="dk-imp-look" aria-labelledby="imp-look-title">
            <h2 id="imp-look-title" class="dk-h3">
              {t('dk.imp.look.title')}
            </h2>
            {plan.problems.length === 0 ? (
              <p class="cap">{t('dk.imp.look.none')}</p>
            ) : (
              <ul>
                {plan.problems.map((p) => (
                  <li key={p.code} data-problem={p.code}>
                    {t(PROBLEM_KEY[p.code], { n: n(p.count), name: props.oldPackageName })}
                  </li>
                ))}
              </ul>
            )}
          </section>
          <section class="panel" aria-labelledby="imp-debt-title">
            <h2 id="imp-debt-title" class="dk-h3">
              {t('dk.imp.debt.title')}
            </h2>
            <p class="cap">{t('dk.imp.debt.plan', { amount: formatMoney(lang, plan.debt.plan) })}</p>
            {plan.debt.file === null ? (
              <p class="cap">{t('dk.imp.debt.nofile')}</p>
            ) : (
              <>
                <p class="cap">{t('dk.imp.debt.file', { amount: formatMoney(lang, plan.debt.file) })}</p>
                {diff === 0 ? (
                  <p class="okt" role="status" data-testid="imp-debt-ok">
                    {t('dk.imp.debt.match')}
                  </p>
                ) : (
                  <p class="errt" role="status" data-testid="imp-debt-diff">
                    {t('dk.imp.debt.diff', { amount: formatMoney(lang, Math.abs(diff ?? 0)) })}
                  </p>
                )}
              </>
            )}
            <p class="cap">{t('dk.imp.debt.note')}</p>
          </section>
          {props.error === null ? null : (
            <p class="errt" role="alert">
              {t(props.error)}
            </p>
          )}
          <button type="button" class="btn pri dk-imp-go" disabled={props.busy || props.readOnly || blocked} onClick={props.onImport}>
            {t('dk.imp.go')}
          </button>
          <button type="button" class="btn" disabled={props.busy} onClick={props.onBack}>
            {t('dk.imp.back')}
          </button>
          {props.readOnly ? <p class="cap">{t('dk.readOnly')}</p> : null}
        </aside>
      </div>
    );
  } else if (step === 3) {
    const progress = props.progress;
    body = (
      <div class="stack">
        {props.report === null ? (
          <section class="panel" aria-labelledby="imp-run-title">
            <h2 id="imp-run-title" class="h2">
              {t('dk.imp.run.title')}
            </h2>
            {progress === null ? null : (
              <>
                <progress class="bar dk-progress" role="progressbar" aria-label={t('dk.imp.run.label')} max={progress.total} value={progress.done} aria-valuemin={0} aria-valuemax={progress.total} aria-valuenow={progress.done} />
                <p class="cap" role="status">
                  {t('dk.imp.run.progress', { done: progress.done, total: progress.total })}
                </p>
              </>
            )}
            {props.failure === null ? null : (
              <div class="stack" role="alert">
                <p class="errt">{t('dk.imp.run.failed', { done: props.failure.done, total: props.failure.total })}</p>
                <p class="errt">{t(props.failure.key)}</p>
                <div class="acts">
                  <button type="button" class="btn pri" disabled={props.busy || props.readOnly} onClick={props.onImport}>
                    {t('dk.imp.go')}
                  </button>
                  <button type="button" class="btn" onClick={props.onBack}>
                    {t('dk.imp.back')}
                  </button>
                </div>
              </div>
            )}
          </section>
        ) : (
          <>
            <Report report={props.report} />
            <div class="acts">
              <button type="button" class="btn" onClick={props.onAgain}>
                {t('dk.imp.again')}
              </button>
              <button type="button" class="btn pri" onClick={props.onNext}>
                {t('dk.imp.next')}
              </button>
            </div>
          </>
        )}
      </div>
    );
  } else {
    body = (
      <section class="panel" aria-labelledby="imp-live-title">
        <h2 id="imp-live-title" class="h2">
          {t('dk.imp.live.title')}
        </h2>
        <p class="sub">{t('dk.imp.live.body')}</p>
        {props.error === null ? null : (
          <p class="errt" role="alert">
            {t(props.error)}
          </p>
        )}
        <div class="acts">
          <button type="button" class="btn" onClick={props.onAgain}>
            {t('dk.imp.again')}
          </button>
          <button type="button" class="btn pri" disabled={props.busy || props.readOnly} onClick={props.onLive}>
            {t('dk.imp.live.button')}
          </button>
        </div>
        {props.readOnly ? <p class="cap">{t('dk.readOnly')}</p> : null}
      </section>
    );
  }

  return (
    <div class="stack dk-import">
      {head}
      <StepBar step={step} allDone={false} />
      {body}
    </div>
  );
}
