import type { ComponentChildren } from 'preact';
import { useEffect, useMemo, useState } from 'preact/hooks';
import type { Failure } from '../core/failure';
import { cleanName } from '../core/text';
import type { ManagedGym } from '../gyms/gyms';
import { ALL_PERMISSIONS, PLANS_AND_EXERCISES, applyPreset, presetOf, toggled, type Permission } from '../gyms/permissions';
import { useI18n, type MessageKey } from '../i18n';
import type { Member, MembersRepository, ScopeRow } from '../members/members';
import { Icon } from './icons';

// The owner's two panels for captain permissions (migration 0028; design
// docs/designs/gym_staff_roles.md). The database decides everything; these only
// ask, and keep the implications so a choice that would be refused cannot be made.

type Scope = { readonly state: 'loading' } | { readonly state: 'failed' } | { readonly state: 'unavailable' } | { readonly state: 'ready'; readonly rows: readonly ScopeRow[] };

/** The gym's captain lists, loaded once; `null` rows = the table is not there yet. */
function useScope(members: MembersRepository, gymId: string): { scope: Scope; reload: () => void } {
  const [scope, setScope] = useState<Scope>({ state: 'loading' });
  const [tick, setTick] = useState(0);
  useEffect(() => {
    let alive = true;
    setScope({ state: 'loading' });
    void members.scopeRows(gymId).then((r) => {
      if (!alive) return;
      if (!r.ok) setScope({ state: 'failed' });
      else setScope(r.value === null ? { state: 'unavailable' } : { state: 'ready', rows: r.value });
    });
    return () => {
      alive = false;
    };
  }, [members, gymId, tick]);
  return { scope, reload: () => { setTick((n) => n + 1); } };
}

const PERM_ROWS: readonly { readonly permission: Permission; readonly label: MessageKey; readonly hint: MessageKey }[] = [
  { permission: 'templates_exercises', label: 'staff.permTemplates', hint: 'staff.permTemplatesHint' },
  { permission: 'members_view', label: 'staff.permView', hint: 'staff.permViewHint' },
  { permission: 'members_plans', label: 'staff.permPlans', hint: 'staff.permPlansHint' },
  { permission: 'members_manage', label: 'staff.permManage', hint: 'staff.permManageHint' },
];

function failureKey(failure: Failure): MessageKey {
  switch (failure.kind) {
    case 'forbidden':
      return 'staff.errForbidden';
    case 'invalid':
      return 'staff.errInvalid';
    case 'offline':
      return 'staff.errOffline';
    default:
      return 'staff.errServer';
  }
}

const sameSet = <T,>(a: ReadonlySet<T>, b: ReadonlySet<T>) => a.size === b.size && [...a].every((x) => b.has(x));

/**
 * The permission presets and checkboxes plus the trainee scope (all, or only
 * these with a picker). Controlled: the owner's panel for an existing captain
 * and the "Add a captain" form both use it. The caller decides when to save.
 */
