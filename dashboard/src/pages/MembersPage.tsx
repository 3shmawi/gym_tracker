import type { ComponentChildren } from 'preact';
import { useEffect, useMemo, useRef, useState } from 'preact/hooks';
import { useAutoRefresh } from '../desk-owner/useAutoRefresh';
import type { PlansRepository } from '../plans/plans';
import { daysSince, IDLE_DAYS, needsTraining, type LastWorkout, type ProgressRepository } from '../progress/progress';
import { dateLabel } from '../progress/weeks';
import { linkHandler, pathOf, type Route } from '../app/router';
import { cleanName, initials } from '../core/text';
import type { ManagedGym } from '../gyms/gyms';
import { useI18n } from '../i18n';
import { can, canFor } from '../gyms/permissions';
import type { CaptainInvite, CaptainInvitesRepository } from '../members/captainInvites';
import { NAME_MAX, type Member, type MembersRepository } from '../members/members';
import { Icon } from '../ui/icons';
import { captainInviteStatus, permsText, roleBadge, roleLabel, statusOf, type StatusView } from '../ui/memberText';
import { ErrorView, LoadingView, StateBlock } from '../ui/states';
import { useMembersList } from './useMembersList';

type Tab = 'all' | 'active' | 'pending' | 'ended';
const TABS: readonly Tab[] = ['all', 'active', 'pending', 'ended'];

const matches = (member: Member, tab: Tab) => tab === 'all' || member.status === tab;

function Link({ route, class: cls, label, children }: { readonly route: Route; readonly class: string; readonly label?: string; readonly children: ComponentChildren }) {
  return (
    <a class={cls} href={pathOf(route)} aria-label={label} onClick={linkHandler(route)}>
      {children}
    </a>
  );
}

