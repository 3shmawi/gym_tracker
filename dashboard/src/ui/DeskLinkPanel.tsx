import { useEffect, useState } from 'preact/hooks';
import { useI18n } from '../i18n';
import type { ManagedGym } from '../gyms/gyms';
import type { Member, MembersRepository } from '../members/members';
import { Dialog } from './Dialog';
import { Icon } from './icons';
import { failureText, formatDate } from './memberText';

type Link = { readonly customerId: string; readonly linkedAt: Date };

/**
 * "Linked to the gym desk card" (docs/designs/gym_desk.md §6.14): shown to the
 * owner when the member's Azm account is tied to a customer of the front desk,
 * with the way to end the link. Nothing is shown when there is no link.
 */
export function DeskLinkPanel({ gym, member, members, online }: { readonly gym: ManagedGym; readonly member: Member; readonly members: MembersRepository; readonly online: boolean }) {
  const { t, lang } = useI18n();
  const [link, setLink] = useState<Link | null>(null);
  const [confirm, setConfirm] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [done, setDone] = useState(false);

  useEffect(() => {
    let live = true;
    void members.deskLink(member.id).then((result) => {
      if (live && result.ok) setLink(result.value);
    });
    return () => {
      live = false;
    };
  }, [members, member.id]);

  const unlink = async () => {
    if (!link || busy) return;
    setBusy(true);
    setError(null);
    const result = await members.unlinkDeskCard(gym.id, link.customerId);
    setBusy(false);
    if (!result.ok) {
      setError(failureText(t, result.failure, member.name));
      return;
    }
    setConfirm(false);
    setLink(null);
    setDone(true);
  };

  if (!link && !done) return null;
  return (
    <section class="panel" aria-labelledby="s-desklink" data-testid="desk-link">
      <h2 class="h2" id="s-desklink">{t('member.deskLink.title')}</h2>
      {link ? (
        <>
          <p class="sub">{t('member.deskLink.body', { date: formatDate(lang, link.linkedAt) })}</p>
          <button type="button" class="btn self-start" data-testid="desk-unlink" disabled={!online || busy} onClick={() => { setError(null); setConfirm(true); }}>
            {t('member.deskLink.unlink')}
          </button>
        </>
      ) : (
        <div class="banner ok" role="status">
          <Icon name="check" />
          {t('member.deskLink.done')}
        </div>
      )}
      {confirm ? (
        <Dialog titleId="desklink-title" onClose={() => { if (!busy) setConfirm(false); }}>
          <h2 class="h2" id="desklink-title">{t('member.deskLink.confirmTitle', { name: member.name })}</h2>
          <p class="sub">{t('member.deskLink.confirmBody')}</p>
          {error ? <div class="banner err" role="alert"><Icon name="alert" />{error}</div> : null}
          <div class="acts">
            <button type="button" class="btn" disabled={busy} onClick={() => { setConfirm(false); }}>{t('member.cancel')}</button>
            <button type="button" class="btn danger" data-testid="desk-unlink-confirm" disabled={busy || !online} onClick={() => void unlink()}>{t('member.deskLink.unlink')}</button>
          </div>
        </Dialog>
      ) : null}
    </section>
  );
}
