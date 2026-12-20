/* eslint-disable @typescript-eslint/no-unnecessary-type-parameters */
import type { ComponentChildren } from 'preact';
import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { ActivityKind, ActivityRepository, ActivityRow } from '../src/activity/activity';
import type { Lang } from '../src/core/prefs';
import { failed, ok } from '../src/core/result';
import type { ManagedGym } from '../src/gyms/gyms';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import { I18nContext, makeI18n, messageTables } from '../src/i18n';
import type { Member, MembersRepository } from '../src/members/members';
import { ActivityPage } from '../src/pages/ActivityPage';

const GYM_ID = 'b0000000-0000-4000-8000-000000000001';
const id = (n: number) => `a0000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const gym: ManagedGym = { id: GYM_ID, name: 'Power Gym', role: 'owner', permissions: ALL_PERMISSIONS, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'gym', memberCount: 5 };
const noFlags = { editTargets: false, editPlan: false, buildOwnPlan: false };

function member(n: number, name: string, role: Member['role'] = 'trainee', status: Member['status'] = 'active'): Member {
  return { id: id(n), name, role, status, permissions: noFlags, joinedAt: null, endedAt: null, createdAt: new Date('2026-10-01T10:00:00Z'), staffPermissions: null, allTrainees: null, invite: { state: 'none' } };
}
const people = [member(1, 'Mohamed Hassan', 'owner'), member(2, 'Karim Adel', 'captain'), member(5, 'Old Captain', 'captain', 'ended'), member(3, 'Ahmed Samir'), member(4, 'Mona Youssef')];

let n = 1000;
function row(kind: ActivityKind, over: Partial<ActivityRow> = {}): ActivityRow {
  const at = new Date(Date.now() - 3 * 86_400_000 - n * 60_000);
  return { id: n++, at, actorId: id(2), actorRole: 'captain', kind, targetId: id(3), details: {}, cursor: { at: at.toISOString(), id: n }, ...over };
}
const cursor = { at: '2026-12-01T10:00:00+00:00', id: 1 };

function fakeActivity(pages: unknown[]) {
  const queue = [...pages];
  const page = vi.fn<(gym: string, query?: unknown) => Promise<unknown>>(() => Promise.resolve(queue.length > 1 ? queue.shift() : queue[0]));
  return { page, repo: { page } as unknown as ActivityRepository };
}
const pageOf = (rows: ActivityRow[], more = false) => ok({ rows, more, next: more ? cursor : null });
function fakeMembers(list: Member[] = people) {
  const f = { list: vi.fn(() => Promise.resolve(ok(list))) };
  return { ...f, repo: f as unknown as MembersRepository };
}

let host: HTMLElement;
beforeEach(() => {
  host = document.createElement('div');
  document.body.appendChild(host);
});
afterEach(async () => {
  await act(() => { render(null, host); });
  host.remove();
});

const flush = () => act(async () => { await Promise.resolve(); });
async function mount(node: ComponentChildren, lang: Lang = 'en') {
  await act(() => {
    render(null, host);
    render(<I18nContext.Provider value={makeI18n(lang)}>{node}</I18nContext.Provider>, host);
  });
  await flush();
  await flush();
}
const q = (selector: string) => host.querySelector<HTMLElement>(selector);
function m<T extends Element = HTMLElement>(selector: string): T {
  const el = host.querySelector<T>(selector);
  if (!el) throw new Error(`missing ${selector}`);
  return el;
}
const rowsText = () => [...host.querySelectorAll('[data-testid=activity-row]')].map((r) => r.textContent.replace(/\s+/g, ' ').trim());
async function click(el: Element) {
  await act(() => { (el as HTMLElement).click(); });
  await flush();
  await flush();
}
async function choose(el: HTMLSelectElement | HTMLInputElement, value: string) {
  await act(() => {
    el.value = value;
    el.dispatchEvent(new Event('change', { bubbles: true }));
  });
  await flush();
  await flush();
}
const page = (a: ReturnType<typeof fakeActivity>, mem = fakeMembers(), online = true) => <ActivityPage gym={gym} activity={a.repo} members={mem.repo} online={online} />;

describe('ActivityPage sentences', () => {
  const rows = [
    row('member_added', { actorId: id(1), actorRole: 'owner' }),
    row('member_ended'),
    row('member_role_changed', { details: { from: 'trainee', to: 'captain' } }),
    row('staff_access_changed', { targetId: id(2) }),
    row('captain_invited', { targetId: id(2) }),
    row('captain_joined', { targetId: id(2), actorId: id(2) }),
    row('plan_saved', { details: { days: 3 } }),
    row('plan_saved', { details: { days: 1 } }),
    row('plan_template_applied'),
    row('template_created', { targetId: null }),
    row('exercise_pictures_saved', { targetId: null, details: { exerciseId: 'flat_db_press', count: 2 } }),
    row('exercise_video_set', { targetId: null, details: { exerciseId: 'ex-abc12' } }),
    row('invite_created', { details: { codeKind: 'recover' } }),
    row('gym_settings_changed', { targetId: null, actorId: id(1), details: { fields: ['name', 'brand_color'] } }),
    row('desk_pairing_created', { targetId: null, actorId: id(1) }),
    row('desk_revoked', { targetId: null, actorId: id(1) }),
    row('body_entry_added', { actorId: id(1) }),
    row('body_entry_edited', { actorId: id(1) }),
    row('body_entry_deleted', { actorId: id(1) }),
  ];

  it('writes each line in English: the actor, the sentence with the target\'s name, a date', async () => {
    await mount(page(fakeActivity([pageOf(rows)])));
    const lines = rowsText();
    expect(lines).toHaveLength(rows.length);
    expect(lines[0]).toMatch(/^Mohamed Hassan added Ahmed Samir · /);
    expect(lines[1]).toMatch(/^Karim Adel ended Ahmed Samir's membership · /);
    expect(lines[2]).toContain("Karim Adel changed Ahmed Samir's role to Captain");
    expect(lines[3]).toContain("changed Karim Adel's access");
    expect(lines[4]).toContain('invited Karim Adel as a captain');
    expect(lines[5]).toMatch(/^Karim Adel joined as a captain · /);
    expect(lines[6]).toContain("saved Ahmed Samir's plan (3 days)");
    expect(lines[7]).toContain("saved Ahmed Samir's plan (1 day)");
    expect(lines[8]).toContain("applied a template to Ahmed Samir's plan");
    expect(lines[9]).toMatch(/^Karim Adel created a template · /);
    expect(lines[10]).toContain('saved pictures of Flat Dumbbell Press');
    expect(lines[11]).toContain('set a video for an exercise');
    expect(lines[12]).toContain('made a recovery code for Ahmed Samir');
    expect(lines[13]).toContain("Mohamed Hassan changed the gym's settings (name, colour)");
    expect(lines[14]).toContain('Mohamed Hassan made a code for a front desk PC');
    expect(lines[15]).toContain('Mohamed Hassan locked the front desk PC');
    expect(lines[16]).toMatch(/^Mohamed Hassan added a body measurement for Ahmed Samir · /);
    expect(lines[17]).toContain('Mohamed Hassan edited a body measurement of Ahmed Samir');
    expect(lines[18]).toContain('Mohamed Hassan deleted a body measurement of Ahmed Samir');
  });

  it('writes the lines in Arabic', async () => {
    await mount(page(fakeActivity([pageOf(rows)])), 'ar');
    const lines = rowsText();
    expect(lines[0]).toMatch(/^Mohamed Hassan ضاف Ahmed Samir · /);
    expect(lines[1]).toContain('Karim Adel أنهى عضوية Ahmed Samir');
    expect(lines[2]).toContain('غيّر دور Ahmed Samir إلى كابتن');
    expect(lines[6]).toContain('حفظ خطة Ahmed Samir (3 أيام)');
    expect(lines[7]).toContain('(يوم واحد)');
    expect(lines[10]).toContain('حفظ صور دفع دمبل مستوي');
    expect(lines[13]).toContain('غيّر إعدادات الجيم (الاسم، اللون)');
    expect(lines[14]).toContain('عمل كود لكمبيوتر الريسبشن');
    expect(lines[15]).toContain('قفل كمبيوتر الريسبشن');
    expect(lines[16]).toContain('ضاف قياس جسم لـ Ahmed Samir');
    expect(lines[17]).toContain('عدّل قياس جسم لـ Ahmed Samir');
    expect(lines[18]).toContain('مسح قياس جسم لـ Ahmed Samir');
  });

  it('puts each time in a <time> with a datetime', async () => {
    await mount(page(fakeActivity([pageOf([rows[0] as ActivityRow])])));
    const time = m<HTMLTimeElement>('[data-testid=activity-row] time');
    expect(time.dateTime).toBe((rows[0] as ActivityRow).at.toISOString());
    expect(q('ol[data-testid=activity-list]')).not.toBeNull();
  });

  it('says "a former member" for a deleted target and "Someone who has left" for a deleted actor', async () => {
    await mount(page(fakeActivity([pageOf([row('member_ended', { targetId: null, actorId: null, actorRole: null }), row('member_renamed', { targetId: id(99), actorId: id(98) })])])));
    expect(rowsText()[0]).toMatch(/^Someone who has left ended a former member's membership/);
    expect(rowsText()[1]).toMatch(/^Someone who has left renamed a former member/);
  });

  it('shows a name as plain text, never as markup', async () => {
    const evil = [...people, member(7, '<img src=x onerror=alert(1)>')];
    await mount(page(fakeActivity([pageOf([row('member_added', { targetId: id(7) })])]), fakeMembers(evil)));
    expect(rowsText()[0]).toContain('<img src=x onerror=alert(1)>');
    expect(q('[data-testid=activity-row] img')).toBeNull();
  });
});

describe('ActivityPage states', () => {
  it('shows the title and the subtitle', async () => {
    await mount(page(fakeActivity([pageOf([row('member_added')])])));
    expect(q('h1')?.textContent).toBe('Activity');
    expect(host.textContent).toContain('Changes made by you and your captains in the last year.');
  });

  it('loads the first page, then more: the button asks after the last row and appends; it goes when there is no more', async () => {
    const first = Array.from({ length: 3 }, () => row('member_added'));
    const second = [row('member_ended')];
    const a = fakeActivity([pageOf(first, true), pageOf(second, false)]);
    await mount(page(a));
    expect(rowsText()).toHaveLength(3);
    await click(m('[data-testid=activity-more]'));
    expect(a.page).toHaveBeenLastCalledWith(GYM_ID, { before: cursor });
    expect(rowsText()).toHaveLength(4);
    expect(q('[data-testid=activity-more]')).toBeNull();
  });

  it('a failed "load more" keeps the rows and says so', async () => {
    const a = fakeActivity([pageOf([row('member_added')], true), failed({ kind: 'server' })]);
    await mount(page(a));
    await click(m('[data-testid=activity-more]'));
    expect(rowsText()).toHaveLength(1);
    expect(host.textContent).toContain('Could not load more. Try again.');
    expect(q('[data-testid=activity-more]')).not.toBeNull();
  });

  it('empty: "Nothing changed yet"', async () => {
    await mount(page(fakeActivity([pageOf([])])));
    expect(host.textContent).toContain('Nothing changed yet');
    expect(q('[data-testid=activity-row]')).toBeNull();
  });

  it('empty with filters: "No changes match these filters" and a way to clear them', async () => {
    const a = fakeActivity([pageOf([row('member_added')]), pageOf([]), pageOf([row('member_added')])]);
    await mount(page(a));
    await choose(m<HTMLSelectElement>('[data-testid=activity-filter-kind]'), 'plans');
    expect(host.textContent).toContain('No changes match these filters');
    const clear = [...host.querySelectorAll('button')].find((b) => b.textContent === 'Clear filters');
    if (!clear) throw new Error('no clear button');
    await click(clear);
    expect(a.page).toHaveBeenLastCalledWith(GYM_ID, {});
    expect(rowsText()).toHaveLength(1);
  });

  it('error: a message and Retry that asks again', async () => {
    const a = fakeActivity([failed({ kind: 'server' }), pageOf([row('member_added')])]);
    await mount(page(a));
    expect(host.textContent).toContain('Something went wrong');
    const retry = [...host.querySelectorAll('button')].find((b) => b.textContent === messageTables.en['state.retry']);
    if (!retry) throw new Error('no retry');
    await click(retry);
    expect(rowsText()).toHaveLength(1);
  });

  it('offline: the offline wording; "Load more" is off while offline', async () => {
    await mount(page(fakeActivity([failed({ kind: 'offline' })])));
    expect(host.textContent).toContain(messageTables.en['state.offline']);
    await mount(page(fakeActivity([pageOf([row('member_added')], true)]), fakeMembers(), false));
    expect(m<HTMLButtonElement>('[data-testid=activity-more]').disabled).toBe(true);
  });

  it('the table is not there yet: a calm message', async () => {
    await mount(page(fakeActivity([ok(null)])));
    expect(host.textContent).toContain('The activity log turns on after the next update.');
    expect(q('[data-testid=activity-list]')).toBeNull();
  });

  it('the members list failing shows an error with retry', async () => {
    const mem = { list: vi.fn(() => Promise.resolve(failed({ kind: 'server' }))) };
    await mount(page(fakeActivity([pageOf([])]), { ...mem, repo: mem as unknown as MembersRepository }));
    expect(host.textContent).toContain('Something went wrong');
  });
});

describe('ActivityPage filters', () => {
  it('lists the owner and captains (even ended) as people, and the trainees as members', async () => {
    await mount(page(fakeActivity([pageOf([])])));
    const options = (selector: string) => [...(m as unknown as (s: string) => HTMLSelectElement)(selector).options].map((o) => o.textContent);
    expect(options('[data-testid=activity-filter-person]')).toEqual(['Everyone', 'Mohamed Hassan', 'Karim Adel', 'Old Captain']);
    expect(options('[data-testid=activity-filter-member]')).toEqual(['Every member', 'Ahmed Samir', 'Mona Youssef']);
    expect(options('[data-testid=activity-filter-kind]')).toHaveLength(10);
  });

  it('every control has a label', async () => {
    await mount(page(fakeActivity([pageOf([])])));
    for (const control of host.querySelectorAll('select, input')) {
      expect(host.querySelector(`label[for="${control.id}"]`), control.id).not.toBeNull();
    }
  });

  it('changing a filter reloads from the first page with that filter', async () => {
    const a = fakeActivity([pageOf([row('member_added')])]);
    await mount(page(a));
    expect(a.page).toHaveBeenCalledTimes(1);
    await choose(m('[data-testid=activity-filter-person]'), id(2));
    expect(a.page).toHaveBeenLastCalledWith(GYM_ID, { actor: id(2) });
    await choose(m('[data-testid=activity-filter-member]'), id(3));
    expect(a.page).toHaveBeenLastCalledWith(GYM_ID, { actor: id(2), target: id(3) });
    await choose(m('[data-testid=activity-filter-kind]'), 'templates');
    expect(a.page).toHaveBeenLastCalledWith(GYM_ID, { actor: id(2), target: id(3), kinds: ['template_created', 'template_updated', 'template_deleted'] });
    await choose(m('[data-testid=activity-filter-from]'), '2026-12-01');
    await choose(m('[data-testid=activity-filter-to]'), '2026-12-05');
    const last = a.page.mock.calls.at(-1)?.[1] as { from: Date; to: Date };
    expect(last.from.getTime()).toBe(new Date(2026, 11, 1).getTime());
    expect(last.to.getTime()).toBe(new Date(2026, 11, 5, 23, 59, 59, 999).getTime());
    expect(a.page).toHaveBeenCalledTimes(6);
  });

  it('a value that is not a group is treated as no filter', async () => {
    const a = fakeActivity([pageOf([])]);
    await mount(page(a));
    await choose(m<HTMLSelectElement>('[data-testid=activity-filter-kind]'), 'plans');
    await choose(m<HTMLSelectElement>('[data-testid=activity-filter-kind]'), '');
    expect(a.page).toHaveBeenLastCalledWith(GYM_ID, {});
  });
});
