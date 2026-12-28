// The whole audit log, newest first, 50 entries at a time, with the state of its
// chain (docs/features/owner_console.md).
import { useEffect, useLayoutEffect, useRef, useState } from 'preact/hooks';
import { call } from '../core/api.ts';
import type { AuditChain, AuditRow } from '../core/shapes.ts';
import { errorText, fill, logAction, logResult, useI18n, type ErrorKind } from '../i18n/index.ts';
import { Icon } from '../ui/icons.tsx';
import { Banner, Button, ErrorText, useAlive } from '../ui/parts.tsx';
import { Shell, type ShellProps } from '../ui/shell.tsx';

interface Log {
  readonly rows: readonly AuditRow[];
  readonly more: boolean;
  /** From the newest page. */
  readonly chain: AuditChain | null;
}

export function Audit({ onGone, ...shell }: ShellProps & { onGone: (error: 'no_session' | 'not_found') => void }) {
  const { t } = useI18n();
  const [problems, setProblems] = useState(false);
  const [data, setData] = useState<Log | null>(null);
  const [error, setError] = useState<ErrorKind | null>(null);
  const [loading, setLoading] = useState(false);
  const [older, setOlder] = useState<{ busy: boolean; error: ErrorKind | null; added: number | null }>({ busy: false, error: null, added: null });
  const alive = useAlive();
  /** Changes with every load of the newest page: an answer from before is ignored. */
  const generation = useRef(0);
  /** Where the focus goes after "older", whose button was disabled meanwhile. */
  const focus = useRef<'button' | number | null>(null);
  const card = useRef<HTMLElement>(null);

  async function load(only: boolean) {
    const mine = ++generation.current;
    setLoading(true);
    setOlder({ busy: false, error: null, added: null });
    const answer = await call('audit', { before: null, problems: only });
    if (!alive() || mine !== generation.current) return;
    setLoading(false);
    if (answer.ok) {
      setData(answer.data);
      setError(null);
    } else if (answer.error === 'no_session' || answer.error === 'not_found') onGone(answer.error);
    else if (answer.error !== 'stale') setError(answer.error);
  }

  async function loadOlder() {
    const last = data?.rows.at(-1);
    if (!last) return;
    const mine = generation.current;
    setOlder({ busy: true, error: null, added: null });
    const answer = await call('audit', { before: last.id, problems });
    if (!alive() || mine !== generation.current) return;
    if (answer.ok) {
      const { rows, more } = answer.data;
      focus.current = more ? 'button' : (rows[0]?.id ?? null);
      setData((now) => now && { ...now, rows: [...now.rows, ...rows], more });
      setOlder({ busy: false, error: null, added: rows.length });
    } else if (answer.error === 'no_session' || answer.error === 'not_found') onGone(answer.error);
    else {
      focus.current = 'button';
      setOlder({ busy: false, error: answer.error === 'stale' ? null : answer.error, added: null });
    }
  }

  useEffect(() => {
    void load(false);
  }, []);

  useLayoutEffect(() => {
    const to = focus.current;
    if (to === null || older.busy) return;
    focus.current = null;
    // Only if the focus is still where the disabled button left it.
    if (document.activeElement && document.activeElement !== document.body) return;
    card.current?.querySelector<HTMLElement>(to === 'button' ? '[data-testid="older"]' : `[data-row="${String(to)}"]`)?.focus();
  }, [older]);

  function filter(only: boolean) {
    if (only === problems) return;
    setProblems(only);
    setData(null);
    setError(null);
    void load(only);
  }

  const chain = data?.chain;
  return (
    <Shell {...shell} tab="audit" busy={loading} onStay={() => void load(problems)} title={t.auditTitle} sub={t.auditSub}>
      <div class="chips" role="group" aria-label={t.filterLabel}>
        {([false, true] as const).map((only) => (
          <button
            key={String(only)}
            type="button"
            class="chip"
            aria-pressed={problems === only}
            data-testid={only ? 'filter-problems' : 'filter-all'}
            onClick={() => { filter(only); }}
          >
            {only ? t.filterProblems : t.filterAll}
          </button>
        ))}
      </div>
      <ErrorText text={error && errorText(t, error, 'action')} />
      {error && (
        <div>
          <Button onClick={() => void load(problems)} busy={loading} testid="retry">
            {t.retry}
          </Button>
        </div>
      )}
      {chain && chain.brokenAt !== null && (
        <Banner tone="danger" icon="alert" title={t.brokenTitle} testid="chain-broken">
          {fill(t.brokenBody, { n: chain.brokenAt })}
        </Banner>
      )}
      {data ? (
        <section class="card audit" ref={card}>
          {data.rows.length === 0 ? (
            <p class="cap" data-testid="audit-empty">
              {problems ? t.auditNoProblems : t.logEmpty}
            </p>
          ) : (
            <Entries rows={data.rows} />
          )}
          <p class="notice" role="status" data-testid="older-added">
            {older.added === null ? '' : fill(t.olderAdded, { n: older.added })}
          </p>
          <ErrorText text={older.error && errorText(t, older.error, 'action')} />
          {data.more && (
            <Button full busy={older.busy} onClick={() => void loadOlder()} testid="older">
              {older.error ? t.retry : t.older}
            </Button>
          )}
        </section>
      ) : (
        !error && (
          <div class="card skeleton" role="status" aria-label={t.loading} data-testid="loading">
            <span />
            <span />
            <span />
            <span />
          </div>
        )
      )}
      {chain && <Chain chain={chain} />}
    </Shell>
  );
}