export function MembersPage({ gym, members, progress, plans, captainInvites }: { readonly gym: ManagedGym; readonly members: MembersRepository; readonly progress?: ProgressRepository; readonly plans?: PlansRepository; readonly captainInvites?: CaptainInvitesRepository }) {
  const { t, lang } = useI18n();
  const { data, reload, refresh } = useMembersList(members, gym.id);
  // Bumped by a silent background refresh: the optional side loads below run again without a spinner.
  const [tick, setTick] = useState(0);
  // D5 (board 10): "Last workout" per member; optional, a failure just hides it.
  const [last, setLast] = useState<ReadonlyMap<string, LastWorkout> | null>(null);
  useEffect(() => {
    let alive = true;
    if (progress) void progress.lastWorkouts(gym.id).then((r) => { if (alive && r.ok) setLast(r.value); });
    return () => {
      alive = false;
    };
  }, [progress, gym.id, tick]);
  // "What needs you": active people you can manage who have no plan yet. Optional; a failure just hides it.
  const [planned, setPlanned] = useState<ReadonlyMap<string, number> | null>(null);
  const memberIds = data.state === 'ready' ? data.members.filter((m) => m.status === 'active' && canFor(gym, 'members_view', m.role)).map((m) => m.id).join(',') : '';
  useEffect(() => {
    let alive = true;
    if (plans && memberIds !== '') void plans.versions(memberIds.split(',')).then((r) => { if (alive && r.ok) setPlanned(r.value); });
    return () => {
      alive = false;
    };
  }, [plans, memberIds, tick]);
  // Owner only: the email invites, to tell "Invite sent", "Invite expired" and "added with a code" apart. A failure just shows the plain status.
  const [invites, setInvites] = useState<ReadonlyMap<string, CaptainInvite> | null>(null);
  useEffect(() => {
    let alive = true;
    if (captainInvites && gym.role === 'owner') {
      void captainInvites.list(gym.id).then((r) => {
        if (alive && r.ok && r.value) setInvites(new Map(r.value.map((i) => [i.membershipId, i])));
      });
    }
    return () => {
      alive = false;
    };
  }, [captainInvites, gym.id, gym.role, tick]);
  const [filter, setFilter] = useState<'noplan' | 'idle' | null>(null);
  const [menuFor, setMenuFor] = useState<string | null>(null);
  // Every 30 s, on focus and on a signal: reload the list quietly, unless a row menu is open.
  const live = useRef({ ready: false, menu: false });
  live.current = { ready: data.state === 'ready', menu: menuFor !== null };
  useAutoRefresh(
    () => {
      if (!live.current.ready || live.current.menu) return undefined;
      setTick((n) => n + 1);
      return refresh();
    },
    { gymId: gym.id, kinds: ['members', 'plan', 'workouts', 'card'] },
  );
  const lastText = (m: Member) => {
    const l = last?.get(m.id);
    if (!l || m.status !== 'active') return t('prog.dash');
    return l.lastWorkoutAt ? dateLabel(lang, l.lastWorkoutAt) : t('members.lastNever');
  };
  // A last workout a week ago or more is shown as a warning (text and badge, not colour only).
  const lastStale = (m: Member, at: Date) => m.status === 'active' && (daysSince(last?.get(m.id)?.lastWorkoutAt ?? null, at) ?? 0) >= IDLE_DAYS;
  const [tab, setTab] = useState<Tab>('all');
  const [query, setQuery] = useState('');
  const now = useMemo(() => new Date(), [data]);
  const statusFor = (m: Member): StatusView => captainInviteStatus(t, lang, m, invites?.get(m.id), invites !== null, now) ?? statusOf(t, lang, m, now);

  const heading = <h1 class="h1">{t('members.title')}</h1>;
  if (data.state === 'loading') {
    return (
      <section class="stack" data-gym={gym.id}>
        {heading}
        <LoadingView />
      </section>
    );
  }
  if (data.state === 'failed') {
    return (
      <section class="stack" data-gym={gym.id}>
        {heading}
        <ErrorView failure={data.failure} onRetry={() => void reload()} />
      </section>
    );
  }

  const all = data.members;
  const present = all.filter((m) => m.status !== 'ended').length;
  const waiting = all.filter((m) => m.status === 'pending' && m.invite.state === 'sent').length;
  const countOf = (k: Tab) => all.filter((m) => matches(m, k)).length;
  const needle = cleanName(query).toLocaleLowerCase();
  // Trainees only: the owner or a captain who trains adds himself as a member like anyone else.
  const withoutPlan = (m: Member) => planned !== null && m.status === 'active' && m.role === 'trainee' && canFor(gym, 'members_plans', m.role) && !planned.has(m.id);
  const idle = (m: Member) => last !== null && needsTraining(m, last.get(m.id), now);
  const noPlanCount = all.filter(withoutPlan).length;
  const idleCount = all.filter(idle).length;
  const expiredCount = all.filter((m) => m.status === 'pending' && m.invite.state === 'expired').length;
  const rows = all.filter((m) => matches(m, tab) && (filter === null || (filter === 'noplan' ? withoutPlan(m) : idle(m))) && (needle === '' || m.name.toLocaleLowerCase().includes(needle)));
  const tabLabel: Record<Tab, string> = {
    all: t('members.tabAll'),
    active: t('members.tabActive'),
    pending: t('members.tabWaiting'),
    ended: t('members.tabEnded'),
  };
  const addTrainees: Route = { name: 'add_members', gymId: gym.id, role: 'trainee' };
  const alone = present <= 1;
  const canAdd = can(gym, 'members_manage');

  const empty = (() => {
    if (alone && tab === 'all' && needle === '') {
      return (
        <StateBlock icon="members" title={t('members.emptyTitle')}>
          <p class="sub">{t('members.emptyBody')}</p>
          {canAdd ? <Link route={addTrainees} class="btn pri">{t('members.addTrainees')}</Link> : null}
        </StateBlock>
      );
    }
    if (needle !== '') {
      return (
        <StateBlock icon="search" title={t('members.noMatchTitle', { query: cleanName(query) })}>
          <p class="sub">{t('members.noMatchBody')}</p>
          <button type="button" class="btn" onClick={() => { setQuery(''); }}>{t('members.clearSearch')}</button>
        </StateBlock>
      );
    }
    return (
      <StateBlock icon="search" title={t('members.noneHereTitle')}>
        <p class="sub">{t('members.noneHereBody')}</p>
        <button type="button" class="btn" onClick={() => { setTab('all'); }}>{t('members.showEveryone')}</button>
      </StateBlock>
    );
  })();

  return (
    <section class="stack" data-gym={gym.id}>
      <div class="page-head">
        <div class="stack-sm grow">
          {heading}
          <p class="sub">
            <span>{present === 1 ? t('members.peopleOne') : t('members.peopleMany', { count: present })}</span>
            {' · '}
            <span>{waiting === 1 ? t('members.codesOne') : t('members.codesMany', { count: waiting })}</span>
          </p>
        </div>
        {gym.role === 'owner' ? (
          <Link route={{ name: 'add_members', gymId: gym.id, role: 'captain' }} class="btn">{t('members.addCaptain')}</Link>
        ) : null}
        {canAdd ? (
          <Link route={addTrainees} class="btn pri">
            <Icon name="plus" />
            {t('members.addTrainees')}
          </Link>
        ) : null}
      </div>

      {noPlanCount > 0 || idleCount > 0 || expiredCount > 0 ? (
        <div class="attn" role="group" aria-label={t('members.attnTitle')}>
          <b>{t('members.attnTitle')}</b>
          {noPlanCount > 0 ? (
            <button type="button" class="btn sm" aria-pressed={filter === 'noplan'} onClick={() => { setFilter(filter === 'noplan' ? null : 'noplan'); setTab('all'); }}>
              {noPlanCount === 1 ? t('members.attnNoPlanOne') : t('members.attnNoPlanMany', { count: noPlanCount })}
            </button>
          ) : null}
          {idleCount > 0 ? (
            <button type="button" class="btn sm" aria-pressed={filter === 'idle'} onClick={() => { setFilter(filter === 'idle' ? null : 'idle'); setTab('all'); }}>
              {idleCount === 1 ? t('members.attnIdleOne') : t('members.attnIdleMany', { count: idleCount })}
            </button>
          ) : null}
          {expiredCount > 0 ? (
            <button type="button" class="btn sm" onClick={() => { setFilter(null); setTab('pending'); }}>
              {expiredCount === 1 ? t('members.attnExpiredOne') : t('members.attnExpiredMany', { count: expiredCount })}
            </button>
          ) : null}
          {filter !== null ? <button type="button" class="btn sm ghost" onClick={() => { setFilter(null); }}>{t('members.attnClear')}</button> : null}
        </div>
      ) : null}

      <div class="toolbar">
        <div class="field search">
          <label class="sr-only" for="member-search">{t('members.search')}</label>
          <input
            id="member-search"
            class="in"
            type="search"
            placeholder={t('members.search')}
            maxLength={NAME_MAX}
            value={query}
            onInput={(event) => { setQuery(event.currentTarget.value); }}
          />
        </div>
        <div class="seg" role="group" aria-label={t('members.show')}>
          {TABS.map((k) => (
            <button key={k} type="button" class={tab === k ? 'on' : ''} aria-pressed={tab === k} onClick={() => { setTab(k); }}>
              {tabLabel[k]} <span class="num">{countOf(k)}</span>
            </button>
          ))}
        </div>
      </div>

      {rows.length === 0 || (alone && tab === 'all' && needle === '') ? (
        <div class="panel">{empty}</div>
      ) : (
        <>
          <div class="tblbox wide-only">
            <table class="t">
              <thead>
                <tr>
                  <th scope="col">{t('members.colName')}</th>
                  <th scope="col">{t('members.colRole')}</th>
                  <th scope="col">{t('members.colStatus')}</th>
                  <th scope="col">{t('members.colChange')}</th>
                  {last ? <th scope="col">{t('members.colLast')}</th> : null}
                  <th scope="col"><span class="sr-only">{t('members.colActions')}</span></th>
                </tr>
              </thead>
              <tbody>
                {rows.map((m) => {
                  const status = statusFor(m);
                  const route: Route = { name: 'member', gymId: gym.id, memberId: m.id };
                  return (
                    <tr key={m.id}>
                      <td>
                        <div class="who">
                          <span class="av" aria-hidden="true">{initials(m.name)}</span>
                          <b class="plain">{m.name}</b>
                        </div>
                      </td>
                      <td><span class={`badge ${roleBadge(m.role)}`}>{roleLabel(t, m.role)}</span></td>
                      <td>
                        <div class="stack-xs">
                          <span class={`badge ${status.badge}`}>{status.label}</span>
                          {status.when ? <span class="cap">{status.when}</span> : null}
                        </div>
                      </td>
                      <td><span class="cap">{permsText(t, m)}</span></td>
                      {last ? <td>{lastStale(m, now) ? <span class="badge warn">{lastText(m)}</span> : <span class="cap">{lastText(m)}</span>}</td> : null}
                      <td class="end acts">
                        <div class="row-actions">
                          {canFor(gym, 'members_plans', m.role) && m.status === 'active' ? (
                            <span class="quick">
                              <Link route={{ name: 'member_plan', gymId: gym.id, memberId: m.id }} class="btn sm" label={t('members.quickPlanName', { name: m.name })}>{t('members.quickPlan')}</Link>
                              <Link route={{ name: 'member_plan', gymId: gym.id, memberId: m.id, open: 'replace' }} class="btn sm" label={t('members.quickTemplateName', { name: m.name })}>{t('members.quickTemplate')}</Link>
                              <Link route={{ name: 'member_plan', gymId: gym.id, memberId: m.id, open: 'copy' }} class="btn sm" label={t('members.quickCopyName', { name: m.name })}>{t('members.quickCopy')}</Link>
                            </span>
                          ) : null}
                          <Link route={route} class="btn sm" label={t('members.manageName', { name: m.name })}>{t('members.manage')}</Link>
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
          <ul class="mcards phone-only">
            {rows.map((m) => {
              const status = statusFor(m);
              const route: Route = { name: 'member', gymId: gym.id, memberId: m.id };
              const stale = last !== null && lastStale(m, now);
              const sub = [roleLabel(t, m.role), m.status === 'pending' || m.status === 'ended' ? status.when : permsText(t, m), last && m.status === 'active' && !stale ? `${t('members.colLast')}: ${lastText(m)}` : null].filter(Boolean).join(' · ');
              const quick = canFor(gym, 'members_plans', m.role) && m.status === 'active';
              const base: Route = { name: 'member_plan', gymId: gym.id, memberId: m.id };
              const menuId = `mq-${m.id}`;
              return (
                <li key={m.id} class="mcard-wrap">
                  <div class="mcard-box">
                    <Link route={route} class={quick ? 'panel mcard has-more' : 'panel mcard'}>
                      <span class="av" aria-hidden="true">{initials(m.name)}</span>
                      <span class="meta">
                        <b class="plain">{m.name}</b>
                        <span class="cap">{sub}</span>
                        {stale ? <span class="badge warn">{`${t('members.colLast')}: ${lastText(m)}`}</span> : null}
                      </span>
                      <span class={`badge ${status.badge}`}>{status.label}</span>
                    </Link>
                    {quick ? (
                      <button type="button" class="ib mcard-more" aria-expanded={menuFor === m.id} aria-controls={menuId} aria-label={t('members.quickMore', { name: m.name })} onClick={() => { setMenuFor(menuFor === m.id ? null : m.id); }}>
                        <Icon name="more" />
                      </button>
                    ) : null}
                  </div>
                  {quick && menuFor === m.id ? (
                    <div class="mcard-menu acts-row" id={menuId}>
                      <Link route={base} class="btn sm" label={t('members.quickPlanName', { name: m.name })}>{t('members.quickPlan')}</Link>
                      <Link route={{ ...base, open: 'replace' }} class="btn sm" label={t('members.quickTemplateName', { name: m.name })}>{t('members.quickTemplate')}</Link>
                      <Link route={{ ...base, open: 'copy' }} class="btn sm" label={t('members.quickCopyName', { name: m.name })}>{t('members.quickCopy')}</Link>
                    </div>
                  ) : null}
                </li>
              );
            })}
          </ul>
        </>
      )}
      <p class="cap">{t('members.note')}</p>
    </section>
  );
}
