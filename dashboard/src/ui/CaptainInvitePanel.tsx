import { useEffect, useState } from 'preact/hooks';
import type { Failure } from '../core/failure';
import type { ManagedGym } from '../gyms/gyms';
import { useI18n } from '../i18n';
import type { CaptainInvite, CaptainInvitesRepository } from '../members/captainInvites';
import type { Member } from '../members/members';
import { Dialog } from './Dialog';
import { Icon } from './icons';
import { failureText, formatDate } from './memberText';

type Load = { readonly state: 'loading' } | { readonly state: 'failed'; readonly failure: Failure } | { readonly state: 'ready'; readonly invite: CaptainInvite | null };

/**
 * Owner, on a pending captain's page (migration 0029): the invite (email, sent,
 * expiry) with Copy message, Resend and Revoke. A captain added with a code
 * before the migration has no email: they can only be revoked.
 */
export function CaptainInvitePanel({
  gym,
  member,
  captainInvites,
  online,
  onRevoked,
}: {
  readonly gym: ManagedGym;
  readonly member: Member;
  readonly captainInvites: CaptainInvitesRepository;
  readonly online: boolean;
  /** Called after a revoke, to leave the page. */
  readonly onRevoked: () => void;
}) {
  const { t, lang } = useI18n();
  const [load, setLoad] = useState<Load>({ state: 'loading' });
  const [tick, setTick] = useState(0);
  const [busy, setBusy] = useState(false);
  const [confirm, setConfirm] = useState(false);
  const [notice, setNotice] = useState<{ tone: 'ok' | 'err'; text: string } | null>(null);

  useEffect(() => {
    let alive = true;
    setLoad({ state: 'loading' });
    void captainInvites.list(gym.id).then((result) => {
      if (!alive) return;
      if (!result.ok) setLoad({ state: 'failed', failure: result.failure });
      else setLoad({ state: 'ready', invite: result.value?.find((i) => i.membershipId === member.id) ?? null });
    });
    return () => {
      alive = false;
    };
  }, [captainInvites, gym.id, member.id, tick]);

  const invite = load.state === 'ready' ? load.invite : null;
  const expired = invite !== null && invite.expiresAt.getTime() <= Date.now();

  const copy = async () => {
    if (!invite) return;
    const message = t('captainInvite.message', { gym: gym.name, url: window.location.origin, email: invite.email });
    try {
      await navigator.clipboard.writeText(message);
      setNotice({ tone: 'ok', text: t('captainInvite.copied') });
    } catch {
      setNotice({ tone: 'err', text: t('captainInvite.copyFailed') });
    }
  };

  const resend = () => {
    if (!invite || busy) return;
    setBusy(true);
    setNotice(null);
    void captainInvites.resend(member.id).then((result) => {
      setBusy(false);
      if (!result.ok) {
        setNotice({ tone: 'err', text: failureText(t, result.failure, member.name) });
        return;
      }
      setLoad({ state: 'ready', invite: { ...invite, sentAt: new Date(), expiresAt: result.value } });
      setNotice({ tone: 'ok', text: t('captainInvite.resent', { date: formatDate(lang, result.value) }) });
    });
  };

  const revoke = () => {
    setConfirm(false);
    if (busy) return;
    setBusy(true);
    setNotice(null);
    void captainInvites.revoke(member.id).then((result) => {
      setBusy(false);
      if (!result.ok) {
        setNotice({ tone: 'err', text: failureText(t, result.failure, member.name) });
        return;
      }
      onRevoked();
    });
  };

  return (
    <section class="panel" aria-labelledby="s-invite" data-testid="captain-invite">
      <h2 class="h2" id="s-invite">{t('captainInvite.title')}</h2>
      {load.state === 'loading' ? <span class="cap">{t('state.loading')}</span> : null}
      {load.state === 'failed' ? (
        <div class="banner err" role="alert">
          <Icon name="alert" />
          <span>{failureText(t, load.failure, member.name)}</span>
          <button type="button" class="btn sm" onClick={() => { setTick((n) => n + 1); }}>{t('state.retry')}</button>
        </div>
      ) : null}
      {load.state === 'ready' && invite ? (
        <div class="stack-xs">
          <span class="cap">{t('captainInvite.email')}</span>
          <b class="plain">{invite.email}</b>
          <span class="cap">{t('captainInvite.sent', { date: formatDate(lang, invite.sentAt) })}</span>
          {expired ? <span class="badge err self-start">{t('captainInvite.expired')}</span> : <span class="cap">{t('captainInvite.expires', { date: formatDate(lang, invite.expiresAt) })}</span>}
        </div>
      ) : null}
      {load.state === 'ready' && !invite ? (
        <>
          <p class="sub"><b>{t('captainInvite.noEmail')}</b></p>
          <p class="sub">{t('captainInvite.noEmailBody')}</p>
        </>
      ) : null}
      <div class="live" role={notice?.tone === 'err' ? 'alert' : 'status'}>
        {notice ? (
          <div class={`banner ${notice.tone === 'ok' ? 'ok' : 'err'}`}>
            <Icon name={notice.tone === 'ok' ? 'check' : 'alert'} />
            {notice.text}
          </div>
        ) : null}
      </div>
      {load.state === 'ready' ? (
        <div class="acts-row">
          {invite ? <button type="button" class="btn" onClick={() => void copy()}>{t('captainInvite.copy')}</button> : null}
          {invite ? (
            <button type="button" class="btn" disabled={!online || busy} onClick={resend}>{t('captainInvite.resend')}</button>
          ) : null}
          <button type="button" class="btn danger" disabled={!online || busy} onClick={() => { setConfirm(true); }}>{t('captainInvite.revoke')}</button>
        </div>
      ) : null}
      {confirm ? (
        <Dialog titleId="revoke-invite-title" onClose={() => { setConfirm(false); }}>
          <h2 class="h2 plain" id="revoke-invite-title">{t('captainInvite.revokeTitle', { name: member.name })}</h2>
          <p class="sub">{t('captainInvite.revokeBody')}</p>
          <div class="acts">
            <button type="button" class="btn" onClick={() => { setConfirm(false); }}>{t('member.cancel')}</button>
            <button type="button" class="btn danger" onClick={revoke}>{t('captainInvite.revoke')}</button>
          </div>
        </Dialog>
      ) : null}
    </section>
  );
}
