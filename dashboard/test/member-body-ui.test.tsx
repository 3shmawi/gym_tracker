/* eslint-disable @typescript-eslint/no-unnecessary-type-parameters */
import type { ComponentChildren } from 'preact';
import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { failed, ok } from '../src/core/result';
import type { Lang } from '../src/core/prefs';
import type { ManagedGym } from '../src/gyms/gyms';
import { ALL_PERMISSIONS, type Permission } from '../src/gyms/permissions';
import { I18nContext, makeI18n } from '../src/i18n';
import type { BodyData, BodyDraft, BodyEntry, BodyPhoto, BodyRepository } from '../src/members/body';
import type { Member, MembersRepository } from '../src/members/members';
import { MemberPage } from '../src/pages/MemberPage';
import { MemberBody } from '../src/ui/MemberBody';

const GYM_ID = 'b0000000-0000-4000-8000-000000000001';
const MEMBER = 'a0000000-0000-4000-8000-000000000003';
const PERSON = 'f0000000-0000-4000-8000-000000000009';
const id = (n: number) => `c0000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const DAY = 86_400_000;
const ago = (days: number) => new Date(Date.now() - days * DAY);

const gym = (role: 'owner' | 'captain' = 'owner', permissions: ReadonlySet<Permission> = ALL_PERMISSIONS): ManagedGym => ({ id: GYM_ID, name: 'Power Gym', role, permissions, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'gym', memberCount: 5 });
const member = (over: Partial<Member> = {}): Member => ({ id: MEMBER, name: 'Ahmed Samir', role: 'trainee', status: 'active', permissions: { editTargets: false, editPlan: false, buildOwnPlan: false }, joinedAt: new Date('2026-10-12T10:00:00Z'), endedAt: null, createdAt: new Date('2026-10-01T10:00:00Z'), staffPermissions: null, allTrainees: null, invite: { state: 'none' }, ...over });

const entry = (n: number, days: number, over: Partial<BodyEntry> = {}): BodyEntry => ({ id: id(n), measuredAt: ago(days), kind: 'manual', source: 'self', values: { weight_kg: 84.2 }, note: null, ...over });
const ENTRIES: BodyEntry[] = [
  entry(1, 120, { values: { weight_kg: 88, waist_cm: 95 } }),
  entry(2, 20, { values: { weight_kg: 84.2 } }),
  entry(3, 2, { source: 'gym', kind: 'inbody', values: { weight_kg: 81, body_fat_pct: 18.5, bmr_kcal: 1800 }, note: 'After Ramadan' }),
  entry(4, 1, { source: 'gym', values: { weight_kg: 80.5 } }),
];

interface Fake {
  repo: BodyRepository;
  entriesFor: ReturnType<typeof vi.fn>;
  save: ReturnType<typeof vi.fn>;
  remove: ReturnType<typeof vi.fn>;
  photosFor: ReturnType<typeof vi.fn>;
  signedPhotoUrl: ReturnType<typeof vi.fn>;
}
const photoRow = (n: number, entryId: string, pose: BodyPhoto['pose'] = 'front'): BodyPhoto => ({ id: id(100 + n), personId: PERSON, entryId, pose, createdAt: ago(1) });
function fake(data: BodyData = { shared: true, photos: false, entries: ENTRIES }, over: Partial<Record<keyof Omit<Fake, 'repo'>, unknown>> = {}): Fake {
  const f = {
    entriesFor: vi.fn(() => Promise.resolve(ok(data))),
    save: vi.fn(() => Promise.resolve(ok(undefined))),
    remove: vi.fn(() => Promise.resolve(ok(undefined))),
    photosFor: vi.fn(() => Promise.resolve(ok([photoRow(1, id(3)), photoRow(2, id(3), 'side')]))),
    signedPhotoUrl: vi.fn((_p: string, photo: string) => Promise.resolve(ok(`https://abcdefghijklmnopqrst.supabase.co/storage/v1/object/sign/body-photos/${PERSON}/${photo}.jpg?token=t`))),
    ...over,
  } as Omit<Fake, 'repo'>;
  return { ...f, repo: f as unknown as BodyRepository };
}

