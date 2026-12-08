import { useEffect, useState } from 'preact/hooks';
import type { Failure } from '../core/failure';
import type { ManagedGym } from '../gyms/gyms';
import type { GymSettingsRepository, ReviewSignInStatus } from '../gyms/settings';
import { useI18n, type MessageKey } from '../i18n';
import { formatDate } from './memberText';
import { ConfirmDialog } from './PlanDialogs';
import { Icon } from './icons';

// App Review sign-in (docs/designs/review_sign_in.md §5): the owner of the
// demo gym makes a new code for the store reviewers, or turns the path off.
// The panel is hidden unless the server says this person may see it. The
// plain code lives only in this component's state, once: it is never logged,
// stored, put in a URL or sent to analytics, and it is dropped when the
// owner leaves the page, closes the box or makes another change.

type Note = { readonly tone: 'ok' | 'err'; readonly key: MessageKey } | null;
type Load = { readonly state: 'loading' } | { readonly state: 'hidden' } | { readonly state: 'ready'; readonly status: ReviewSignInStatus };

const failureKey = (f: Failure): MessageKey => (f.kind === 'forbidden' ? 'set.errForbidden' : f.kind === 'offline' ? 'plan.errOffline' : f.kind === 'session_ended' ? 'fail.session' : 'set.errServer');

export function ReviewSignInPanel({ gym, settings, online }: {
  readonly gym: ManagedGym;
  readonly settings: GymSettingsRepository;
  readonly online: boolean;
}) {
  const { t, lang } = useI18n();
  const [load, setLoad] = useState<Load>({ state: 'loading' });
  const [busy, setBusy] = useState(false);
  const [confirm, setConfirm] = useState<'rotate' | 'disable' | null>(null);
  const [code, setCode] = useState<string | null>(null);
  const [note, setNote] = useState<Note>(null);

  useEffect(() => {
    let alive = true;
    void settings.reviewSignInStatus(gym.id).then((r) => {
      if (!alive) return;
      // Not allowed, or not reachable: the section stays out of the way.
      setLoad(r.ok && r.value ? { state: 'ready', status: r.value } : { state: 'hidden' });
    });
    return () => {
      alive = false;
      setCode(null);
    };
  }, [settings, gym.id]);

  if (load.state !== 'ready') return null;
  const { status } = load;
  const off = !online || busy;

  const rotate = async () => {
    setConfirm(null);
    setCode(null);
    setNote(null);
    setBusy(true);
    const r = await settings.rotateReviewCode(gym.id);
    setBusy(false);
    if (!r.ok) {
      setNote({ tone: 'err', key: failureKey(r.failure) });
      return;
    }
    setCode(r.value);
    setLoad({ state: 'ready', status: { ...status, rotatedAt: new Date(), enabled: true } });
  };

  const disable = async () => {
    setConfirm(null);
    setCode(null);
    setNote(null);
    setBusy(true);
    const r = await settings.disableReviewCode(gym.id);
    setBusy(false);
    if (!r.ok) {
      setNote({ tone: 'err', key: failureKey(r.failure) });
      return;
    }
    setLoad({ state: 'ready', status: { ...status, enabled: false } });
    setNote({ tone: 'ok', key: 'rev.disabled' });
  };

  const copy = async () => {
    if (code === null) return;
    try {
      await navigator.clipboard.writeText(code);
      setNote({ tone: 'ok', key: 'rev.copied' });
    } catch {
      setNote({ tone: 'err', key: 'rev.copyFailed' });
    }
  };

  return (
    <section class="panel" aria-labelledby="s-review">
      <h2 class="h2" id="s-review">{t('rev.title')}</h2>
      <p class="cap">{t('rev.body')}</p>
      <dl class="kv">
        <dt>{t('rev.email')}</dt>
        <dd class="plain-text">{status.email}</dd>
        <dt>{t('rev.rotated')}</dt>
        <dd>{status.enabled ? (status.rotatedAt ? formatDate(lang, status.rotatedAt) : t('rev.never')) : t('rev.off')}</dd>
      </dl>
      {code !== null ? (
        <div class="field">
          <label for="review-code">{t('rev.codeLabel')}</label>
          <input id="review-code" class="in" readOnly dir="ltr" value={code} autoComplete="off" onFocus={(e) => { e.currentTarget.select(); }} />
          <span class="hint">{t('rev.once')}</span>
          <div class="acts-row">
            <button type="button" class="btn" onClick={() => void copy()}>{t('rev.copy')}</button>
            <button type="button" class="btn" onClick={() => { setCode(null); setNote(null); }}>{t('rev.hide')}</button>
          </div>
        </div>
      ) : null}
      <div class="acts-row">
        <button type="button" class="btn pri" disabled={off} onClick={() => { setConfirm('rotate'); }}>{busy ? t('rev.working') : t('rev.newCode')}</button>
        {status.enabled ? <button type="button" class="btn danger" disabled={off} onClick={() => { setConfirm('disable'); }}>{t('rev.turnOff')}</button> : null}
      </div>
      {note ? (
        <div class={`banner ${note.tone === 'ok' ? 'ok' : 'err'}`} role={note.tone === 'err' ? 'alert' : 'status'}>
          <Icon name={note.tone === 'ok' ? 'check' : 'alert'} />
          <span>{t(note.key)}</span>
        </div>
      ) : null}
      {confirm === 'rotate' ? <ConfirmDialog title={t('rev.rotateTitle')} body={t('rev.rotateBody')} action={t('rev.newCode')} onConfirm={() => void rotate()} onClose={() => { setConfirm(null); }} /> : null}
      {confirm === 'disable' ? <ConfirmDialog title={t('rev.disableTitle')} body={t('rev.disableBody')} action={t('rev.turnOff')} onConfirm={() => void disable()} onClose={() => { setConfirm(null); }} /> : null}
    </section>
  );
}
