/* eslint-disable @typescript-eslint/unbound-method -- the fake repository's methods are vi.fn spies */
import type { ComponentChildren } from 'preact';
import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Lang } from '../src/core/prefs';
import { failed, ok } from '../src/core/result';
import type { DeskOwnerRepository, FollowupItem, FollowupReply } from '../src/desk-owner/api';
import { FollowupPage } from '../src/desk-owner/FollowupPage';
import type { ManagedGym } from '../src/gyms/gyms';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import { I18nContext, makeI18n, messageTables } from '../src/i18n';

const GYM_ID = 'b0000000-0000-4000-8000-000000000001';
const NOW = new Date('2026-12-14T10:00:00Z');
const owner: ManagedGym = { id: GYM_ID, name: 'Power Gym', role: 'owner', permissions: ALL_PERMISSIONS, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'gym', memberCount: 5 };
const captain: ManagedGym = { ...owner, role: 'captain', permissions: new Set(['desk_reports' as const]) };

const item = (id: string, over: Partial<FollowupItem> = {}): FollowupItem => ({
  customerId: id, name: `Member ${id}`, phone: '01012345678', packageName: 'Monthly', endDate: '2026-12-16', days: 2, debt: 0, lastVisit: '2026-12-10', archived: false, deleted: false, contacted: null, ...over,
});
const reply = (rows: FollowupItem[], over: Partial<FollowupReply> = {}): FollowupReply => ({
  date: '2026-12-14', asOf: new Date('2026-12-14T09:58:00Z'), list: 'expiring', counts: { expiring: rows.length, expired: 4, debt: 2, inactive: 3 }, contacted: { expiring: 1, expired: 0, debt: 0, inactive: 0 },
  detail: { rows, total: rows.length, truncated: false, templates: { expiring: 'Hi {name}' } }, ...over,
});
const contacted = { at: new Date('2026-12-13T10:00:00Z'), staffName: 'Sara', channel: 'whatsapp' as const };

function fake(over: Partial<Record<'followupList', (...args: never[]) => unknown>> = {}): DeskOwnerRepository & { followupList: ReturnType<typeof vi.fn> } {
  const followupList = vi.fn(over.followupList ?? (() => Promise.resolve(ok(reply([item('a'), item('b', { contacted })])))));
  return { followupList } as unknown as DeskOwnerRepository & { followupList: ReturnType<typeof vi.fn> };
}

let host: HTMLElement;
beforeEach(() => {
  vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval', 'setTimeout', 'clearTimeout', 'Date'] });
  vi.setSystemTime(NOW);
  host = document.createElement('div');
  document.body.appendChild(host);
});
afterEach(async () => {
  await act(() => { render(null, host); });
  host.remove();
  vi.useRealTimers();
  vi.restoreAllMocks();
});
const flush = () => act(async () => { await Promise.resolve(); });
async function settle() {
  for (let i = 0; i < 6; i++) await flush();
}
async function mount(node: ComponentChildren, lang: Lang = 'en') {
  await act(() => {
    render(null, host);
    render(<I18nContext.Provider value={makeI18n(lang)}>{node}</I18nContext.Provider>, host);
  });
  await settle();
}
const q = (s: string) => host.querySelector<HTMLElement>(s);
const all = (s: string) => [...host.querySelectorAll<HTMLElement>(s)];
async function click(el: Element) {
  await act(() => { (el as HTMLElement).click(); });
  await settle();
}
const en = (key: keyof typeof messageTables.en) => messageTables.en[key];
const page = (repo: DeskOwnerRepository, g: ManagedGym = owner, online = true) => <FollowupPage gym={g} desk={repo} online={online} />;

