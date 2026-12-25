import { useRef, useState } from 'preact/hooks';
import { useAutoRefresh } from '../desk-owner/useAutoRefresh';
import { linkHandler, navigate, pathOf, type Route } from '../app/router';
import type { Failure } from '../core/failure';
import { useOnline } from '../core/online';
import { initials } from '../core/text';
import type { ManagedGym } from '../gyms/gyms';
import { can, canFor } from '../gyms/permissions';
import { useI18n } from '../i18n';
import type { CaptainInvitesRepository } from '../members/captainInvites';
import { CheckinsTab } from '../coaching/CheckinsTab';
import { useThreadSummary } from '../coaching/useThreadSummary';
import { MessagesTab } from '../coaching/MessagesTab';
import { PaymentsTab } from '../coaching/PaymentsTab';
import { NutritionTab } from '../coaching/NutritionTab';
import type { NutritionRepository } from '../coaching/nutrition';
import type { FeesRepository } from '../coaching/fees';
import type { MessagesRepository } from '../coaching/messages';
import { CoachPhonePanel } from '../coaching/CoachPhonePanel';
import type { CoachingRepository } from '../coaching/coaching';
import { NAME_MAX, normalizePermissions, validName, type Member, type MembersRepository, type NewCode, type Permissions, type Role } from '../members/members';
import { CaptainInvitePanel } from '../ui/CaptainInvitePanel';
import { DeskLinkPanel } from '../ui/DeskLinkPanel';
import { Dialog } from '../ui/Dialog';
import { Icon } from '../ui/icons';
import { failureText, formatDate, roleBadge, roleLabel, statusOf } from '../ui/memberText';
import { PrintSheet, usePrint } from '../ui/PrintSheet';
import { StaffAccessPanel, TraineeCaptainsPanel } from '../ui/StaffAccess';
import { drawChecked, logoFor } from '../ui/qrCards';
import { ErrorView, LoadingView, StateBlock } from '../ui/states';
import { useLeaveWarning, useMembersList } from './useMembersList';
import { MemberProgress } from '../ui/MemberProgress';
import { MemberBody } from '../ui/MemberBody';
import type { BodyRepository } from '../members/body';
import type { ProgressRepository } from '../progress/progress';
import type { PlansRepository } from '../plans/plans';
import type { MediaRepository } from '../exercises/media';

/** D5: what the progress panel needs (absent: no panel, as in D1's tests). */
export interface ProgressDeps {
  readonly progress: ProgressRepository;
  readonly plans: PlansRepository;
  readonly media: MediaRepository;
  readonly cloudName: string | null;
}

interface ShownCode {
  readonly code: NewCode;
  readonly canvas: HTMLCanvasElement;
  readonly verified: boolean;
}

interface Problem {
  readonly failure: Failure;
  readonly name: string;
  readonly context: 'change' | 'code';
}