export function StaffAccessFields({
  perms,
  onPerms,
  all,
  onAll,
  picked,
  onPicked,
  trainees,
  listReady,
  busy,
  scopeNotice,
}: {
  readonly perms: ReadonlySet<Permission>;
  readonly onPerms: (next: ReadonlySet<Permission>) => void;
  readonly all: boolean;
  readonly onAll: (all: boolean) => void;
  readonly picked: ReadonlySet<string>;
  readonly onPicked: (next: ReadonlySet<string>) => void;
  /** Trainees to choose from (active or waiting). */
  readonly trainees: readonly Member[];
  /** "Only these" needs the list of trainees: false while it loads or is missing. */
  readonly listReady: boolean;
  readonly busy: boolean;
  /** Shown under the scope choices (a failed or missing list). */
  readonly scopeNotice?: ComponentChildren;
}) {
  const { t } = useI18n();
  const [query, setQuery] = useState('');
  const preset = presetOf(perms);
  const needle = cleanName(query).toLocaleLowerCase();
  const shown = trainees.filter((m) => needle === '' || m.name.toLocaleLowerCase().includes(needle));
  const flip = (id: string, on: boolean) => {
    const next = new Set(picked);
    if (on) next.add(id);
    else next.delete(id);
    onPicked(next);
  };

  return (
    <>
      <div class="field">
        <span class="lbl" id="staff-preset-label"><b>{t('staff.preset')}</b></span>
        <div class="acts-row" role="group" aria-labelledby="staff-preset-label">
          <button type="button" class="btn sm" aria-pressed={preset === 'plans_exercises'} onClick={() => { onPerms(applyPreset(perms, PLANS_AND_EXERCISES)); }}>{t('staff.presetPlans')}</button>
          <button type="button" class="btn sm" aria-pressed={preset === 'full'} onClick={() => { onPerms(applyPreset(perms, ALL_PERMISSIONS)); }}>{t('staff.presetFull')}</button>
          {preset === 'custom' ? <span class="badge">{t('staff.presetCustom')}</span> : null}
        </div>
      </div>

      <fieldset class="perms bare">
        <legend class="h2">{t('staff.permissions')}</legend>
        {PERM_ROWS.map(({ permission, label, hint }) => {
          // View is implied while plans, manage or body is on: it stays checked and cannot be turned off.
          const implied = permission === 'members_view' && (perms.has('members_plans') || perms.has('members_manage') || perms.has('members_body'));
          return (
            <label class="chk" key={permission}>
              <input type="checkbox" checked={perms.has(permission)} disabled={implied || busy} onChange={(event) => { onPerms(toggled(perms, permission, event.currentTarget.checked)); }} />
              <span>
                <b>{t(label)}</b>
                <span class="cap">{t(hint)}</span>
              </span>
            </label>
          );
        })}
      </fieldset>

      <fieldset class="perms bare">
        <legend class="h2">{t('staff.deskLegend')}</legend>
        <label class="chk">
          <input type="checkbox" data-testid="perm-desk-reports" checked={perms.has('desk_reports')} disabled={busy} onChange={(event) => { onPerms(toggled(perms, 'desk_reports', event.currentTarget.checked)); }} />
          <span>
            <b>{t('staff.permReports')}</b>
            <span class="cap">{t('staff.permReportsHint')}</span>
          </span>
        </label>
      </fieldset>

      <fieldset class="perms bare">
        <legend class="h2">{t('staff.bodyLegend')}</legend>
        <label class="chk">
          <input type="checkbox" data-testid="perm-members-body" checked={perms.has('members_body')} disabled={busy} onChange={(event) => { onPerms(toggled(perms, 'members_body', event.currentTarget.checked)); }} />
          <span>
            <b>{t('staff.permBody')}</b>
            <span class="cap">{t('staff.permBodyHint')}</span>
          </span>
        </label>
      </fieldset>

      <fieldset class="perms bare">
        <legend class="h2">{t('staff.scopeTitle')}</legend>
        <label class="chk">
          <input type="radio" name="staff-scope" checked={all} disabled={busy} onChange={() => { onAll(true); }} />
          <span>
            <b>{t('staff.scopeAll')}</b>
            <span class="cap">{t('staff.scopeAllHint')}</span>
          </span>
        </label>
        <label class="chk">
          <input type="radio" name="staff-scope" checked={!all} disabled={busy || !listReady} onChange={() => { onAll(false); }} />
          <span>
            <b>{t('staff.scopeOnly')}</b>
            <span class="cap">{t('staff.scopeOnlyHint')}</span>
          </span>
        </label>
        {scopeNotice}
        {!all && listReady ? (
          <div class="stack-sm">
            {!perms.has('members_view') ? <p class="cap">{t('staff.noViewNote')}</p> : null}
            {trainees.length === 0 ? (
              <p class="cap">{t('staff.scopeNone')}</p>
            ) : (
              <>
                <div class="field">
                  <label class="sr-only" for="staff-search">{t('staff.scopeSearch')}</label>
                  <input id="staff-search" class="in" type="search" placeholder={t('staff.scopeSearch')} value={query} onInput={(event) => { setQuery(event.currentTarget.value); }} />
                </div>
                <span class="cap scope-count" role="status">{t('staff.scopeChosen', { count: picked.size })}</span>
                {shown.length === 0 ? (
                  <p class="cap">{t('staff.scopeNoMatch', { query: cleanName(query) })}</p>
                ) : (
                  <ul class="scope-list" aria-label={t('staff.scopeTitle')}>
                    {shown.map((m) => (
                      <li key={m.id}>
                        <label class="chk">
                          <input type="checkbox" checked={picked.has(m.id)} disabled={busy} onChange={(event) => { flip(m.id, event.currentTarget.checked); }} />
                          <span class="plain">{m.name}</span>
                        </label>
                      </li>
                    ))}
                  </ul>
                )}
              </>
            )}
          </div>
        ) : null}
      </fieldset>

    </>
  );
}

