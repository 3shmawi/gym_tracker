import { useState } from 'preact/hooks';
import type { Failure } from '../core/failure';
import { useI18n } from '../i18n';
import type { CaptainInvitesRepository, MyCaptainInvite } from '../members/captainInvites';
import { Dialog } from '../ui/Dialog';
import { Icon } from '../ui/icons';
import { failureText, formatDate } from '../ui/memberText';

/**
 * "{gym} added you as a captain: Accept / Decline" (migration 0030). Shown
 * after sign-in while the person has invites waiting. The server decides who
 * the invite is for (the confirmed email of this session); this page only asks.
 */
export function CaptainInvitesPage({
  invites,
  hasGym,
  captainInvites,
  online,
  onAnswered,
  onStale,
  onNotNow,
}: {
  readonly invites: readonly MyCaptainInvite[];
  /** The person already runs a gym: "Not now" is offered. */
  readonly hasGym: boolean;
  readonly captainInvites: CaptainInvitesRepository;
  readonly online: boolean;
  /** After an answer went through: the app refreshes its gyms and invites. */
  readonly onAnswered: (invite: MyCaptainInvite, accepted: boolean) => Promise<void> | void;
  /** The terms changed under the person: the app reads the invites again. */
  readonly onStale: () => Promise<void> | void;
  readonly onNotNow: () => void;
}) {
  const { t, lang } = useI18n();
  const [busy, setBusy] = useState<string | null>(null);
  const [problems, setProblems] = useState<ReadonlyMap<string, Failure>>(new Map());
  const [declining, setDeclining] = useState<MyCaptainInvite | null>(null);
  // Ticked boxes, by invite and terms version: a new version starts unticked.
  const [ticked, setTicked] = useState<ReadonlySet<string>>(new Set());
  const box = (invite: MyCaptainInvite, which: 'terms' | 'deletion') => `${invite.membershipId}:${invite.terms ?? ''}:${which}`;
  const agreed = (invite: MyCaptainInvite) => invite.terms === null || (ticked.has(box(invite, 'terms')) && ticked.has(box(invite, 'deletion')));
  const tick = (key: string, on: boolean) => {
    setTicked((now) => {
      const next = new Set(now);
      if (on) next.add(key);
      else next.delete(key);
      return next;
    });
  };

  const answer = (invite: MyCaptainInvite, accept: boolean) => {
    if (busy) return;
    setBusy(invite.membershipId);
    setProblems((m) => {
      const next = new Map(m);
      next.delete(invite.membershipId);
      return next;
    });
    const sent = accept && invite.terms !== null ? captainInvites.answer(invite.membershipId, true, invite.terms) : captainInvites.answer(invite.membershipId, accept);
    void sent.then(async (result) => {
      if (!result.ok) {
        if (result.failure.reason === 'terms_changed' || result.failure.reason === 'terms_required') {
          setTicked(new Set());
          await onStale();
        }
        setBusy(null);
        setProblems((m) => new Map(m).set(invite.membershipId, result.failure));
        return;
      }
      await onAnswered(invite, accept);
      setBusy(null);
    });
  };

  // The page speaks of what is waiting: coaching, a gym to run, or captains.
  const all = (kind: MyCaptainInvite['kind']) => invites.every((i) => i.kind === kind);
  const heading = all('coach')
    ? (['invites.titleCoach', 'invites.introCoach'] as const)
    : all('owner')
      ? (['invites.titleOwner', 'invites.introOwner'] as const)
      : invites.some((i) => i.kind === 'owner')
        ? (['invites.titleMixed', 'invites.introOwner'] as const)
        : (['invites.title', 'invites.intro'] as const);
  const card = { captain: 'invites.card', coach: 'invites.cardCoach', owner: 'invites.cardOwner' } as const;
  const declineBody = { captain: 'invites.declineBody', coach: 'invites.declineBodyCoach', owner: 'invites.declineBodyOwner' } as const;
  return (
    <section class="stack narrow" data-testid="captain-invites">
      <h1 class="h1">{t(heading[0])}</h1>
      <p class="sub">{t(heading[1])}</p>
      <ul class="stack plain-list" aria-label={t('invites.list')}>
        {invites.map((invite) => {
          const problem = problems.get(invite.membershipId);
          const mine = busy === invite.membershipId;
          return (
            <li key={invite.membershipId}>
              <section class="panel" aria-labelledby={`invite-${invite.membershipId}`}>
                <h2 class="h2 plain" id={`invite-${invite.membershipId}`}>{t(card[invite.kind], { gym: invite.gymName })}</h2>
                {invite.inviterName ? <p class="sub plain-text">{t('invites.by', { name: invite.inviterName })}</p> : null}
                <span class="cap">{t('invites.answerBy', { date: formatDate(lang, invite.expiresAt) })}</span>
                <div class="live" role="alert">
                  {problem ? (
                    <div class="banner err">
                      <Icon name="alert" />
                      {failureText(t, problem)}
                    </div>
                  ) : null}
                </div>
                {invite.terms !== null ? (
                  <>
                    <label class="chk">
                      <input type="checkbox" data-testid="invite-terms" checked={ticked.has(box(invite, 'terms'))} disabled={busy !== null} onChange={(event) => { tick(box(invite, 'terms'), event.currentTarget.checked); }} />
                      <span>{t(invite.kind === 'coach' ? 'invites.termsCoach' : 'invites.termsGym')}</span>
                    </label>
                    <label class="chk">
                      <input type="checkbox" data-testid="invite-deletion" checked={ticked.has(box(invite, 'deletion'))} disabled={busy !== null} onChange={(event) => { tick(box(invite, 'deletion'), event.currentTarget.checked); }} />
                      <span>{t('invites.deletion')}</span>
                    </label>
                    <div class="acts-row">
                      <a class="btn ghost" href="https://azmm.pages.dev/gym-terms.html" target="_blank" rel="noopener">{t('invites.termsLink')}</a>
                      <a class="btn ghost" href="https://azmm.pages.dev/privacy.html" target="_blank" rel="noopener">{t('invites.privacyLink')}</a>
                    </div>
                  </>
                ) : null}
                <div class="acts-row">
                  <button type="button" class="btn pri" data-testid="invite-accept" disabled={!online || busy !== null || !agreed(invite)} onClick={() => { answer(invite, true); }}>
                    {mine ? t('invites.accepting') : t('invites.accept')}
                  </button>
                  <button type="button" class="btn" data-testid="invite-decline" disabled={!online || busy !== null} onClick={() => { setDeclining(invite); }}>
                    {t('invites.decline')}
                  </button>
                </div>
              </section>
            </li>
          );
        })}
      </ul>
      {hasGym ? (
        <div class="acts-row">
          <button type="button" class="btn ghost" onClick={onNotNow}>{t('invites.notNow')}</button>
        </div>
      ) : null}
      {declining ? (
        <Dialog titleId="decline-invite-title" onClose={() => { setDeclining(null); }}>
          <h2 class="h2 plain" id="decline-invite-title">{t('invites.declineTitle', { gym: declining.gymName })}</h2>
          <p class="sub">{t(declineBody[declining.kind])}</p>
          <div class="acts">
            <button type="button" class="btn" onClick={() => { setDeclining(null); }}>{t('member.cancel')}</button>
            <button
              type="button"
              class="btn danger"
              onClick={() => {
                const invite = declining;
                setDeclining(null);
                answer(invite, false);
              }}
            >
              {t('invites.decline')}
            </button>
          </div>
        </Dialog>
      ) : null}
    </section>
  );
}
