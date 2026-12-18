/* eslint-disable @typescript-eslint/unbound-method -- the fake repository's methods are vi.fn spies */
import type { SupabaseClient } from '@supabase/supabase-js';
import type { ComponentChildren } from 'preact';
import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { routeAllowed } from '../src/app/access';
import { failed, ok } from '../src/core/result';
import { DeskOwnerRepository, toMemberRequest, toPayOptions, toPayOptionsAnswer, toRequestAnswer, toRequestsPage, type MemberRequest, type PayOptions } from '../src/desk-owner/api';
import { PayOptionsCard, badField } from '../src/desk-owner/PayOptionsCard';
import { RequestsPage, requestWaLink } from '../src/desk-owner/RequestsPage';
import { cleanRequestText } from '../src/desk-owner/requestText';
import type { ManagedGym } from '../src/gyms/gyms';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import { I18nContext, makeI18n, messageTables } from '../src/i18n';

const GYM_ID = 'b0000000-0000-4000-8000-000000000001';
const ID = '0b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c11';
const AT = '2026-12-13T10:15:00.123456+00:00';
const owner: ManagedGym = { id: GYM_ID, name: 'Power Gym', role: 'owner', permissions: ALL_PERMISSIONS, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'gym', memberCount: 5 };

const raw = (over: Record<string, unknown> = {}) => ({ id: ID, kind: 'renew', status: 'pending', created_at: AT, name: 'Sara Ali', phone: '01012345678', package_name: 'Monthly', price: 50000, method: 'transfer', payer: 'Sara', reference: 'ABC-1', ...over });
const req = (over: Record<string, unknown> = {}): MemberRequest => toMemberRequest(raw(over));

function repoFake() {
  const rpc = vi.fn((...[,]: [string, Record<string, unknown>]) => Promise.resolve({ data: null, error: null }));
  return { rpc, repo: new DeskOwnerRepository({ rpc } as unknown as SupabaseClient) };
}
const answer = (rpc: ReturnType<typeof repoFake>['rpc'], data: unknown) => rpc.mockResolvedValueOnce({ data: data as null, error: null });

describe('member request replies', () => {
  it('parses a request and keeps the cursor and the dates', () => {
    const r = req({ reference_seen_on: '2026-01-05', closed_at: AT });
    expect(r).toMatchObject({ id: ID, kind: 'renew', status: 'pending', price: 50000, method: 'transfer', payer: 'Sara', reference: 'ABC-1', referenceSeenOn: '2026-01-05', cursor: AT });
    expect(r.createdAt).toEqual(new Date(AT));
    expect(r.closedAt).toEqual(new Date(AT));
  });
  it('refuses unknown kinds, statuses, ids and dates, and a bad page', () => {
    for (const bad of [{ kind: 'x' }, { status: 'nope' }, { id: 'not-an-id' }, { created_at: 5 }, { reference_seen_on: 'yesterday' }]) expect(() => toMemberRequest(raw(bad)), JSON.stringify(bad)).toThrow();
    expect(() => toRequestsPage({ items: 'x', more: false })).toThrow();
    expect(toRequestsPage({ items: [raw()], more: true })).toMatchObject({ more: true, items: [{ id: ID }] });
  });
  it('parses the answers', () => {
    expect(toRequestAnswer({ ok: true })).toEqual({ ok: true });
    expect(toRequestAnswer({ ok: false, error: 'already_decided' })).toEqual({ ok: false, error: 'already_decided' });
    expect(() => toRequestAnswer({ ok: false, error: 'weird' })).toThrow();
    expect(toPayOptionsAnswer({ ok: false, error: 'bad_wallet' })).toEqual({ ok: false, error: 'bad_wallet' });
    expect(toPayOptions({ instapay: 'a@b', wallet: null, note: '', renew_enabled: true, freeze_enabled: false })).toMatchObject({ instapay: 'a@b', wallet: null, renewEnabled: true, freezeEnabled: false });
  });
  it('cleans a reason: hidden characters and runs of spaces go, empty and long are refused', () => {
    expect(cleanRequestText(`  a${String.fromCharCode(0x202e)}  b\n c `)).toBe('a b c');
    expect(cleanRequestText('   ')).toBeNull();
    expect(cleanRequestText('x'.repeat(201))).toBeNull();
    expect(cleanRequestText('x'.repeat(200))).toHaveLength(200);
    expect(cleanRequestText(5)).toBeNull();
  });
});