/** Owner, on a captain's page: "What this captain can do". */
export function StaffAccessPanel({
  gym,
  captain,
  trainees,
  members,
  online,
  onSaved,
}: {
  readonly gym: ManagedGym;
  readonly captain: Member;
  /** Trainees to choose from (active or waiting). */
  readonly trainees: readonly Member[];
  readonly members: MembersRepository;
  readonly online: boolean;
  /** Called after a save, to reload the member list. */
  readonly onSaved: () => Promise<void> | void;
}) {
  const { t } = useI18n();
  const { scope, reload } = useScope(members, gym.id);
  const savedPerms = captain.staffPermissions ?? ALL_PERMISSIONS;
  const [baseline, setBaseline] = useState<{ perms: ReadonlySet<Permission>; all: boolean; chosen: ReadonlySet<string> | null }>({ perms: savedPerms, all: captain.allTrainees ?? true, chosen: null });
  const [perms, setPerms] = useState<ReadonlySet<Permission>>(savedPerms);
  const [all, setAll] = useState(captain.allTrainees ?? true);
  const [chosen, setChosen] = useState<ReadonlySet<string> | null>(null);
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState<{ tone: 'ok' | 'err'; text: string } | null>(null);

  // The list arrives once; until then "Only these" has nothing to show.
  const stored = useMemo(() => (scope.state === 'ready' ? new Set(scope.rows.filter((r) => r.captainId === captain.id).map((r) => r.traineeId)) : null), [scope, captain.id]);
  useEffect(() => {
    if (stored && chosen === null) {
      setChosen(stored);
      setBaseline((b) => ({ ...b, chosen: stored }));
    }
  }, [stored, chosen]);

  const picked = chosen ?? new Set<string>();
  const dirty = !sameSet(perms, baseline.perms) || all !== baseline.all || (!all && baseline.chosen !== null && !sameSet(picked, baseline.chosen));
  // "Only these" needs the list: while it is loading or missing it cannot be chosen.
  const listReady = stored !== null;

  const submit = (event: Event) => {
    event.preventDefault();
    if (!dirty || busy || !online || (!all && !listReady)) return;
    setBusy(true);
    setNotice(null);
    void members.setStaffAccess(captain.id, perms, all, [...picked]).then(async (result) => {
      setBusy(false);
      if (!result.ok) {
        setNotice({ tone: 'err', text: t(failureKey(result.failure)) });
        return;
      }
      setBaseline({ perms, all, chosen: all ? new Set<string>() : new Set(picked) });
      if (all) setChosen(new Set<string>());
      setNotice({ tone: 'ok', text: t('staff.saved') });
      await onSaved();
      reload();
    });
  };

  return (
    <form class="panel" aria-labelledby="s-staff" onSubmit={submit} noValidate data-testid="staff-access">
      <h2 class="h2" id="s-staff">{t('staff.title')}</h2>
      <p class="sub">{t('staff.intro')}</p>

      <StaffAccessFields
        perms={perms}
        onPerms={setPerms}
        all={all}
        onAll={setAll}
        picked={picked}
        onPicked={setChosen}
        trainees={trainees}
        listReady={listReady}
        busy={busy}
        scopeNotice={
          <>
            {scope.state === 'failed' ? (
              <div class="banner err" role="alert">
                <Icon name="alert" />
                <span>{t('staff.scopeFailed')}</span>
                <button type="button" class="btn sm" onClick={reload}>{t('state.retry')}</button>
              </div>
            ) : null}
            {scope.state === 'unavailable' ? <p class="cap">{t('staff.scopeUnavailable')}</p> : null}
          </>
        }
      />

      <div class="live" role={notice?.tone === 'err' ? 'alert' : 'status'}>
        {notice ? (
          <div class={`banner ${notice.tone === 'ok' ? 'ok' : 'err'}`}>
            <Icon name={notice.tone === 'ok' ? 'check' : 'alert'} />
            {notice.text}
          </div>
        ) : null}
      </div>
      <div class="acts-row end">
        <button type="submit" class="btn pri" disabled={!dirty || busy || !online || (!all && !listReady)}>{busy ? t('staff.saving') : t('staff.save')}</button>
      </div>
    </form>
  );
}