let host: HTMLElement;
beforeEach(() => {
  host = document.createElement('div');
  document.body.appendChild(host);
});
afterEach(async () => {
  await act(() => { render(null, host); });
  host.remove();
  vi.restoreAllMocks();
});
const flush = () => act(async () => { await Promise.resolve(); await Promise.resolve(); });
const settle = () => act(async () => { for (let i = 0; i < 4; i++) await new Promise((r) => setTimeout(r, 5)); });

async function mount(node: ComponentChildren, lang: Lang = 'en') {
  await act(() => {
    render(null, host);
    render(<I18nContext.Provider value={makeI18n(lang)}>{node}</I18nContext.Provider>, host);
  });
  await flush();
}
const q = <T extends Element>(selector: string) => host.querySelector<T>(selector);
function m<T extends Element>(selector: string): T {
  const el = host.querySelector<T>(selector);
  if (!el) throw new Error(`missing ${selector}`);
  return el;
}
const all = (selector: string) => [...host.querySelectorAll<HTMLElement>(selector)];
const text = () => host.textContent;
const button = (label: string | RegExp) => {
  const found = all('button').find((b) => (typeof label === 'string' ? b.textContent === label || b.getAttribute('aria-label') === label : label.test(b.textContent) || label.test(b.getAttribute('aria-label') ?? '')));
  if (!found) throw new Error(`no button ${String(label)}`);
  return found as HTMLButtonElement;
};
async function click(el: Element) {
  await act(() => { (el as HTMLElement).click(); });
  await flush();
}
async function type(el: HTMLInputElement, value: string) {
  await act(() => {
    el.value = value;
    el.dispatchEvent(new Event('input', { bubbles: true }));
  });
}
const submit = async () => {
  await act(() => { m<HTMLFormElement>('[role=dialog] form').dispatchEvent(new Event('submit', { bubbles: true, cancelable: true })); });
  await flush();
};
const field = (key: string) => m<HTMLInputElement>(`#body-${key}`);
const body = (f: Fake, g = gym(), mem = member()) => <MemberBody gym={g} member={mem} body={f.repo} />;

describe('MemberBody: not shared', () => {
  it('explains how the member turns it on, and shows no data and no form', async () => {
    const f = fake({ shared: false, photos: false, entries: [] });
    await mount(body(f));
    expect(text()).toContain("Ahmed Samir hasn't shared body measurements with the gym. They can turn it on in the app: Body → Share with Power Gym.");
    expect(q('svg[role=img]')).toBeNull();
    expect(q('table')).toBeNull();
    expect(all('button')).toHaveLength(0);
    expect(f.photosFor).not.toHaveBeenCalled();
  });
  it('says so in Arabic', async () => {
    await mount(body(fake({ shared: false, photos: false, entries: [] })), 'ar');
    expect(text()).toContain('مشاركش قياسات جسمه مع الجيم');
    expect(text()).toContain('الجسم ← شارك مع Power Gym');
  });
});