// The roles are written out because the narrow layout changes `display`, which
// makes some browsers forget that this is a table.
function Entries({ rows }: { rows: readonly AuditRow[] }) {
  const { t, date } = useI18n();
  const cell = (label: string, value: string | null) => (
    <td role="cell" class={value === null ? 'none' : undefined}>
      <span class="cell-label" aria-hidden="true">
        {label}
      </span>
      <span class="cell-value">{value === null ? '—' : <bdi>{value}</bdi>}</span>
    </td>
  );
  return (
    <table class="audit-table" role="table" aria-label={t.auditTitle} data-testid="audit">
      <thead role="rowgroup">
        <tr role="row">
          {[t.colWhat, t.colGym, t.colWhy, t.colPasskey, t.colWhen].map((name) => (
            <th key={name} role="columnheader" scope="col">
              {name}
            </th>
          ))}
        </tr>
      </thead>
      <tbody role="rowgroup">
        {rows.map((row) => {
          const what = logAction(t, row.action);
          const result = logResult(t, row.result);
          return (
            <tr key={row.id} role="row" tabIndex={-1} data-row={row.id}>
              <td role="cell">
                <span class="cell-label" aria-hidden="true">
                  {t.colWhat}
                </span>
                <span class="cell-value what">
                  <span class="strong">{what.text}</span>
                  {!what.known && <bdi dir="ltr" class="raw">{row.action}</bdi>}
                  {row.about !== null && <bdi>{row.about}</bdi>}
                  {row.result !== 'ok' && (
                    <span class="tag tone-danger">
                      {result.text}
                      {!result.known && <bdi dir="ltr">{row.result}</bdi>}
                    </span>
                  )}
                </span>
              </td>
              {cell(t.colGym, row.gym)}
              {cell(t.colWhy, row.reason)}
              {cell(t.colPasskey, row.passkey)}
              {cell(t.colWhen, date(row.at))}
            </tr>
          );
        })}
      </tbody>
    </table>
  );
}

/** Whether the chain is whole, and its end, written as in the daily email. */
function Chain({ chain }: { chain: AuditChain }) {
  const { t } = useI18n();
  return (
    <section class="card" data-testid="chain">
      {chain.brokenAt === null && (
        <>
          <div>
            <span class="tag tone-ok">
              <Icon name="check" />
              {t.chainOk}
            </span>
          </div>
          <p class="cap">{t.chainBody}</p>
        </>
      )}
      {chain.lastId !== null && chain.lastHash !== null && (
        <>
          <p class="hash" dir="ltr" data-testid="chain-end">
            <span>last_id: {chain.lastId}</span>
            <span>last_hash: {chain.lastHash}</span>
          </p>
          <p class="cap">{t.chainCompare}</p>
        </>
      )}
    </section>
  );
}