/** Owner, on a trainee's page: "Captains who see this trainee". */
export function TraineeCaptainsPanel({
  gym,
  trainee,
  captains,
  members,
  online,
}: {
  readonly gym: ManagedGym;
  readonly trainee: Member;
  readonly captains: readonly Member[];
  readonly members: MembersRepository;
  readonly online: boolean;
}) {
  const { t } = useI18n();
  const { scope, reload } = useScope(members, gym.id);
  const [overrides, setOverrides] = useState<ReadonlyMap<string, boolean>>(new Map());
  const [busy, setBusy] = useState<string | null>(null);
  const [notice, setNotice] = useState<{ tone: 'ok' | 'err'; text: string } | null>(null);

  // Before migration 0028 there is no table: nothing to show.
  if (scope.state === 'unavailable') return null;
  const staff = captains.filter((c) => c.role === 'captain' && c.status !== 'ended' && c.staffPermissions !== null);
  if (staff.length === 0 && scope.state === 'ready') return null;

  const onList = (captain: Member): boolean => {
    const mine = overrides.get(captain.id);
    if (mine !== undefined) return mine;
    return scope.state === 'ready' && scope.rows.some((r) => r.captainId === captain.id && r.traineeId === trainee.id);
  };

  const toggle = (captain: Member, on: boolean) => {
    if (busy) return;
    setBusy(captain.id);
    setNotice(null);
    setOverrides(new Map(overrides).set(captain.id, on));
    void members.setOnList(gym.id, captain.id, trainee.id, on).then((result) => {
      setBusy(null);
      if (result.ok) {
        setNotice({ tone: 'ok', text: t('staff.captainSaved') });
        return;
      }
      setOverrides((m) => new Map(m).set(captain.id, !on));
      setNotice({ tone: 'err', text: t(failureKey(result.failure)) });
    });
  };

  return (
    <section class="panel" aria-labelledby="s-captains" data-testid="trainee-captains">
      <h2 class="h2" id="s-captains">{t('staff.captainsTitle')}</h2>
      <p class="sub">{t('staff.captainsBody')}</p>
      {scope.state === 'loading' ? <span class="cap">{t('state.loading')}</span> : null}
      {scope.state === 'failed' ? (
        <div class="banner err" role="alert">
          <Icon name="alert" />
          <span>{t('staff.scopeFailed')}</span>
          <button type="button" class="btn sm" onClick={reload}>{t('state.retry')}</button>
        </div>
      ) : null}
      {scope.state === 'ready' ? (
        <ul class="stack-sm plain-list">
          {staff.map((c) => (
            <li key={c.id}>
              {c.allTrainees ? (
                <div class="stack-xs">
                  <b class="plain">{c.name}</b>
                  <span class="cap">{t('staff.captainsAll')}</span>
                </div>
              ) : (
                <label class="chk">
                  <input type="checkbox" checked={onList(c)} disabled={!online || busy !== null} onChange={(event) => { toggle(c, event.currentTarget.checked); }} />
                  <span>
                    <b class="plain">{t('staff.captainToggle', { name: c.name })}</b>
                    {c.staffPermissions?.has('members_view') ? null : <span class="cap">{t('staff.captainsNoView')}</span>}
                  </span>
                </label>
              )}
            </li>
          ))}
        </ul>
      ) : null}
      <div class="live" role={notice?.tone === 'err' ? 'alert' : 'status'}>
        {notice ? (
          <div class={`banner ${notice.tone === 'ok' ? 'ok' : 'err'}`}>
            <Icon name={notice.tone === 'ok' ? 'check' : 'alert'} />
            {notice.text}
          </div>
        ) : null}
      </div>
    </section>
  );
}