describe('MemberBody: shared', () => {
  it('loads for this membership only', async () => {
    const f = fake();
    await mount(body(f));
    expect(f.entriesFor).toHaveBeenCalledWith(MEMBER);
    expect(m('h2#s-body').textContent).toBe('Body');
  });
  it('offers only the metrics that have data, weight first, and charts weight', async () => {
    await mount(body(fake()));
    const chips = all('.chips .chip').map((c) => c.textContent);
    expect(chips).toEqual(['Weight', 'Body fat', 'Waist', 'BMR']);
    expect(m<HTMLElement>('.chips .chip').getAttribute('aria-pressed')).toBe('true');
    expect(all('.seg button').map((b) => b.textContent)).toEqual(['1M', '3M', '1Y', 'All']);
    expect(m('.seg button.on').textContent).toBe('3M');
  });
  it('names the chart with a text summary and shows latest and change in a neutral style', async () => {
    await mount(body(fake()));
    expect(m('svg[role=img]').getAttribute('aria-label')).toBe('Weight, 3 months: from 84.2 kg to 80.5 kg');
    expect(text()).toContain('80.5 kg');
    expect(text()).toContain('−3.7 kg');
    expect(q('.stats .good, .stats .bad, .stats .ok, .stats .err')).toBeNull();
    await click(button('1M'));
    expect(m('svg[role=img]').getAttribute('aria-label')).toBe('Weight, 1 month: from 84.2 kg to 80.5 kg');
    await click(button('All'));
    expect(m('svg[role=img]').getAttribute('aria-label')).toBe('Weight, all time: from 88 kg to 80.5 kg');
    expect(text()).toContain('−7.5 kg');
  });
  it('switches the chart with a chip, and says so when a range has no points', async () => {
    await mount(body(fake()));
    await click(button('Waist'));
    expect(text()).toContain('No Waist measurements in 3 months.');
    expect(q('svg[role=img]')).toBeNull();
    await click(button('All'));
    expect(m('svg[role=img]').getAttribute('aria-label')).toBe('Waist, all time: 95 cm');
    await click(button('Body fat'));
    expect(m('svg[role=img]').getAttribute('aria-label')).toBe('Body fat, all time: 18.5%');
  });
  it('mirrors the time axis in Arabic and names the chart in Arabic', async () => {
    await mount(body(fake()));
    const x = () => all('circle.dot').map((c) => Number(c.getAttribute('cx')));
    const ltr = x();
    expect(ltr).toEqual([...ltr].sort((a, b) => a - b));
    await mount(body(fake()), 'ar');
    const rtl = x();
    expect(rtl).toEqual([...rtl].sort((a, b) => b - a));
    expect(m('svg[role=img]').getAttribute('aria-label')).toBe('الوزن، 3 شهور: من 84.2 كجم إلى 80.5 كجم');
  });
  it('lists the entries newest first, with the source, and edit and delete only on gym entries', async () => {
    await mount(body(fake()));
    const rows = all('table tbody tr');
    expect(rows).toHaveLength(4);
    expect(rows[0]?.textContent).toContain('80.5 kg');
    expect(rows[1]?.textContent).toContain('Gym · InBody');
    expect(rows[1]?.textContent).toContain('After Ramadan');
    expect(rows[1]?.textContent).toContain('1,800 kcal');
    expect(rows[0]?.querySelector('.badge')?.textContent).toBe('Gym');
    expect(rows[2]?.querySelector('.badge')?.textContent).toBe('Member');
    expect(rows[0]?.querySelectorAll('button')).toHaveLength(2);
    expect(rows[1]?.querySelectorAll('button')).toHaveLength(2);
    expect(rows[2]?.querySelectorAll('button')).toHaveLength(0);
    expect(rows[3]?.querySelectorAll('button')).toHaveLength(0);
    expect(all('table th[scope=col]').length).toBeGreaterThan(5);
  });
  it('shows notes and names as plain text', async () => {
    const f = fake({ shared: true, photos: false, entries: [entry(1, 1, { source: 'gym', note: '<img src=x onerror=alert(1)>' })] });
    await mount(body(f, gym(), member({ name: '<b>Hacker</b>' })));
    expect(q('table img')).toBeNull();
    expect(q('table b')).toBeNull();
    expect(text()).toContain('<img src=x onerror=alert(1)>');
  });
  it('has an empty state with the add button', async () => {
    await mount(body(fake({ shared: true, photos: false, entries: [] })));
    expect(text()).toContain('No measurements yet');
    expect(q('table')).toBeNull();
    expect(button('Add measurement').disabled).toBe(false);
  });
});

