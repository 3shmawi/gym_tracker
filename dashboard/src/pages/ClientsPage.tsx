import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import { useAutoRefresh } from '../desk-owner/useAutoRefresh';
import { openLink } from '../desk-owner/followupLink';
import { ClientsView, type Load, type Notice, type ShownLink } from '../coaching/ClientsView';
import type { CoachClient, CoachingRepository, JoinRequest, LinkStatus } from '../coaching/coaching';
import { coachingErrorText, coachingFailureText } from '../coaching/coachingText';
import type { FeesRepository } from '../coaching/fees';
import type { MessagesRepository } from '../coaching/messages';
import { useFeesSummary } from '../coaching/useFeesSummary';
import { useThreadSummary } from '../coaching/useThreadSummary';
import { shareWaLink } from '../coaching/waLink';
import { useOnline } from '../core/online';
import type { ManagedGym } from '../gyms/gyms';
import { useI18n } from '../i18n';
import { joinUrl } from '../invites/qr';
import { drawChecked, logoFor } from '../ui/qrCards';
import { useLeaveWarning } from './useMembersList';

/**
 * A coach's Clients page (migration 0054, docs/designs/online_coaching.md §6.1): join requests to
 * accept or decline, the invite link, and the clients. Thin: it loads, asks and hands data to the view.
 * The link's code is held only here, in memory, and shown once.
 */
