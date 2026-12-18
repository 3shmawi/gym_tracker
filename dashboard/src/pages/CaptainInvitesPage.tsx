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
  onNotNow,
}: {
  readonly invites: readonly MyCaptainInvite[];
  /** The person already runs a gym: "Not now" is offered. */
  readonly hasGym: boolean;
  readonly captainInvites: CaptainInvitesRepository;
  readonly online: boolean;
  /** After an answer went through: the app refreshes its gyms and invites. */
  readonly onAnswered: (invite: MyCaptainInvite, accepted: boolean) => Promise<void> | void;
  readonly onNotNow: () => void;
}) {
  const { t, lang } = useI18n();
  const [busy, setBusy] = useState<string | null>(null);
  const [problems, setProblems] = useState<ReadonlyMap<string, Failure>>(new Map());
  const [declining, setDeclining] = useState<MyCaptainInvite | null>(null);

  const answer = (invite: MyCaptainInvite, accept: boolean) => {
    if (busy) return;
    setBusy(invite.membershipId);
    setProblems((m) => {
      const next = new Map(m);
      next.delete(invite.membershipId);
      return next;
    });
    void captainInvites.answer(invite.membershipId, accept).then(async (result) => {
      if (!result.ok) {
        setBusy(null);
        setProblems((m) => new Map(m).set(invite.membershipId, result.failure));
        return;
      }
      await onAnswered(invite, accept);
      setBusy(null);
    });
  };

  // Only coaching invites waiting: the page speaks of coaching, not of captains.
  const onlyCoach = invites.every((i) => i.kind === 'coach');
  return (
    <section class="stack narrow" data-testid="captain-invites">
      <h1 class="h1">{t(onlyCoach ? 'invites.titleCoach' : 'invites.title')}</h1>
      <p class="sub">{t(onlyCoach ? 'invites.introCoach' : 'invites.intro')}</p>
      <ul class="stack plain-list" aria-label={t('invites.list')}>
        {invites.map((invite) => {
          const problem = problems.get(invite.membershipId);
          const mine = busy === invite.membershipId;
          return (
            <li key={invite.membershipId}>
              <section class="panel" aria-labelledby={`invite-${invite.membershipId}`}>
                <h2 class="h2 plain" id={`invite-${invite.membershipId}`}>{t(invite.kind === 'coach' ? 'invites.cardCoach' : 'invites.card', { gym: invite.gymName })}</h2>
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
                <div class="acts-row">
                  <button type="button" class="btn pri" data-testid="invite-accept" disabled={!online || busy !== null} onClick={() => { answer(invite, true); }}>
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
          <p class="sub">{t(declining.kind === 'coach' ? 'invites.declineBodyCoach' : 'invites.declineBody')}</p>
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