describe('MemberBody: states', () => {
  it('shows loading, then an error with retry', async () => {
    let calls = 0;
    const f = fake(undefined, { entriesFor: vi.fn(() => Promise.resolve(++calls === 1 ? failed({ kind: 'server' }) : ok({ shared: true, photos: false, entries: ENTRIES }))) });
    await mount(body(f));
    expect(text()).toContain('Something went wrong');
    await click(button('Try again'));
    expect(q('table')).not.toBeNull();
    expect(calls).toBe(2);
  });
  it('says offline when the request never arrived', async () => {
    await mount(body(fake(undefined, { entriesFor: vi.fn(() => Promise.resolve(failed({ kind: 'offline' }))) })));
    expect(m('.state .sub').textContent).toMatch(/offline|connection/i);
  });
  it('says forbidden quietly, with no retry', async () => {
    await mount(body(fake(undefined, { entriesFor: vi.fn(() => Promise.resolve(failed({ kind: 'forbidden', reason: 'forbidden' }))) })));
    expect(text()).toContain("You can't make this change");
    expect(all('button')).toHaveLength(0);
  });
  it('disables adding and changing while the browser is offline', async () => {
    const spy = vi.spyOn(window.navigator, 'onLine', 'get').mockReturnValue(false);
    await mount(body(fake()));
    expect(button('Add measurement').disabled).toBe(true);
    expect(button(/Edit the measurement/).disabled).toBe(true);
    expect(text()).toContain('You are offline');
    spy.mockRestore();
  });
  it('reloads quietly when the page bumps the refresh key, keeping what is shown on a failure', async () => {
    const f = fake();
    const tree = (key: number) => <MemberBody gym={gym()} member={member()} body={f.repo} refreshKey={key} />;
    const again = (key: number) => act(() => { render(<I18nContext.Provider value={makeI18n('en')}>{tree(key)}</I18nContext.Provider>, host); });
    await mount(tree(0));
    await settle();
    expect(f.entriesFor).toHaveBeenCalledTimes(1);
    expect(q('table')).not.toBeNull();
    f.entriesFor.mockResolvedValueOnce(failed({ kind: 'server' }));
    await again(1);
    await settle();
    expect(f.entriesFor).toHaveBeenCalledTimes(2);
    expect(q('table')).not.toBeNull();
    f.entriesFor.mockResolvedValueOnce(ok({ shared: true, photos: false, entries: [entry(9, 1, { values: { weight_kg: 70 } })] }));
    await again(2);
    await settle();
    expect(all('table tbody tr')).toHaveLength(1);
  });
});