describe('DeskOwnerRepository requests', () => {
  it('lists, counts, decides and closes through the right functions', async () => {
    const { rpc, repo } = repoFake();
    answer(rpc, { items: [], more: false });
    expect((await repo.requests(GYM_ID, 'open')).ok).toBe(true);
    expect(rpc).toHaveBeenLastCalledWith('member_requests_list', { p_gym_id: GYM_ID, p_filter: 'open', p_before: null });
    answer(rpc, 4);
    expect(await repo.requestsOpenCount(GYM_ID)).toEqual(ok(4));
    answer(rpc, { ok: true });
    await repo.decideRequest(ID, 'decline', '  Not received  ');
    expect(rpc).toHaveBeenLastCalledWith('member_request_decide', { p_id: ID, p_decision: 'decline', p_text: 'Not received' });
    answer(rpc, { ok: true });
    await repo.decideRequest(ID, 'accept', 'ignored');
    expect(rpc).toHaveBeenLastCalledWith('member_request_decide', { p_id: ID, p_decision: 'accept', p_text: null });
    answer(rpc, { ok: true });
    await repo.closeRequest(ID, 'Called');
    expect(rpc).toHaveBeenLastCalledWith('member_request_close', { p_id: ID, p_note: 'Called' });
  });
  it('sends nothing for hostile input', async () => {
    const { rpc, repo } = repoFake();
    expect((await repo.decideRequest(ID, 'decline', '')).ok).toBe(false);
    expect((await repo.decideRequest(ID, 'decline', 'x'.repeat(201))).ok).toBe(false);
    expect((await repo.decideRequest('1; drop table', 'accept')).ok).toBe(false);
    expect((await repo.decideRequest(ID, 'delete' as 'accept')).ok).toBe(false);
    expect((await repo.closeRequest(ID, '  ')).ok).toBe(false);
    expect((await repo.requests('nope', 'open')).ok).toBe(false);
    expect((await repo.requests(GYM_ID, 'all' as 'open')).ok).toBe(false);
    expect((await repo.requests(GYM_ID, 'open', "2026'; --")).ok).toBe(false);
    expect(rpc).not.toHaveBeenCalled();
  });
  it('saves the pay options as the server names them', async () => {
    const { rpc, repo } = repoFake();
    answer(rpc, { ok: true });
    const options: PayOptions = { instapay: 'a@b', wallet: null, note: null, renewEnabled: true, freezeEnabled: false };
    await repo.setPayOptions(GYM_ID, options);
    expect(rpc).toHaveBeenLastCalledWith('gym_pay_options_set', { p_gym_id: GYM_ID, p_instapay: 'a@b', p_wallet: null, p_note: null, p_renew_enabled: true, p_freeze_enabled: false });
  });
});

