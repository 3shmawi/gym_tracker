import { useEffect, useState } from 'preact/hooks';
import { call } from '../core/api.ts';
import { atTotalLimit, minutesSeconds, WARN_MS } from '../core/clock.ts';
import { endSession, sessionTimes } from '../core/session.ts';
import type { Passkey, SecurityData } from '../core/shapes.ts';
import { errorText, fill, logAction, logResult, useI18n, type ErrorKind } from '../i18n/index.ts';
import { Brand, ToggleButtons, type Toggles } from '../ui/frame.tsx';
import { Icon } from '../ui/icons.tsx';
import { Banner, Button, ErrorText, Item, Title, useAlive } from '../ui/parts.tsx';
import { ActionDialog, type Action } from './ActionDialog.tsx';
import type { ComponentChildren } from 'preact';

export function Security({ toggles, banner, left, onSignedOut, onGone }: {
  toggles: Toggles;
  banner: ComponentChildren;
  /** Milliseconds until the session ends. */
  left: number;
  onSignedOut: () => void;
  onGone: (error: 'no_session' | 'not_found') => void;
}) {
  const { t, date } = useI18n();
  const [data, setData] = useState<SecurityData | null>(null);
  const [error, setError] = useState<ErrorKind | null>(null);
  const [loading, setLoading] = useState(false);
  const [action, setAction] = useState<Action | null>(null);
  const [done, setDone] = useState<'added' | 'revoked' | null>(null);
  const alive = useAlive();

  async function load() {
    setLoading(true);
    const answer = await call('security', {});
    if (!alive()) return;
    setLoading(false);
    if (answer.ok) {
      setData(answer.data);
      setError(null);
    } else if (answer.error === 'no_session' || answer.error === 'not_found') onGone(answer.error);
    else if (answer.error !== 'stale') setError(answer.error);
  }

  useEffect(() => {
    void load();
  }, []);

  function signOut() {
    // The request leaves with the token; the page forgets it at once.
    void call('sign_out', {});
    endSession();
    onSignedOut();
  }

  function finished(what: Action) {
    setAction(null);
    if (what.kind === 'sign_out_everywhere' || (what.kind === 'revoke' && what.passkey.current)) {
      endSession();
      onSignedOut(); return;
    }
    setDone(what.kind === 'add' ? 'added' : 'revoked');
    void load();
  }

  const warn = left <= WARN_MS;
  return (
    <div class="screen">
      <header class="header">
        <Brand />
        <div class="header-tools">
          <span class="ends">
            <Icon name="lock" />
            <span>{t.endsIn}</span>
            <bdi dir="ltr" class="num" data-testid="ends-in">
              {minutesSeconds(left)}
            </bdi>
          </span>
          <ToggleButtons {...toggles} />
          <button type="button" class="btn sign-out" onClick={signOut} aria-label={t.signOut} data-testid="sign-out">
            <Icon name="out" />
            <span class="btn-text">{t.signOut}</span>
          </button>
        </div>
      </header>
      {banner}
      <main class="page" aria-busy={loading}>
        <div>
          <Title>{t.securityTitle}</Title>
          <p class="sub">{t.securitySub}</p>
        </div>
        {warn && (
          <Banner
            tone="warn"
            icon="clock"
            title={t.warnTitle}
            testid="session-warning"
            action={
              atTotalLimit(sessionTimes()) ? undefined : (
                <Button onClick={() => void load()} busy={loading} testid="stay">
                  {t.stay}
                </Button>
              )
            }
          >
            {atTotalLimit(sessionTimes()) ? t.warnTotalBody : t.warnBody}
          </Banner>
        )}
        <p class="notice" role="status">
          {done === 'added' ? t.added : done === 'revoked' ? t.revoked : ''}
        </p>
        <ErrorText text={error && errorText(t, error, 'action')} />
        {error && (
          <div>
            <Button onClick={() => void load()} busy={loading} testid="retry">
              {t.retry}
            </Button>
          </div>
        )}
        {data ? (
          <Content data={data} date={date} onAction={setAction} />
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
      </main>
      {action && <ActionDialog action={action} onDone={() => { finished(action); }} onClose={() => { setAction(null); }} onGone={onGone} onStale={() => void load()} />}
    </div>
  );
}

function Content({ data, date, onAction }: { data: SecurityData; date: (iso: string) => string; onAction: (action: Action) => void }) {
  const { t } = useI18n();
  const atMinimum = data.passkeys.length <= 2;
  const blockedBy = data.blocked ? 'blocked-reason' : undefined;
  const when = (iso: string) => <bdi>{date(iso)}</bdi>;
  const passkeyFacts = (k: Passkey) => (
    <>
      <span>{k.synced ? t.synced : t.deviceOnly}</span>
      <span>
        {t.created} {when(k.createdAt)}
      </span>
      <span>
        {k.lastUsedAt ? (
          <>
            {t.lastUsed} {when(k.lastUsedAt)}
          </>
        ) : (
          t.never
        )}
      </span>
    </>
  );
  return (
    <>
      {data.alertsFailing > 0 && (
        <Banner tone="danger" icon="alert" title={t.alertsTitle} testid="alerts-failing">
          {fill(t.alertsBody, { n: data.alertsFailing })}
        </Banner>
      )}
      {data.blocked && (
        <Banner tone="warn" icon="lock" title={t.blockedTitle} testid="blocked">
          {data.blockedUntil ? (
            <>
              {t.blockedUntil} {when(data.blockedUntil)}.
            </>
          ) : (
            t.blockedOpen
          )}{' '}
          <span id="blocked-reason">{t.blockedReason}</span>
        </Banner>
      )}
      <div class="grid">
        <section class="card">
          <div class="card-head">
            <h2>{t.passkeys}</h2>
            <span class="tag tone-ok">
              <Icon name="check" />
              {fill(t.active, { n: data.passkeys.length })}
            </span>
          </div>
          <ul class="list">
            {data.passkeys.map((k) => (
              <Item
                key={k.id}
                tone="info"
                icon={k.synced ? 'phone' : 'key'}
                title={
                  <>
                    <bdi>{k.label}</bdi>
                    {k.current && <span class="tag tone-ok">{t.thisSession}</span>}
                  </>
                }
                action={
                  <Button
                    kind="danger"
                    label={fill(t.revokeName, { label: k.label })}
                    disabled={atMinimum || data.blocked}
                    describedBy={data.blocked ? blockedBy : atMinimum ? 'two-remain' : undefined}
                    onClick={() => { onAction({ kind: 'revoke', passkey: k }); }}
                    testid="revoke"
                  >
                    {t.revoke}
                  </Button>
                }
              >
                <span class="facts">{passkeyFacts(k)}</span>
              </Item>
            ))}
          </ul>
          <Button full icon="plus" disabled={data.blocked} describedBy={blockedBy} onClick={() => { onAction({ kind: 'add' }); }} testid="add">
            {t.addPasskey}
          </Button>
          <p class="cap" id="two-remain">
            {t.twoRemain}
          </p>
        </section>
        <section class="card">
          <div class="card-head">
            <h2>{t.sessions}</h2>
          </div>
          <ul class="list">
            {data.sessions.map((s) => (
              <Item key={`${s.createdAt} ${s.passkey}`} tone={s.current ? 'ok' : 'info'} icon={s.current ? 'monitor' : 'phone'} title={s.current ? t.thisDevice : <bdi>{s.passkey}</bdi>}>
                <span class="facts">
                  {s.current && <span>{t.idleRule}</span>}
                  <span>
                    {t.started} {when(s.createdAt)}
                  </span>
                  {!s.current && (
                    <span>
                      {t.lastSeen} {when(s.lastSeenAt)}
                    </span>
                  )}
                </span>
              </Item>
            ))}
          </ul>
          <Button kind="danger" full icon="out" disabled={data.blocked} describedBy={blockedBy} onClick={() => { onAction({ kind: 'sign_out_everywhere' }); }} testid="sign-out-all">
            {t.signOutAll}
          </Button>
        </section>
      </div>
      <section class="card">
        <h2>{t.logTitle}</h2>
        {data.log.length === 0 ? (
          <p class="cap">{t.logEmpty}</p>
        ) : (
          <ul class="list" data-testid="log">
            {data.log.map((row) => {
              const what = logAction(t, row.action);
              const result = logResult(t, row.result);
              return (
                <li class="log-row" key={row.id}>
                  <span class="log-what">
                    <span class="strong">{what.text}</span>
                    {!what.known && <bdi dir="ltr" class="raw">{row.action}</bdi>}
                  </span>
                  <span class={`tag tone-${row.result === 'ok' ? 'ok' : 'danger'}`}>
                    {result.text}
                    {!result.known && <bdi dir="ltr">{row.result}</bdi>}
                  </span>
                  <span class="cap">{when(row.at)}</span>
                </li>
              );
            })}
          </ul>
        )}
      </section>
      <section class="card">
        <h2>{t.lostTitle}</h2>
        <p class="cap">{t.lostBody}</p>
      </section>
    </>
  );
}