export function MemberPage({
  gym,
  memberId,
  members,
  loadLogo,
  progressDeps,
  captainInvites,
  coaching,
  messages,
  fees,
  nutrition,
  body,
  tab,
  week,
}: {
  readonly gym: ManagedGym;
  readonly memberId: string;
  readonly members: MembersRepository;
  readonly loadLogo: (logoPath: string | null) => Promise<ImageBitmap | null>;
  readonly progressDeps?: ProgressDeps;
  /** Owner only: the invite panel of a pending captain (migration 0030). */
  readonly captainInvites?: CaptainInvitesRepository;
  /** A coaching space's owner: the client's phone for WhatsApp (migration 0054). */
  readonly coaching?: CoachingRepository;
  /** A coaching space's owner: the thread with the client (migration 0060, C3b). */
  readonly messages?: MessagesRepository;
  /** A coaching space's owner: the fees the client pays (migration 0062, C4a2). */
  readonly fees?: FeesRepository;
  /** A coaching space's owner: the client's nutrition targets and answers (migration 0068, N1c). */
  readonly nutrition?: NutritionRepository;
  /** Body measurements (migration 0055): the Body section, for a person with `members_body`. */
  readonly body?: BodyRepository;
  /** A coaching space: the open tab (C2b). Absent = the overview. */
  readonly tab?: 'nutrition' | 'checkins' | 'messages' | 'payments' | undefined;
  /** The week ('YYYY-MM-DD') the Check-ins tab opens at. */
  readonly week?: string | undefined;
}) {
  const { t, lang } = useI18n();
  const online = useOnline();
  const coach = gym.kind === 'coach';
  const { data, reload, refresh } = useMembersList(members, gym.id);
  // The unread count of the Messages tab (the owner of a coaching space only); null leaves the count out.
  const summary = useThreadSummary(coach && gym.role === 'owner' ? messages : undefined, gym.id);
  const [busy, setBusy] = useState<string | null>(null);
  const [notice, setNotice] = useState('');
  const [problem, setProblem] = useState<Problem | null>(null);
  const [shown, setShown] = useState<ShownCode | null>(null);
  const [confirmEnd, setConfirmEnd] = useState(false);
  const logo = useRef<Promise<ImageBitmap | null> | null>(null);
  const print = usePrint();
  useLeaveWarning(shown !== null, `${t('add.leaveTitle')} ${t('member.codeOnce')}`);
  // Background refresh (30 s, focus, signals): never while a save runs, a dialog is open or a code is on screen.
  const [progressKey, setProgressKey] = useState(0);
  const live = useRef({ ready: false, quiet: false });
  live.current = { ready: data.state === 'ready', quiet: busy === null && !confirmEnd && shown === null };
  useAutoRefresh(
    () => {
      if (!live.current.ready || !live.current.quiet) return undefined;
      setProgressKey((n) => n + 1);
      return refresh();
    },
    { gymId: gym.id, kinds: ['members', 'plan', 'workouts', 'requests', 'body'] },
  );

  const listRoute: Route = { name: 'members', gymId: gym.id };
  const back = (
    <a class="btn ghost sm back" href={pathOf(listRoute)} onClick={linkHandler(listRoute)}>
      <span class="flip" aria-hidden="true"><Icon name="chevronLeft" /></span>
      {t('member.back')}
    </a>
  );

  if (data.state === 'loading') {
    return (
      <section class="stack">
        {back}
        <LoadingView />
      </section>
    );
  }
  if (data.state === 'failed') {
    return (
      <section class="stack">
        {back}
        <ErrorView failure={data.failure} onRetry={() => void reload()} />
      </section>
    );
  }
  const member = data.members.find((m) => m.id === memberId);
  if (!member) {
    return (
      <section class="stack">
        {back}
        <StateBlock icon="search" title={t('member.notFoundTitle')}>
          <p class="sub">{t('member.notFoundBody')}</p>
        </StateBlock>
      </section>
    );
  }

  const fail = (failure: Failure, context: 'change' | 'code') => {
    setNotice('');
    setProblem({ failure, name: member.name, context });
  };

  const run = async (what: string, action: () => Promise<void>) => {
    if (busy) return;
    setBusy(what);
    setProblem(null);
    setNotice('');
    try {
      await action();
    } finally {
      setBusy(null);
    }
  };

  const save = (change: { name?: string; role?: Role; permissions?: Permissions }) =>
    run('save', async () => {
      const result = await members.update(member.id, change);
      if (result.ok) {
        await refresh();
        setNotice(t('member.saved'));
      } else fail(result.failure, 'change');
    });

  const makeCode = (kind: 'join' | 'recover') =>
    run('code', async () => {
      const result = await members.newCode(member.id, member.name, kind);
      if (!result.ok) {
        fail(result.failure, 'code');
        return;
      }
      logo.current ??= logoFor(loadLogo, gym.logoPath);
      const drawn = drawChecked(result.value.code, await logo.current);
      setShown({ code: result.value, canvas: drawn.canvas, verified: drawn.verified });
      void refresh();
    });

  const retryQr = (withLogo: boolean) => {
    if (!shown) return;
    void (async () => {
      const bitmap = withLogo ? await (logo.current ??= logoFor(loadLogo, gym.logoPath)) : null;
      const drawn = drawChecked(shown.code.code, bitmap);
      setShown({ ...shown, canvas: drawn.canvas, verified: drawn.verified });
    })();
  };

  const revoke = (inviteId: string) =>
    run('revoke', async () => {
      const result = await members.revokeInvite(inviteId);
      if (result.ok) {
        await refresh();
        setNotice(t('member.revoked'));
      } else fail(result.failure, 'code');
    });

  const endMembership = () => {
    setConfirmEnd(false);
    void run('end', async () => {
      const result = await members.end(member.id);
      if (result.ok) {
        await refresh();
        setNotice(t('member.ended'));
      } else fail(result.failure, 'change');
    });
  };

  // What this person may do about this member (migration 0028): see, change the plan, manage.
  const viewable = canFor(gym, 'members_view', member.role);
  const manageable = canFor(gym, 'members_manage', member.role);
  const planEditable = canFor(gym, 'members_plans', member.role);
  const planRoute: Route = { name: 'member_plan', gymId: gym.id, memberId: member.id };
  const ended = member.status === 'ended';
  // A coaching space's owner sees a Check-ins tab on an active client (C2b).
  const checkinsCoaching = coach && gym.role === 'owner' && member.role === 'trainee' && member.status === 'active' ? coaching : undefined;
  const checkinsTab = checkinsCoaching !== undefined;
  const onCheckins = checkinsTab && tab === 'checkins';
  // The Messages tab shows under the same rule (C3b); its label counts what the client wrote since the coach last read.
  const messagesRepo = checkinsTab ? messages : undefined;
  const onMessages = messagesRepo !== undefined && tab === 'messages';
  // And the Payments tab (C4a2): what the client paid, recorded by the coach.
  const feesRepo = checkinsTab ? fees : undefined;
  const onPayments = feesRepo !== undefined && tab === 'payments';
  // And the Nutrition tab (N1c): the targets the coach sets. Absent while the build has it off.
  const nutritionRepo = checkinsTab ? nutrition : undefined;
  const onNutrition = nutritionRepo !== undefined && tab === 'nutrition';
  const onTab = onNutrition || onCheckins || onMessages || onPayments;
  const unread = summary?.get(member.id)?.unread ?? 0;
  const locked = !manageable || ended;
  // A pending captain is waiting for an answer to an email invite, not for a code.
  const pendingCaptain = member.role === 'captain' && member.status === 'pending';
  const status = pendingCaptain ? { badge: 'warn' as const, label: t('members.tabWaiting'), when: '' } : statusOf(t, lang, member, new Date());
  const sentInvite = member.invite.state === 'sent' ? member.invite : null;
  const otherGym = problem?.failure.reason === 'person_in_other_gym' || problem?.failure.reason === 'has_email';
  const printable = shown?.verified ? [{ name: shown.code.name, code: shown.code.code, expiresAt: shown.code.expiresAt, canvas: shown.canvas }] : [];

  return (
    <section class="stack">
      <div class="screen-only stack">
        {back}
        <div class="who big">
          <span class="av big" aria-hidden="true">{initials(member.name)}</span>
          <div class="grow">
            <h1 class="h1 plain">{member.name}</h1>
            <div class="badges">
              <span class={`badge ${roleBadge(member.role)}`}>{roleLabel(t, member.role)}</span>
              <span class={`badge ${status.badge}`}>{status.label}</span>
              {status.when ? <span class="cap">{status.when}</span> : null}
            </div>
          </div>
        </div>

        <div class="live" role="status">{notice ? <div class="banner ok"><Icon name="check" />{notice}</div> : null}</div>
        {problem ? (
          <div class="banner err stack-xs" role="alert">
            <span class="row-icon">
              <Icon name="alert" />
              <b>{otherGym ? t(problem.failure.reason === 'has_email' ? 'fail.hasEmailTitle' : 'fail.otherGymTitle') : failureText(t, problem.failure, problem.name)}</b>
            </span>
            {otherGym ? <span class="plain-text">{failureText(t, problem.failure, problem.name)}</span> : null}
            {problem.failure.reason === 'last_owner' ? (
              <span class="cap">{t('fail.nothingChanged')}</span>
            ) : null}
            <span>
              <button type="button" class="btn sm" onClick={() => { setProblem(null); }}>{t('fail.ok')}</button>
            </span>
          </div>
        ) : null}
        {!manageable ? (
          <div class="banner info">
            <Icon name="info" />
            {!viewable ? (member.role === 'owner' ? t('member.readOnlyOwner') : t('member.readOnlyCaptain')) : t('member.readOnlyNoManage')}
          </div>
        ) : null}
        {manageable && ended ? (
          <div class="banner info">
            <Icon name="info" />
            {t('member.endedNote')}
          </div>
        ) : null}

        {checkinsTab ? (
          <nav class="seg" aria-label={t('coach.tab.label')} data-testid="member-tabs">
            {([['overview', 'coach.tab.overview'], ...(nutritionRepo ? ([['nutrition', 'coach.tab.nutrition']] as const) : []), ['checkins', 'coach.tab.checkins'], ...(messagesRepo ? ([['messages', 'coach.tab.messages']] as const) : []), ...(feesRepo ? ([['payments', 'coach.tab.payments']] as const) : [])] as const).map(([name, label]) => {
              const r: Route = name === 'overview' ? { name: 'member', gymId: gym.id, memberId: member.id } : { name: 'member', gymId: gym.id, memberId: member.id, tab: name };
              const on = name === 'overview' ? !onTab : name === 'nutrition' ? onNutrition : name === 'checkins' ? onCheckins : name === 'messages' ? onMessages : onPayments;
              return (
                <a key={name} class={on ? 'on' : ''} href={pathOf(r)} aria-current={on ? 'page' : undefined} data-testid={`member-tab-${name}`} onClick={linkHandler(r)}>
                  {t(label)}
                  {name === 'messages' && unread > 0 ? (
                    <>
                      <span aria-hidden="true"> · {unread}</span>
                      <span class="sr-only"> {t('coach.msg.unread', { n: unread })}</span>
                    </>
                  ) : null}
                </a>
              );
            })}
          </nav>
        ) : null}
        {nutritionRepo && tab === 'nutrition' ? <NutritionTab key={member.id} gym={gym} membershipId={member.id} clientName={member.name} nutrition={nutritionRepo} /> : null}
        {onCheckins ? <CheckinsTab gym={gym} membershipId={member.id} clientName={member.name} coaching={checkinsCoaching} work={progressDeps ? { progress: progressDeps.progress, plans: progressDeps.plans } : undefined} week={week} /> : null}
        {messagesRepo && tab === 'messages' ? <MessagesTab gym={gym} membershipId={member.id} clientName={member.name} messages={messagesRepo} /> : null}
        {feesRepo && tab === 'payments' ? <PaymentsTab gym={gym} membershipId={member.id} clientName={member.name} fees={feesRepo} /> : null}
        {onTab ? null : (<>
        {viewable && !ended ? (
          <section class="panel" aria-labelledby="s-plan">
            <h2 class="h2" id="s-plan">{t('member.sectionPlan')}</h2>
            <p class="sub">{t('member.planBody')}</p>
            <div class="acts-row" role="group" aria-label={t('member.quickActions')}>
              <a class="btn pri" href={pathOf(planRoute)} onClick={linkHandler(planRoute)}>
                {t('member.openPlan')}
              </a>
              {(planEditable ? ([['replace', 'tpl.replace'], ['copy', 'plan.copy'], ['save_template', 'tpl.saveAs']] as const) : []).filter(([open]) => open !== 'save_template' || can(gym, 'templates_exercises')).map(([open, label]) => {
                const r: Route = { ...planRoute, open };
                return (
                  <a key={open} class="btn" href={pathOf(r)} onClick={linkHandler(r)}>{t(label)}</a>
                );
              })}
            </div>
          </section>
        ) : null}
        {coach && coaching && gym.role === 'owner' && member.role === 'trainee' && !ended ? <CoachPhonePanel gym={gym} membershipId={member.id} coaching={coaching} online={online} /> : null}
        {!coach && gym.role === 'owner' && member.role === 'trainee' && !ended ? <DeskLinkPanel gym={gym} member={member} members={members} online={online} /> : null}
        {progressDeps && viewable ? <MemberProgress gym={gym} member={member} {...progressDeps} refreshKey={progressKey} /> : null}
        {body && canFor(gym, 'members_body', member.role) && member.role === 'trainee' && member.status === 'active' ? <MemberBody gym={gym} member={member} body={body} refreshKey={progressKey} /> : null}

        <div class="grid2">
          {!locked && member.status === 'active' && member.role === 'trainee' ? (
            <section class="panel" aria-labelledby="s-phone">
              <h2 class="h2" id="s-phone">{t('member.sectionPhone')}</h2>
              <p class="sub">{t('member.phoneBody')}</p>
              <button type="button" class="btn self-start" disabled={!online || busy !== null} onClick={() => void makeCode('recover')}>
                {t('member.makeRecovery')}
              </button>
              <span class="cap">{t('member.phoneNote')}</span>
            </section>
          ) : null}
          {!locked && member.status === 'pending' && member.role !== 'captain' ? (
            <section class="panel" aria-labelledby="s-pending">
              <h2 class="h2" id="s-pending">{t('member.sectionPending')}</h2>
              <p class="sub">{t('member.pendingBody')}</p>
              <div class="acts-row">
                <button type="button" class="btn pri" disabled={!online || busy !== null} onClick={() => void makeCode('join')}>
                  {t('members.makeNewCode')}
                </button>
                {sentInvite ? (
                  <button type="button" class="btn" disabled={!online || busy !== null} onClick={() => void revoke(sentInvite.inviteId)}>
                    {t('member.revoke')}
                  </button>
                ) : null}
              </div>
            </section>
          ) : null}
          {gym.role === 'owner' && pendingCaptain && captainInvites ? (
            <CaptainInvitePanel gym={gym} member={member} captainInvites={captainInvites} online={online} onRevoked={() => { navigate(listRoute); }} />
          ) : null}
          {shown ? (
            <section class="panel" aria-labelledby="s-code">
              <h2 class="h2 plain" id="s-code">{t('member.codeTitle', { name: shown.code.name })}</h2>
              <div class="banner info" role="status">
                <Icon name="info" />
                {t('member.codeOnce')}
              </div>
              <div class="code-row">
                <span class="code">{shown.code.code}</span>
                <span class="cap">{t('member.codeExpires', { date: formatDate(lang, shown.code.expiresAt) })}</span>
              </div>
              {shown.verified ? null : (
                <div class="banner err" role="alert">
                  <Icon name="alert" />
                  <span>
                    {t('add.verifyFailed', { ok: 0, total: 1, bad: 1 })}
                    {' '}
                    {t('add.verifyFailedBody', { names: shown.code.name })}
                  </span>
                </div>
              )}
              <div class="acts-row">
                {shown.verified ? (
                  <button type="button" class="btn pri" onClick={print.request}>{t('member.printCard')}</button>
                ) : (
                  <>
                    <button type="button" class="btn pri" onClick={() => { retryQr(true); }}>{t('add.retryQr')}</button>
                    <button type="button" class="btn" onClick={() => { retryQr(false); }}>{t('add.retryNoLogo')}</button>
                  </>
                )}
                <button type="button" class="btn ghost" onClick={() => { setShown(null); }}>{t('member.codeDone')}</button>
              </div>
              {shown.verified ? <span class="cap">{t('add.printHint')}</span> : null}
            </section>
          ) : null}
          {!ended ? (
            <section class="panel danger-zone" aria-labelledby="s-end">
              <h2 class="h2" id="s-end">{t('member.sectionEnd')}</h2>
              <p class="sub">{t(gym.historyAfterEnd === 'locked' ? 'member.endBodyLocked' : 'member.endBody')}</p>
              <button type="button" class="btn danger self-start" disabled={locked || !online || busy !== null} onClick={() => { setConfirmEnd(true); }}>
                {t('member.end')}
              </button>
            </section>
          ) : null}
        </div>

        {gym.role === 'owner' && member.role === 'captain' && member.staffPermissions !== null && !ended ? (
          <StaffAccessPanel
            gym={gym}
            captain={member}
            trainees={data.members.filter((m) => m.role === 'trainee' && m.status !== 'ended')}
            members={members}
            online={online}
            onSaved={refresh}
          />
        ) : null}
        {!coach && gym.role === 'owner' && member.role === 'trainee' && !ended ? (
          <TraineeCaptainsPanel gym={gym} trainee={member} captains={data.members} members={members} online={online} />
        ) : null}

        {/* The person's own details come last: the plan and progress are what a captain opens this page for. */}
        </>)}
        {onTab ? null : <MemberForm
          key={formKey(member)}
          member={member}
          isOwner={gym.role === 'owner'}
          fixedRole={coach}
          locked={locked}
          busy={busy !== null}
          online={online}
          onSave={(change) => void save(change)}
        />}
      </div>

      {print.printing && printable.length > 0 ? <PrintSheet gymName={gym.name} cards={printable} /> : null}

      {confirmEnd ? (
        <Dialog titleId="end-title" onClose={() => { setConfirmEnd(false); }}>
          <h2 class="h2" id="end-title">{t('member.endTitle', { name: member.name })}</h2>
          <p class="sub">{t(gym.historyAfterEnd === 'locked' ? 'member.endConfirmBodyLocked' : 'member.endConfirmBody')}</p>
          <div class="acts">
            <button type="button" class="btn" onClick={() => { setConfirmEnd(false); }}>{t('member.cancel')}</button>
            <button type="button" class="btn danger" onClick={endMembership}>{t('member.end')}</button>
          </div>
        </Dialog>
      ) : null}
    </section>
  );
}