describe('access and links', () => {
  it('the Requests page is the owner\'s only', () => {
    const route = { name: 'requests', gymId: GYM_ID } as const;
    expect(routeAllowed(route, { role: 'owner', permissions: new Set() })).toBe(true);
    expect(routeAllowed(route, { role: 'captain', permissions: new Set(ALL_PERMISSIONS) })).toBe(false);
  });
  it('builds a wa.me link from the desk phone only, and none without a number', () => {
    const hello = (name: string, gym: string) => `Hi ${name} from ${gym}`;
    expect(requestWaLink(req(), 'Power Gym', hello)).toMatch(/^https:\/\/wa\.me\/201012345678\?text=Hi%20Sara%20Ali/);
    expect(requestWaLink(req({ phone: null }), 'Power Gym', hello)).toBeNull();
    expect(requestWaLink(req({ phone: 'javascript:alert(1)' }), 'Power Gym', hello)).toBeNull();
  });
  it('checks the pay fields like the server', () => {
    expect(badField('', '', '')).toBeNull();
    expect(badField('gym@instapay', '01012345678', 'ok')).toBeNull();
    expect(badField('https://ipn.eg/S/abc', '', '')).toBeNull();
    expect(badField('ab', '', '')).toBe('instapay');
    expect(badField('http://ipn.eg/x', '', '')).toBe('instapay');
    expect(badField('https://evil.example/x', '', '')).toBe('instapay');
    expect(badField('', '1012345678', '')).toBe('wallet');
    expect(badField('', '0101234567a', '')).toBe('wallet');
    expect(badField('', '', 'x'.repeat(201))).toBe('note');
  });
});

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
const settle = async () => { for (let i = 0; i < 6; i++) await act(async () => { await Promise.resolve(); }); };
async function mount(node: ComponentChildren) {
  await act(() => { render(<I18nContext.Provider value={makeI18n('en')}>{node}</I18nContext.Provider>, host); });
  await settle();
}
const q = (s: string) => host.querySelector<HTMLElement>(s);
const click = async (el: Element | null) => { await act(() => { (el as HTMLElement).click(); }); await settle(); };
async function type(selector: string, value: string) {
  await act(() => {
    const el = q(selector) as HTMLInputElement | HTMLTextAreaElement;
    el.value = value;
    el.dispatchEvent(new Event('input', { bubbles: true }));
  });
  await settle();
}
const en = (key: keyof typeof messageTables.en) => messageTables.en[key];

function pageRepo(over: { list?: () => unknown; decide?: () => unknown } = {}) {
  return {
    requests: vi.fn(over.list ?? (() => Promise.resolve(ok({ items: [req()], more: false })))),
    requestsOpenCount: vi.fn(() => Promise.resolve(ok(1))),
    decideRequest: vi.fn(over.decide ?? (() => Promise.resolve(ok({ ok: true })))),
    closeRequest: vi.fn(() => Promise.resolve(ok({ ok: true }))),
  } as unknown as DeskOwnerRepository & Record<'requests' | 'requestsOpenCount' | 'decideRequest' | 'closeRequest', ReturnType<typeof vi.fn>>;
}

