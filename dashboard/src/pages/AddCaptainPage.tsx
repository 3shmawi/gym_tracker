import { useRef, useState } from 'preact/hooks';
import { linkHandler, navigate, pathOf, type Route } from '../app/router';
import { useOnline } from '../core/online';
import { normalizeEmail } from '../core/text';
import type { ManagedGym } from '../gyms/gyms';
import { ALL_PERMISSIONS, type Permission } from '../gyms/permissions';
import { useI18n } from '../i18n';
import type { CaptainInvitesRepository } from '../members/captainInvites';
import { NAME_MAX, validName, type MembersRepository } from '../members/members';
import { Icon } from '../ui/icons';
import { failureText } from '../ui/memberText';
import { StaffAccessFields } from '../ui/StaffAccess';
import { StateBlock } from '../ui/states';
import { useMembersList } from './useMembersList';

interface Ready {
  readonly name: string;
  readonly message: string;
}

/**
 * Owner: "Add a captain" (migration 0030). The captain's name and email, what
 * they can do and which trainees they see; saving makes a pending invite and
 * shows the message to send them. The captain signs in with that email and
 * accepts on their own screen.
 */
export function AddCaptainPage({
  gym,
  members,
  captainInvites,
}: {
  readonly gym: ManagedGym;
  readonly members: MembersRepository;
  readonly captainInvites: CaptainInvitesRepository;
}) {
  const { t } = useI18n();
  const online = useOnline();
  const { data, reload } = useMembersList(members, gym.id);
  const [name, setName] = useState('');
  const [email, setEmail] = useState('');
  const [perms, setPerms] = useState<ReadonlySet<Permission>>(ALL_PERMISSIONS);
  const [all, setAll] = useState(true);
  const [picked, setPicked] = useState<ReadonlySet<string>>(new Set());
  const [tried, setTried] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [ready, setReady] = useState<Ready | null>(null);
  const [notice, setNotice] = useState<{ tone: 'ok' | 'err'; text: string } | null>(null);
  const messageBox = useRef<HTMLTextAreaElement>(null);

  const listRoute: Route = { name: 'members', gymId: gym.id };
  const back = (
    <a class="btn ghost sm back" href={pathOf(listRoute)} onClick={linkHandler(listRoute)}>
      <span class="flip" aria-hidden="true"><Icon name="chevronLeft" /></span>
      {t('nav.members')}
    </a>
  );

  if (gym.role !== 'owner') {
    return (
      <section class="stack narrow">
        {back}
        <StateBlock icon="lock" title={t('add.onlyOwnerTitle')}>
          <p class="sub">{t('add.onlyOwnerBody')}</p>
        </StateBlock>
      </section>
    );
  }

  const cleanedName = validName(name);
  const cleanedEmail = normalizeEmail(email);
  const nameBad = tried && cleanedName === null;
  const emailBad = tried && cleanedEmail === null;
  const trainees = data.state === 'ready' ? data.members.filter((m) => m.role === 'trainee' && m.status !== 'ended') : [];
  const listReady = data.state === 'ready';

  const submit = (event: Event) => {
    event.preventDefault();
    if (busy || !online) return;
    setTried(true);
    if (cleanedName === null || cleanedEmail === null) return;
    if (!all && !listReady) return;
    setBusy(true);
    setError('');
    void captainInvites.invite(gym.id, cleanedName, cleanedEmail, perms, all, [...picked]).then((result) => {
      setBusy(false);
      if (!result.ok) {
        setError(failureText(t, result.failure, cleanedName));
        return;
      }
      setNotice(null);
      setReady({ name: cleanedName, message: t('captainInvite.message', { gym: gym.name, url: window.location.origin, email: cleanedEmail }) });
    });
  };

  const copy = async () => {
    if (!ready) return;
    try {
      await navigator.clipboard.writeText(ready.message);
      setNotice({ tone: 'ok', text: t('addCaptain.copied') });
    } catch {
      messageBox.current?.focus();
      messageBox.current?.select();
      setNotice({ tone: 'err', text: t('addCaptain.copyFailed') });
    }
  };

  const another = () => {
    setReady(null);
    setNotice(null);
    setName('');
    setEmail('');
    setPerms(ALL_PERMISSIONS);
    setAll(true);
    setPicked(new Set());
    setTried(false);
    setError('');
  };

  if (ready) {
    return (
      <section class="stack narrow">
        {back}
        <h1 class="h1">{t('add.titleCaptain')}</h1>
        <div class="panel" role="region" aria-labelledby="invite-ready">
          <h2 class="h2" id="invite-ready">{t('addCaptain.readyTitle')}</h2>
          <p class="sub plain-text">{t('addCaptain.readyBody', { name: ready.name })}</p>
          <div class="field">
            <label for="invite-message">{t('addCaptain.messageLabel')}</label>
            <textarea id="invite-message" data-testid="invite-message" class="in plain" readOnly rows={3} ref={messageBox} value={ready.message} />
          </div>
          <div class="live" role={notice?.tone === 'err' ? 'alert' : 'status'}>
            {notice ? (
              <div class={`banner ${notice.tone === 'ok' ? 'ok' : 'err'}`}>
                <Icon name={notice.tone === 'ok' ? 'check' : 'alert'} />
                {notice.text}
              </div>
            ) : null}
          </div>
          <div class="acts-row">
            <button type="button" class="btn pri" data-testid="invite-copy" onClick={() => void copy()}>{t('addCaptain.copy')}</button>
            <button type="button" class="btn" onClick={another}>{t('addCaptain.another')}</button>
            <button type="button" class="btn ghost" onClick={() => { navigate(listRoute); }}>{t('addCaptain.toMembers')}</button>
          </div>
        </div>
      </section>
    );
  }

  return (
    <section class="stack narrow">
      {back}
      <h1 class="h1">{t('add.titleCaptain')}</h1>
      <form class="panel" noValidate data-guide-target="add-captain" data-testid="add-captain-form" onSubmit={submit}>
        <p class="sub">{t('addCaptain.intro')}</p>
        <div class="field">
          <label for="captain-name">{t('addCaptain.name')}</label>
          <input
            id="captain-name"
            data-testid="captain-name"
            class={`in plain${nameBad ? ' bad' : ''}`}
            value={name}
            maxLength={NAME_MAX}
            autoComplete="off"
            aria-invalid={nameBad}
            aria-describedby="captain-name-hint"
            onInput={(event) => { setName(event.currentTarget.value); }}
          />
          {nameBad ? (
            <span id="captain-name-hint" class="errt"><Icon name="alert" />{t('addCaptain.nameInvalid')}</span>
          ) : (
            <span id="captain-name-hint" class="hint">{t('addCaptain.nameHint', { length: NAME_MAX })}</span>
          )}
        </div>
        <div class="field">
          <label for="captain-email">{t('addCaptain.email')}</label>
          <input
            id="captain-email"
            data-testid="captain-email"
            class={`in${emailBad ? ' bad' : ''}`}
            type="email"
            inputMode="email"
            autoComplete="off"
            autoCapitalize="none"
            spellcheck={false}
            maxLength={254}
            value={email}
            aria-invalid={emailBad}
            aria-describedby="captain-email-hint"
            onInput={(event) => { setEmail(event.currentTarget.value); }}
          />
          {emailBad ? (
            <span id="captain-email-hint" class="errt"><Icon name="alert" />{t('addCaptain.emailInvalid')}</span>
          ) : (
            <span id="captain-email-hint" class="hint">{t('addCaptain.emailHint')}</span>
          )}
        </div>

        <StaffAccessFields
          perms={perms}
          onPerms={setPerms}
          all={all}
          onAll={setAll}
          picked={picked}
          onPicked={setPicked}
          trainees={trainees}
          listReady={listReady}
          busy={busy}
          scopeNotice={
            data.state === 'failed' ? (
              <div class="banner err" role="alert">
                <Icon name="alert" />
                <span>{t('staff.scopeFailed')}</span>
                <button type="button" class="btn sm" onClick={() => void reload()}>{t('state.retry')}</button>
              </div>
            ) : null
          }
        />

        {error ? <div class="banner err" role="alert"><Icon name="alert" />{error}</div> : null}
        <div class="acts-row end">
          {online ? null : <span class="hint grow">{t('add.offlineHint')}</span>}
          <button type="submit" class="btn pri" data-testid="captain-save" disabled={!online || busy || (!all && !listReady)}>
            {busy ? t('addCaptain.saving') : t('addCaptain.save')}
          </button>
        </div>
      </form>
    </section>
  );
}