export function ClientsPage({ gym, coaching, messages, fees, loadLogo }: { readonly gym: ManagedGym; readonly coaching: CoachingRepository; readonly messages?: MessagesRepository | undefined; readonly fees?: FeesRepository | undefined; readonly loadLogo: (logoPath: string | null) => Promise<ImageBitmap | null> }) {
  const { t } = useI18n();
  const online = useOnline();
  const [clients, setClients] = useState<Load<readonly CoachClient[]>>({ state: 'loading' });
  const [requests, setRequests] = useState<Load<readonly JoinRequest[]>>({ state: 'loading' });
  const [link, setLink] = useState<Load<LinkStatus>>({ state: 'loading' });
  const [shown, setShown] = useState<ShownLink | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const [notice, setNotice] = useState<Notice | null>(null);
  const [now, setNow] = useState(() => new Date());
  // Unread and muted per client; unknown (null) leaves the badges out and the list as it is.
  const threads = useThreadSummary(messages, gym.id);
  // Due and due soon per client (C4a2); unknown (null) leaves the chips out.
  const feeStates = useFeesSummary(fees, gym.id);
  const alive = useRef(true);
  // A function: the flag may change between two awaits, which a narrowed property read would not show.
  const live = () => alive.current;
  const tokens = useRef({ clients: 0, requests: 0, link: 0 });
  const busyRef = useRef<string | null>(null);
  busyRef.current = busy;

  useLeaveWarning(shown !== null, `${t('add.leaveTitle')} ${t('coach.link.once')}`);

  const loadClients = useCallback(
    async (quiet: boolean) => {
      const mine = ++tokens.current.clients;
      if (!quiet) setClients({ state: 'loading' });
      const result = await coaching.clients(gym.id);
      if (!alive.current || mine !== tokens.current.clients) return;
      if (result.ok) {
        setClients({ state: 'ready', value: result.value });
        setNow(new Date());
      } else if (!quiet) setClients({ state: 'failed', failure: result.failure });
    },
    [coaching, gym.id],
  );
  const loadRequests = useCallback(
    async (quiet: boolean) => {
      const mine = ++tokens.current.requests;
      if (!quiet) setRequests({ state: 'loading' });
      const result = await coaching.requests(gym.id);
      if (!alive.current || mine !== tokens.current.requests) return;
      if (result.ok) setRequests({ state: 'ready', value: result.value });
      else if (!quiet) setRequests({ state: 'failed', failure: result.failure });
    },
    [coaching, gym.id],
  );
  const loadLink = useCallback(
    async (quiet: boolean) => {
      const mine = ++tokens.current.link;
      if (!quiet) setLink({ state: 'loading' });
      const result = await coaching.linkStatus(gym.id);
      if (!alive.current || mine !== tokens.current.link) return;
      if (result.ok) setLink({ state: 'ready', value: result.value });
      else if (!quiet) setLink({ state: 'failed', failure: result.failure });
    },
    [coaching, gym.id],
  );

  useEffect(() => {
    alive.current = true;
    void loadClients(false);
    void loadRequests(false);
    void loadLink(false);
    return () => {
      alive.current = false;
    };
  }, [loadClients, loadRequests, loadLink]);

  // Every 30 s, on tab return and on a signal: reload quietly, unless a call of ours is running.
  useAutoRefresh(
    () => {
      if (busyRef.current !== null) return undefined;
      return Promise.all([loadClients(true), loadRequests(true), loadLink(true)]).then(() => undefined);
    },
    { gymId: gym.id, kinds: ['requests', 'members', 'workouts', 'plan'] },
  );

  const answer = (request: JoinRequest, accept: boolean) => {
    if (busy !== null) return;
    setBusy(request.id);
    setNotice(null);
    void coaching.decide(request.id, accept).then(async (result) => {
      if (!live()) return;
      if (!result.ok) setNotice({ tone: 'err', text: coachingFailureText(t, result.failure) });
      else if (!result.value.ok) setNotice({ tone: 'err', text: coachingErrorText(t, result.value.error) });
      else setNotice({ tone: 'ok', text: t(accept ? 'coach.req.accepted' : 'coach.req.declined', { name: request.name }) });
      // Show what is true now, whatever the answer was.
      await Promise.all([loadRequests(true), loadClients(true)]);
      if (live()) setBusy(null);
    });
  };

  const makeLink = () => {
    if (busy !== null) return;
    setBusy('link');
    setNotice(null);
    void coaching.createLink(gym.id).then(async (result) => {
      if (!live()) return;
      if (!result.ok) {
        setBusy(null);
        setNotice({ tone: 'err', text: coachingFailureText(t, result.failure) });
        return;
      }
      if (!result.value.ok) {
        setBusy(null);
        setNotice({ tone: 'err', text: coachingErrorText(t, result.value.error) });
        return;
      }
      const code = result.value.value;
      // The QR is read back before it is shown; if it can't be, the link alone is shown.
      const drawn = drawChecked(code, await logoFor(loadLogo, gym.logoPath));
      if (!live()) return;
      setShown({ url: joinUrl(code), canvas: drawn.verified ? drawn.canvas : null });
      setBusy(null);
      void loadLink(true);
    });
  };

  const pause = (paused: boolean) => {
    if (busy !== null) return;
    setBusy('link');
    setNotice(null);
    void coaching.pauseLink(gym.id, paused).then(async (result) => {
      if (!live()) return;
      if (!result.ok) setNotice({ tone: 'err', text: coachingFailureText(t, result.failure) });
      else if (!result.value.ok) setNotice({ tone: 'err', text: coachingErrorText(t, result.value.error) });
      else setNotice({ tone: 'ok', text: t(paused ? 'coach.link.nowPaused' : 'coach.link.nowResumed') });
      await loadLink(true);
      if (live()) setBusy(null);
    });
  };

  const copy = () => {
    if (!shown) return;
    void navigator.clipboard.writeText(shown.url).then(
      () => { setNotice({ tone: 'ok', text: t('coach.link.copied') }); },
      () => { setNotice({ tone: 'err', text: t('coach.link.copyFailed') }); },
    );
  };

  const share = () => {
    if (shown) openLink(shareWaLink(t('coach.link.shareText', { link: shown.url })));
  };

  return (
    <section class="stack" data-gym={gym.id} data-testid="coach-clients-page">
      <div class="stack-sm">
        <h1 class="h1">{t('coach.clients.title')}</h1>
        <p class="sub">{t('coach.clients.sub')}</p>
      </div>
      <ClientsView
        gymId={gym.id}
        online={online}
        now={now}
        clients={clients}
        requests={requests}
        link={link}
        threads={threads}
        fees={feeStates}
        shown={shown}
        busy={busy}
        notice={notice}
        onAnswer={answer}
        onMakeLink={makeLink}
        onPause={pause}
        onCopy={copy}
        onShare={share}
        onDismissCode={() => { setShown(null); }}
        onRetryClients={() => void loadClients(false)}
        onRetryRequests={() => void loadRequests(false)}
        onRetryLink={() => void loadLink(false)}
      />
    </section>
  );
}