describe('MemberBody: the add form', () => {
  const open = async (f = fake(), lang: Lang = 'en') => {
    await mount(body(f), lang);
    await click(button(lang === 'ar' ? 'ضيف قياس' : 'Add measurement'));
  };
  const today = () => (m<HTMLInputElement>('#body-date')).value;

  it('opens a dialog with the date today, weight first, the two groups and the metric-units hint', async () => {
    await open();
    expect(q('[role=dialog][aria-modal=true]')).not.toBeNull();
    expect(today()).toMatch(/^\d{4}-\d{2}-\d{2}$/);
    expect(m('#body-date').getAttribute('max')).toBe(today());
    expect(m('label[for=body-weight_kg]').textContent).toBe('Weight (kg)');
    expect(all('details summary').map((s) => s.textContent)).toEqual(['More measurements', 'InBody numbers']);
    expect(text()).toContain('Metric units only on the web');
    expect(all('[role=dialog] input').every((i) => i.id === '' || host.querySelector(`label[for=${i.id}]`) !== null)).toBe(true);
    expect(document.activeElement?.id).toBe('body-weight_kg');
  });
  it('cannot save with nothing, and sends nothing', async () => {
    const f = fake();
    await open(f);
    await submit();
    expect(text()).toContain('Enter at least one measurement.');
    expect(f.save).not.toHaveBeenCalled();
  });
  it('shows an inline error for each kind of bad input, and sends nothing', async () => {
    const f = fake();
    await open(f);
    const cases: [string, string, string][] = [
      ['weight_kg', 'abc', 'Use a plain number like 82.5.'],
      ['weight_kg', '-5', 'Use a plain number like 82.5.'],
      ['weight_kg', '1e9', 'Use a plain number like 82.5.'],
      ['weight_kg', '<script>alert(1)</script>', 'Use a plain number like 82.5.'],
      ['weight_kg', '9999999', 'Between 20 and 400.'],
      ['weight_kg', '0', 'Between 20 and 400.'],
      ['weight_kg', '82.1234', 'At most 3 decimal places.'],
      ['body_fat_pct', '20.55', 'At most 1 decimal places.'],
      ['visceral_fat', '12.5', 'A whole number, without decimals.'],
      ['inbody_score', '101', 'Between 0 and 100.'],
    ];
    for (const [key, value, message] of cases) {
      await type(field('weight_kg'), '');
      await type(field(key), value);
      await submit();
      const error = m(`#body-${key}-err`);
      expect(error.textContent, `${key}=${value}`).toBe(message);
      expect(field(key).getAttribute('aria-invalid')).toBe('true');
      expect(field(key).getAttribute('aria-describedby')).toBe(`body-${key}-err`);
      await type(field(key), '');
    }
    expect(f.save).not.toHaveBeenCalled();
  });
  it('refuses a future date, a date before 2015 and an empty date', async () => {
    const f = fake();
    await open(f);
    await type(field('weight_kg'), '80');
    for (const bad of ['2999-01-01', '2014-12-31', '']) {
      await type(m<HTMLInputElement>('#body-date'), bad);
      await submit();
      expect(text(), bad).toContain('Pick a date from 2015 up to today.');
    }
    expect(f.save).not.toHaveBeenCalled();
  });
  it('refuses a note of 10,000 characters and one with a control character', async () => {
    const f = fake();
    await open(f);
    await type(field('weight_kg'), '80');
    await type(m<HTMLInputElement>('#body-note'), 'x'.repeat(10_000));
    await submit();
    expect(m('#body-note-err').textContent).toContain('Up to 200 characters');
    await type(m<HTMLInputElement>('#body-note'), 'a\u0000b');
    await submit();
    expect(q('#body-note-err')).not.toBeNull();
    expect(f.save).not.toHaveBeenCalled();
  });
  it('accepts Arabic-Indic digits and a comma or Arabic decimal separator, and sends a gym draft', async () => {
    const f = fake();
    await open(f);
    await type(field('weight_kg'), '٨٢٫٥');
    await type(field('body_fat_pct'), '18,5');
    await type(m<HTMLInputElement>('#body-note'), '  <b>morning</b>  ');
    await submit();
    expect(f.save).toHaveBeenCalledTimes(1);
    const [membershipId, draft] = f.save.mock.calls[0] as [string, BodyDraft];
    expect(membershipId).toBe(MEMBER);
    expect(draft.values).toEqual({ weight_kg: 82.5, body_fat_pct: 18.5 });
    expect(draft.note).toBe('<b>morning</b>');
    expect(draft.id).toMatch(/^[0-9a-f-]{36}$/);
    expect(draft.measuredAt.toISOString()).toMatch(/T12:00:00\.000Z$/);
    // closed, confirmed, and the numbers reloaded
    expect(q('[role=dialog]')).toBeNull();
    expect(text()).toContain('Measurement saved.');
    expect(f.entriesFor).toHaveBeenCalledTimes(2);
  });
  it('marks InBody numbers in the draft by sending them as values (the kind follows from them)', async () => {
    const f = fake();
    await open(f);
    await type(field('bmr_kcal'), '1800');
    expect(text()).toContain('Saved as an InBody measurement.');
    await submit();
    expect((f.save.mock.calls[0] as [string, BodyDraft])[1].values).toEqual({ bmr_kcal: 1800 });
  });
  it('keeps the same entry id when a failed save is tried again', async () => {
    const f = fake(undefined, { save: vi.fn().mockResolvedValueOnce(failed({ kind: 'server' })).mockResolvedValue(ok(undefined)) });
    await open(f);
    await type(field('weight_kg'), '80');
    await submit();
    expect(m('[role=dialog] .banner.err').textContent).toContain('went wrong');
    await submit();
    const ids = (f.save.mock.calls as [string, BodyDraft][]).map((c) => c[1].id);
    expect(ids[0]).toBe(ids[1]);
    expect(q('[role=dialog]')).toBeNull();
  });
  it('says each server refusal in words, without the server text', async () => {
    for (const [failure, expected] of [
      [{ kind: 'invalid', reason: 'invalid_body_entry' }, 'The measurement was not accepted'],
      [{ kind: 'invalid', reason: 'too_many_body_entries' }, 'limit of 5,000'],
      [{ kind: 'forbidden', reason: 'forbidden' }, "You can't make this change"],
    ] as const) {
      const f = fake(undefined, { save: vi.fn(() => Promise.resolve(failed(failure))) });
      await open(f);
      await type(field('weight_kg'), '80');
      await submit();
      expect(m('[role=dialog] .banner.err').textContent).toContain(expected);
    }
  });
  it('closes and reloads when the member stopped sharing (not_shared)', async () => {
    const f = fake(undefined, { save: vi.fn(() => Promise.resolve(failed({ kind: 'forbidden', reason: 'not_shared' }))) });
    await open(f);
    await type(field('weight_kg'), '80');
    await submit();
    expect(q('[role=dialog]')).toBeNull();
    expect(f.entriesFor).toHaveBeenCalledTimes(2);
  });
  it('Cancel and Escape close it without saving', async () => {
    const f = fake();
    await open(f);
    await click(button('Cancel'));
    expect(q('[role=dialog]')).toBeNull();
    await click(button('Add measurement'));
    await act(() => { document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' })); });
    expect(q('[role=dialog]')).toBeNull();
    expect(f.save).not.toHaveBeenCalled();
  });
  it('reads in Arabic, right to left friendly', async () => {
    await open(fake(), 'ar');
    expect(m('#body-form-title').textContent).toBe('ضيف قياس للجسم');
    expect(all('details summary').map((s) => s.textContent)).toEqual(['قياسات تانية', 'أرقام InBody']);
    expect(m('label[for=body-weight_kg]').textContent).toBe('الوزن (كجم)');
    expect(m('#body-weight_kg').getAttribute('dir')).toBe('ltr');
  });
});

describe('MemberBody: change and delete a gym entry', () => {
  it('opens the form filled in, and saves under the same id', async () => {
    const f = fake();
    await mount(body(f));
    const row = all('table tbody tr')[1] as HTMLElement;
    await click(row.querySelector('button') as HTMLButtonElement);
    expect(m('#body-form-title').textContent).toBe('Edit the measurement');
    expect(field('weight_kg').value).toBe('81');
    expect(field('body_fat_pct').value).toBe('18.5');
    expect(field('bmr_kcal').value).toBe('1800');
    expect(m<HTMLInputElement>('#body-note').value).toBe('After Ramadan');
    expect(m('details[open]')).not.toBeNull();
    await type(field('weight_kg'), '80,4');
    await submit();
    const [, draft] = f.save.mock.calls[0] as [string, BodyDraft];
    expect(draft.id).toBe(id(3));
    expect(draft.values).toEqual({ weight_kg: 80.4, body_fat_pct: 18.5, bmr_kcal: 1800 });
    expect(draft.measuredAt).toEqual(ENTRIES[2]?.measuredAt);
  });
  it('asks before deleting, then deletes that entry only', async () => {
    const f = fake();
    await mount(body(f));
    await click(button(/Delete the measurement of/));
    expect(m('#body-del-title').textContent).toBe('Delete this measurement?');
    expect(f.remove).not.toHaveBeenCalled();
    await click(button('Cancel'));
    expect(f.remove).not.toHaveBeenCalled();
    await click(button(/Delete the measurement of/));
    await click(all('[role=dialog] button').find((b) => b.textContent === 'Delete') as HTMLButtonElement);
    expect(f.remove).toHaveBeenCalledWith(MEMBER, id(4));
    expect(text()).toContain('Measurement deleted.');
    expect(f.entriesFor).toHaveBeenCalledTimes(2);
  });
  it('shows a refused delete as an alert and keeps the list', async () => {
    const f = fake(undefined, { remove: vi.fn(() => Promise.resolve(failed({ kind: 'forbidden', reason: 'forbidden' }))) });
    await mount(body(f));
    await click(button(/Delete the measurement of/));
    await click(all('[role=dialog] button').find((b) => b.textContent === 'Delete') as HTMLButtonElement);
    expect(m('[role=alert]').textContent).toContain("You can't make this change");
    expect(all('table tbody tr')).toHaveLength(4);
  });
});

describe('MemberBody: photos', () => {
  const sharedWithPhotos = (): Fake => fake({ shared: true, photos: true, entries: ENTRIES });
  it('shows no photos block when photos are not shared', async () => {
    await mount(body(fake()));
    expect(text()).not.toContain('Show photos');
  });
  it('fetches nothing until the button is clicked, then signs each photo and shows images only', async () => {
    const f = sharedWithPhotos();
    await mount(body(f));
    expect(f.photosFor).not.toHaveBeenCalled();
    expect(f.signedPhotoUrl).not.toHaveBeenCalled();
    expect(q('img')).toBeNull();
    await click(button('Show photos'));
    expect(f.photosFor).toHaveBeenCalledTimes(1);
    expect((f.photosFor.mock.calls[0] as [string[]])[0]).toEqual(ENTRIES.map((e) => e.id));
    expect(f.signedPhotoUrl).toHaveBeenCalledTimes(2);
    expect(f.signedPhotoUrl).toHaveBeenCalledWith(PERSON, id(101));
    const imgs = all('img');
    expect(imgs).toHaveLength(2);
    expect(imgs[0]?.getAttribute('src')).toContain('/storage/v1/object/sign/body-photos/');
    expect(imgs[0]?.getAttribute('alt')).toMatch(/^Front photo, /);
    expect(imgs[0]?.getAttribute('referrerpolicy')).toBe('no-referrer');
    expect(q('a[href]')).toBeNull();
    expect(q('[download]')).toBeNull();
    expect(all('.photo-day h4')).toHaveLength(1);
  });
  it('hides them again, dropping the URLs', async () => {
    const f = sharedWithPhotos();
    await mount(body(f));
    await click(button('Show photos'));
    await click(button('Hide photos'));
    expect(q('img')).toBeNull();
    expect(button('Show photos')).toBeTruthy();
  });
  it('says when there are none, and when a photo cannot be signed', async () => {
    const none = sharedWithPhotos();
    none.photosFor.mockResolvedValue(ok([]));
    await mount(body(none));
    await click(button('Show photos'));
    expect(text()).toContain('No photos yet.');
    const partly = sharedWithPhotos();
    partly.signedPhotoUrl.mockResolvedValueOnce(failed({ kind: 'forbidden' }));
    await mount(body(partly));
    await click(button('Show photos'));
    expect(all('img')).toHaveLength(1);
    expect(text()).toContain('could not be loaded');
  });
  it('shows an error with a way to try again when the list fails', async () => {
    const f = sharedWithPhotos();
    f.photosFor.mockResolvedValueOnce(failed({ kind: 'server' }));
    await mount(body(f));
    await click(button('Show photos'));
    expect(m('[role=alert]').textContent).toContain('went wrong');
    await click(button('Show photos'));
    expect(all('img')).toHaveLength(2);
  });
});

/** A whole page loads its list on its own clock; what it then mounts runs its effects on the next frame. */
async function mountPage(node: ComponentChildren) {
  await mount(node);
  await act(async () => { await new Promise((r) => setTimeout(r, 250)); });
}

describe('MemberPage: who sees the Body section', () => {
  const page = (f: Fake, g: ManagedGym, mem: Member) => {
    const members = { list: vi.fn(() => Promise.resolve(ok([mem]))), deskLink: vi.fn(() => Promise.resolve(ok(null))) } as unknown as MembersRepository;
    return <MemberPage gym={g} memberId={mem.id} members={members} loadLogo={() => Promise.resolve(null)} body={f.repo} />;
  };
  it('shows it to the owner for an active trainee', async () => {
    const f = fake();
    await mountPage(page(f, gym('owner'), member()));
    expect(q('#s-body')).not.toBeNull();
    expect(f.entriesFor).toHaveBeenCalledTimes(1);
  });
  it('shows it to a captain with members_body, not to one without it, and does not even ask the server', async () => {
    const withBody = fake();
    await mountPage(page(withBody, gym('captain', new Set<Permission>(['members_view', 'members_body'])), member()));
    expect(withBody.entriesFor).toHaveBeenCalledTimes(1);
    expect(q('#s-body')).not.toBeNull();
    const without = fake();
    await mountPage(page(without, gym('captain', ALL_PERMISSIONS), member()));
    expect(q('h1')).not.toBeNull();
    expect(q('#s-body')).toBeNull();
    expect(without.entriesFor).not.toHaveBeenCalled();
  });
  it('is not there for an ended or waiting member, or for staff', async () => {
    for (const mem of [member({ status: 'ended' }), member({ status: 'pending' }), member({ role: 'captain', staffPermissions: ALL_PERMISSIONS }), member({ role: 'owner' })]) {
      const f = fake();
      await mountPage(page(f, gym('owner'), mem));
      expect(q('h1')).not.toBeNull();
      expect(q('#s-body'), `${mem.role}/${mem.status}`).toBeNull();
      expect(f.entriesFor).not.toHaveBeenCalled();
    }
  });
});