describe('Follow-up page', () => {
  it('shows loading first, then the owner rows read only with the note', async () => {
    const repo = fake({ followupList: () => new Promise(() => undefined) });
    await mount(page(repo));
    expect(q('[aria-busy=true]')).not.toBeNull();
    const ready = fake();
    await mount(page(ready));
    expect(ready.followupList).toHaveBeenCalledWith(GYM_ID, 'expiring');
    expect(q('[data-testid=row-a]')).not.toBeNull();
    expect(q('[data-testid=followup-note]')?.textContent).toBe(en('fw.noteWeb'));
    expect(q('[data-testid=followup-contacted]')?.textContent).toBe('1 of 2 contacted');
    expect(q('[data-testid=row-b]')?.textContent).toContain('Sara');
    expect(host.textContent).toContain('Power Gym');
  });

  it('a WhatsApp press opens a new tab with no opener and writes nothing', async () => {
    const repo = fake();
    const open = vi.spyOn(window, 'open').mockImplementation(() => null);
    await mount(page(repo));
    await click(all('[data-testid=wa-a]')[0] as HTMLElement);
    expect(open).toHaveBeenCalledTimes(1);
    const [url, target, features] = open.mock.calls[0] ?? [];
    expect(String(url)).toBe('https://wa.me/201012345678?text=Hi%20Member%20a');
    expect(target).toBe('_blank');
    expect(features).toBe('noopener,noreferrer');
    expect(repo.followupList).toHaveBeenCalledTimes(1);
  });

  it('has no button for a landline and none for a deleted member', async () => {
    const repo = fake({ followupList: () => Promise.resolve(ok(reply([item('a', { phone: '0223456789' }), item('b', { deleted: true, name: '', phone: null })]))) });
    await mount(page(repo));
    expect(q('[data-testid=wa-a]')).toBeNull();
    expect(q('[data-testid=nomobile-a]')?.textContent).toBe(en('dk.fu.noMobile'));
    expect(q('[data-testid=wa-b]')).toBeNull();
    expect(q('[data-testid=row-b]')?.textContent).toContain(en('fw.deleted'));
  });

  it('shows names as text: markup in a name is not run', async () => {
    const repo = fake({ followupList: () => Promise.resolve(ok(reply([item('a', { name: '<img src=x onerror=alert(1)>' })]))) });
    await mount(page(repo));
    expect(q('img')).toBeNull();
    expect(q('[data-testid=row-a]')?.textContent).toContain('<img src=x');
  });

  it('switches list and asks the server for it', async () => {
    const repo = fake();
    await mount(page(repo));
    await click(q('[data-testid=list-debt]') as HTMLElement);
    expect(repo.followupList).toHaveBeenLastCalledWith(GYM_ID, 'debt');
    expect(repo.followupList).toHaveBeenCalledTimes(2);
  });

  it('opens on the list the address names (the Last week card links to Stopped coming)', async () => {
    const repo = fake();
    await mount(<FollowupPage gym={owner} desk={repo} online initialList="inactive" />);
    expect(repo.followupList).toHaveBeenCalledWith(GYM_ID, 'inactive');
    expect(repo.followupList).not.toHaveBeenCalledWith(GYM_ID, 'expiring');
    expect(q('[data-testid=list-inactive]')?.getAttribute('aria-pressed')).toBe('true');
  });

  it('the Stopped coming list shows the days since the last visit and keeps the same actions', async () => {
    const repo = fake({ followupList: (_gym: never, which: never) => Promise.resolve(ok(which === 'inactive' ? reply([item('z', { days: 12, endDate: '2026-12-30', lastVisit: '2026-12-02' })], { list: 'inactive' }) : reply([item('a')]))) });
    await mount(page(repo));
    await click(q('[data-testid=list-inactive]') as HTMLElement);
    expect(repo.followupList).toHaveBeenLastCalledWith(GYM_ID, 'inactive');
    expect(q('[data-testid=list-inactive]')?.textContent).toContain(en('dk.fu.list.inactive'));
    const row = q('[data-testid=row-z]');
    expect(row?.textContent).toContain('12 days since last visit');
    expect(q('[data-testid=wa-z]')).not.toBeNull();
    expect(q('[data-testid=followup-table] th')?.textContent).toBe(en('dk.fu.col.member'));
    expect(host.textContent).toContain(en('dk.fu.col.away'));
  });

  it('the empty Stopped coming list says so', async () => {
    const repo = fake({ followupList: () => Promise.resolve(ok(reply([], { list: 'inactive' }))) });
    await mount(page(repo));
    await click(q('[data-testid=list-inactive]') as HTMLElement);
    expect(q('[data-testid=followup-empty]')?.textContent).toContain(en('dk.fu.empty.inactive.title'));
  });

  it('filters by contacted', async () => {
    const repo = fake();
    await mount(page(repo));
    await click(q('[data-testid=show-todo]') as HTMLElement);
    expect(q('[data-testid=row-a]')).not.toBeNull();
    expect(q('[data-testid=row-b]')).toBeNull();
    await click(q('[data-testid=show-done]') as HTMLElement);
    expect(q('[data-testid=row-a]')).toBeNull();
    expect(q('[data-testid=row-b]')).not.toBeNull();
  });

  it('the empty list says so', async () => {
    const repo = fake({ followupList: () => Promise.resolve(ok(reply([]))) });
    await mount(page(repo));
    expect(q('[data-testid=followup-empty]')?.textContent).toContain(en('dk.fu.empty.expiring.title'));
    expect(q('[data-testid=followup-csv]')).toBeNull();
  });

  it('an error shows a retry that asks again', async () => {
    let n = 0;
    const repo = fake({ followupList: () => Promise.resolve(n++ === 0 ? failed({ kind: 'server' }) : ok(reply([item('a')]))) });
    await mount(page(repo));
    expect(q('[data-testid=row-a]')).toBeNull();
    const retry = all('button').find((b) => b.textContent === messageTables.en['state.retry' as keyof typeof messageTables.en] || /retry|try again/i.test(b.textContent));
    expect(retry).toBeDefined();
    await click(retry as HTMLElement);
    expect(q('[data-testid=row-a]')).not.toBeNull();
  });

  it('a server without the function says the lists are not set up', async () => {
    const repo = fake({ followupList: () => Promise.resolve(failed({ kind: 'server', reason: 'not_deployed' })) });
    await mount(page(repo));
    expect(q('[data-testid=followup-not-deployed]')).not.toBeNull();
  });

  it('offline: refresh is disabled', async () => {
    await mount(page(fake(), owner, false));
    expect((q('[data-testid=followup-refresh]') as HTMLButtonElement).disabled).toBe(true);
  });

  it('the export asks first, then downloads the cut list with its first line', async () => {
    const rows = [item('a'), item('b')];
    const repo = fake({ followupList: () => Promise.resolve(ok(reply(rows, { detail: { rows, total: 742, truncated: true, templates: {} } }))) });
    const created: Blob[] = [];
    vi.stubGlobal('URL', Object.assign(URL, { createObjectURL: (b: Blob) => { created.push(b); return 'blob:x'; }, revokeObjectURL: () => undefined }));
    await mount(page(repo));
    expect(q('[data-testid=followup-truncated]')?.textContent).toBe('Showing the first 2 of 742');
    const button = q('[data-testid=followup-csv]') as HTMLElement;
    expect(button.textContent).toBe('Export the first 2');
    await click(button);
    expect(q('[data-testid=followup-privacy]')?.textContent).toBe(en('fw.privacy'));
    expect(created).toHaveLength(0);
    await click(q('[data-testid=followup-download]') as HTMLElement);
    expect(created).toHaveLength(1);
    const text = await new Promise<string>((resolve) => {
      const reader = new FileReader();
      reader.onload = () => { resolve(typeof reader.result === 'string' ? reader.result : ''); };
      reader.readAsText(created[0] as Blob);
    });
    expect(text.replace(/^\uFEFF/, '').startsWith('# First 2 of 742 rows\r\n')).toBe(true);
    vi.unstubAllGlobals();
  });

  it('a captain gets count cards and the owner-only line, no rows, no buttons', async () => {
    const repo = fake({ followupList: () => Promise.resolve(ok(reply([], { detail: null }))) });
    await mount(page(repo, captain));
    expect(all('[data-testid^=card-]')).toHaveLength(4);
    expect(q('[data-testid=card-inactive]')?.textContent).toContain('3');
    expect(q('[data-testid=card-expired]')?.textContent).toContain('4');
    expect(q('[data-testid=followup-owner-only]')?.textContent).toBe(en('fw.captainOnly'));
    expect(q('table')).toBeNull();
    expect(q('[data-testid=followup-csv]')).toBeNull();
    expect(host.querySelectorAll('button[data-testid^=wa-]')).toHaveLength(0);
  });

  it('works in Arabic', async () => {
    await mount(page(fake()), 'ar');
    expect(q('h1')?.textContent).toBe(messageTables.ar['fw.title']);
  });
});