describe('Requests page', () => {
  it('shows loading, then the request with its facts, and reports the open count', async () => {
    const onCount = vi.fn();
    await mount(<RequestsPage gym={owner} desk={pageRepo({ list: () => new Promise(() => undefined) })} online />);
    expect(q('[aria-busy=true]')).not.toBeNull();
    const repo = pageRepo();
    await mount(<RequestsPage gym={owner} desk={repo} online onCount={onCount} />);
    expect(q('h1')?.textContent).toBe(en('owr.title'));
    expect(q(`[data-testid=req-item-${ID}]`)?.textContent).toContain('ABC-1');
    expect(q(`[data-testid=req-item-${ID}]`)?.textContent).toContain('500 EGP');
    expect(onCount).toHaveBeenCalledWith(1);
  });
  it('shows the empty state and the error state with a retry', async () => {
    await mount(<RequestsPage gym={owner} desk={pageRepo({ list: () => Promise.resolve(ok({ items: [], more: false })) })} online />);
    expect(q('[data-testid=req-empty]')).not.toBeNull();
    const repo = pageRepo({ list: () => Promise.resolve(failed({ kind: 'server' })) });
    await mount(<RequestsPage gym={owner} desk={repo} online />);
    expect(q('[data-testid=req-items]')).toBeNull();
    expect(host.textContent).toContain(en('state.retry'));
  });
  it('declines only with a reason, sends it cleaned, and shows the notice', async () => {
    const repo = pageRepo();
    await mount(<RequestsPage gym={owner} desk={repo} online />);
    await click(q('[data-testid=req-decline]'));
    expect((q('[data-testid=req-submit]') as HTMLButtonElement).disabled).toBe(true);
    await type('[data-testid=req-text]', '  Not received  ');
    await click(q('[data-testid=req-submit]'));
    expect(repo.decideRequest).toHaveBeenCalledWith(ID, 'decline', '  Not received  ');
    expect(q('[data-testid=req-ok]')?.textContent).toBe(en('owr.done.decline'));
    expect(q('[role=dialog]')).toBeNull();
  });
  it('turns the answer off when offline', async () => {
    await mount(<RequestsPage gym={owner} desk={pageRepo()} online={false} />);
    expect((q('[data-testid=req-accept]') as HTMLButtonElement).disabled).toBe(true);
    expect(q(`[data-testid=req-item-${ID}]`)?.textContent).toContain(en('owr.offlineHint'));
  });
  it('says a lost race in words', async () => {
    const repo = pageRepo({ decide: () => Promise.resolve(ok({ ok: false, error: 'already_decided' })) });
    await mount(<RequestsPage gym={owner} desk={repo} online />);
    await click(q('[data-testid=req-accept]'));
    await click(q('[data-testid=req-submit]'));
    expect(q('[data-testid=req-error]')?.textContent).toBe(en('owr.err.already_decided'));
    expect(repo.requests).toHaveBeenCalledTimes(2);
  });
});

describe('Pay by transfer card', () => {
  const repoFor = (options: Partial<PayOptions> = {}, set: () => unknown = () => Promise.resolve(ok({ ok: true }))) =>
    ({
      payOptions: vi.fn(() => Promise.resolve(ok({ instapay: null, wallet: null, note: null, renewEnabled: false, freezeEnabled: false, ...options }))),
      setPayOptions: vi.fn(set),
    }) as unknown as DeskOwnerRepository & Record<'payOptions' | 'setPayOptions', ReturnType<typeof vi.fn>>;

  it('loads, checks while typing, and saves what the owner typed', async () => {
    const repo = repoFor({ instapay: 'gym@instapay' });
    await mount(<PayOptionsCard gym={owner} desk={repo} online />);
    expect((q('[data-testid=pay-instapay]') as HTMLInputElement).value).toBe('gym@instapay');
    await type('[data-testid=pay-wallet]', '123');
    expect((q('[data-testid=pay-save]') as HTMLButtonElement).disabled).toBe(true);
    expect(q('[data-testid=pay-wallet-hint]')?.textContent).toContain(en('owd.pay.err.bad_wallet'));
    await type('[data-testid=pay-wallet]', '01012345678');
    await click(q('[data-testid=pay-renew]'));
    await click(q('[data-testid=pay-save]'));
    expect(repo.setPayOptions).toHaveBeenCalledWith(GYM_ID, { instapay: 'gym@instapay', wallet: '01012345678', note: null, renewEnabled: true, freezeEnabled: false });
    expect(q('[data-testid=pay-saved]')).not.toBeNull();
  });
  it('shows the server refusal and a load failure with retry', async () => {
    await mount(<PayOptionsCard gym={owner} desk={repoFor({}, () => Promise.resolve(ok({ ok: false, error: 'bad_note' })))} online />);
    await click(q('[data-testid=pay-save]'));
    expect(q('[data-testid=pay-error]')?.textContent).toBe(en('owd.pay.err.bad_note'));
    const broken = { payOptions: vi.fn(() => Promise.resolve(failed({ kind: 'server' }))) } as unknown as DeskOwnerRepository;
    await mount(<PayOptionsCard gym={owner} desk={broken} online />);
    expect(q('[data-testid=pay-load-failed]')).not.toBeNull();
    expect(q('[data-testid=pay-retry]')).not.toBeNull();
  });
});