/** A new key = the saved values changed, so the form starts again from them. */
const formKey = (m: Member) =>
  [m.id, m.name, m.role, m.permissions.editTargets, m.permissions.editPlan, m.permissions.buildOwnPlan].join('|');

function MemberForm({
  member,
  isOwner,
  fixedRole = false,
  locked,
  busy,
  online,
  onSave,
}: {
  readonly member: Member;
  readonly isOwner: boolean;
  /** A coaching space has no captains (online coaching, C1): the role never changes there. */
  readonly fixedRole?: boolean;
  readonly locked: boolean;
  readonly busy: boolean;
  readonly online: boolean;
  readonly onSave: (change: { name?: string; role?: Role; permissions?: Permissions }) => void;
}) {
  const { t } = useI18n();
  const [name, setName] = useState(member.name);
  const [role, setRole] = useState<Role>(member.role);
  const [perms, setPerms] = useState<Permissions>(normalizePermissions(member.permissions));
  const clean = validName(name);
  const nameChanged = clean !== null && clean !== member.name;
  const roleChanged = role !== member.role;
  const saved = normalizePermissions(member.permissions);
  const permsChanged = role === 'trainee' && (perms.editTargets !== saved.editTargets || perms.editPlan !== saved.editPlan || perms.buildOwnPlan !== saved.buildOwnPlan);
  const dirty = nameChanged || roleChanged || permsChanged;
  const nameBad = clean === null;

  const submit = (event: Event) => {
    event.preventDefault();
    if (locked || !dirty || clean === null || !online || busy) return;
    onSave({
      ...(nameChanged ? { name: clean } : {}),
      ...(roleChanged && isOwner && !fixedRole ? { role } : {}),
      ...(role === 'trainee' && (permsChanged || roleChanged) ? { permissions: normalizePermissions(perms) } : {}),
    });
  };
  const roleDisabled = locked || !isOwner || fixedRole;
  const roles: readonly Role[] = fixedRole ? [member.role] : ['owner', 'captain', 'trainee'];

  return (
    <form class="grid2" onSubmit={submit} noValidate>
      <section class="panel" aria-labelledby="s-name">
        <h2 class="h2" id="s-name">{t('member.sectionName')}</h2>
        <div class="field">
          <label for="member-name">{t('member.name')}</label>
          <input
            id="member-name"
            class={`in plain${nameBad ? ' bad' : ''}`}
            value={name}
            maxLength={NAME_MAX}
            disabled={locked}
            aria-invalid={nameBad}
            aria-describedby="member-name-hint"
            onInput={(event) => { setName(event.currentTarget.value); }}
          />
          {nameBad ? (
            <span id="member-name-hint" class="errt"><Icon name="alert" />{t('member.nameInvalid')}</span>
          ) : (
            <span id="member-name-hint" class="hint">{t('member.nameHint')}</span>
          )}
        </div>
        <div class="field">
          <label for="member-role">{t('member.role')}</label>
          <select
            id="member-role"
            class="in"
            value={role}
            disabled={roleDisabled}
            aria-describedby={isOwner ? undefined : 'member-role-hint'}
            onChange={(event) => { setRole(event.currentTarget.value as Role); }}
          >
            {(isOwner ? roles : [member.role]).map((r) => (
              <option key={r} value={r}>{roleLabel(t, r)}</option>
            ))}
          </select>
          {isOwner ? null : <span id="member-role-hint" class="hint">{t('member.roleOwnerOnly')}</span>}
        </div>
      </section>

      {role === 'trainee' ? (
        <section class="panel">
        <fieldset class="perms bare" disabled={locked}>
          <legend class="h2">{t('member.sectionPerms')}</legend>
          <label class="chk">
            <input
              type="checkbox"
              checked={perms.editTargets || perms.editPlan}
              disabled={perms.editPlan}
              aria-describedby="perm-targets-hint"
              onChange={(event) => { setPerms({ ...perms, editTargets: event.currentTarget.checked }); }}
            />
            <span>
              <b>{t('member.permTargets')}</b>
              <span id="perm-targets-hint" class="cap">{perms.editPlan ? t('member.permTargetsAuto') : t('member.permTargetsHint')}</span>
            </span>
          </label>
          <label class="chk">
            <input
              type="checkbox"
              checked={perms.editPlan}
              onChange={(event) => { setPerms(normalizePermissions({ ...perms, editPlan: event.currentTarget.checked })); }}
            />
            <span>
              <b>{t('member.permPlan')}</b>
              <span class="cap">{t('member.permPlanHint')}</span>
            </span>
          </label>
          <label class="chk">
            <input type="checkbox" checked={perms.buildOwnPlan} onChange={(event) => { setPerms({ ...perms, buildOwnPlan: event.currentTarget.checked }); }} />
            <span>
              <b>{t('member.permOwn')}</b>
              <span class="cap">{t('member.permOwnHint')}</span>
            </span>
          </label>
        </fieldset>
        </section>
      ) : null}
      {locked ? null : (
        <div class="acts-row end full">
          <button type="submit" class="btn pri" disabled={!dirty || clean === null || !online || busy}>{busy ? t('member.saving') : t('member.save')}</button>
        </div>
      )}
    </form>
  );
}
