import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { act } from 'preact/test-utils';
import { DeskApp } from '../src/desk/DeskApp';
import { ImportPage } from '../src/desk/ImportPage';
import type { PageEnv } from '../src/desk/pageEnv';
import { readAccess } from '../src/importer/read';
import { fakeSource, tableSource } from '../src/importer/source';
import type { ReadOutcome } from '../src/importer/readClient';
import { PERMISSIONS } from '../src/desksync/staff';
import { ANA_PIN, button, click, ctxFor, fill, makeRig, mount, OWNER, OWNER_PIN, q, root, settle, show, signIn, text, unmount, type Rig } from './deskHarness';
import { fixture } from './importer/fixtures';
import { en } from '../src/i18n/en';
import { ar } from '../src/i18n/ar';

beforeEach(() => {
  mount();
  window.location.hash = '';
});
afterEach(() => {
  unmount();
  vi.restoreAllMocks();
});

function env(rig: Rig, extra: Partial<PageEnv> = {}): PageEnv {
  const ctx = ctxFor(rig);
  return {
    deps: rig.deps,
    ctx,
    staff: { id: OWNER, name: 'Owner', role: 'owner', permissions: [...PERMISSIONS], active: true },
    readOnly: false,
    requestOwner: () => Promise.resolve(true),
    refresh: '',
    changed: () => undefined,
    notify: () => undefined,
    openMember: () => undefined,
    sell: () => undefined,
    openSettings: () => undefined,
    newMember: () => undefined,
    editMember: () => undefined,
    gymName: 'Iron Gym',
    remindUnlocked: false,
    ...extra,
  };
}

const readOk = (): Promise<ReadOutcome> => {
  const r = readAccess(fixture('gym_small.accdb'));
  if (!r.ok) throw new Error(r.code);
  return Promise.resolve({ ok: true, db: tableSource(r.tables) });
};

async function until(done: () => boolean): Promise<void> {
  for (let i = 0; i < 40 && !done(); i += 1) await settle();
}
const reportShown = (): boolean => root().querySelector('[data-testid=imp-report]') !== null;

async function pickFile(name = 'gym.accdb'): Promise<void> {
  const input = q<HTMLInputElement>('[data-testid=imp-file]');
  const file = new File([new Uint8Array(10)], name);
  Object.defineProperty(input, 'files', { value: [file], configurable: true });
  await act(() => {
    input.dispatchEvent(new Event('change', { bubbles: true }));
  });
  await settle();
}

describe('the import wizard', () => {
  it('goes from the file to the review, the import and Go live', async () => {
    const rig = await makeRig();
    await show(<ImportPage env={env(rig)} readFile={readOk} />);
    expect(q('ol.dk-steps').querySelectorAll('li').length).toBe(4);
    await pickFile();
    expect(text()).toContain('Debt check');
    expect(q('[data-testid=imp-debt-ok]').textContent).toContain('same number');
    expect(root().querySelectorAll('[data-problem]').length).toBeGreaterThan(0);
    expect(text()).toContain('Members');
    await click(button('Import'));
    await until(reportShown);
    expect(q('[data-testid=imp-report]').textContent).toContain('New members: 30');
    expect((await rig.store.read<{ n: number }>("SELECT count(*) AS n FROM customers WHERE source = 'import'"))[0]?.n).toBe(30);
    await click(button('Import again'));
    await pickFile();
    await click(button('Import'));
    await until(reportShown);
    expect(q('[data-testid=imp-report]').textContent).toContain('No change');
    await click(button('Next: start working'));
    await click(button(/Start working/));
    expect(q('[role=dialog]').textContent).toContain('Start working');
    const confirm = Array.from(q('[role=dialog]').querySelectorAll('button')).find((b) => b.type === 'submit');
    if (confirm === undefined) throw new Error('no confirm button');
    await click(confirm);
    expect(text()).toContain('Live since');
    expect(root().querySelector('[data-testid=imp-file]')).toBeNull();
    expect(await rig.store.getMeta('go_live_at')).not.toBeNull();
  });

  it('shows a plain message for each file problem, and the picker stays', async () => {
    const rig = await makeRig();
    for (const code of ['password', 'not_access', 'too_big', 'empty', 'corrupt'] as const) {
      await show(<ImportPage env={env(rig)} readFile={() => Promise.resolve({ ok: false, code })} />);
      await pickFile();
      expect(q('[role=alert]').textContent).toBe(en[`dk.imp.err.${code}`]);
      expect(root().querySelector('[data-testid=imp-file]')).not.toBeNull();
    }
  });

  it('lets the owner change a column and the review follows', async () => {
    const rig = await makeRig();
    const db = fakeSource({ M: [{ id: 1, name: 'Sam Fake', alt: 'Zed Fake' }] });
    await show(<ImportPage env={env(rig)} readFile={() => Promise.resolve({ ok: true, db })} />);
    await pickFile();
    expect(text()).toContain('Sam Fake');
    const select = q<HTMLSelectElement>('#imp-members-name');
    await act(() => {
      select.value = 'alt';
      select.dispatchEvent(new Event('change', { bubbles: true }));
    });
    await settle();
    expect(text()).toContain('Zed Fake');
  });

  it('works in Arabic with the same keys', async () => {
    const rig = await makeRig();
    await show(<ImportPage env={env(rig)} readFile={readOk} />, 'ar');
    await pickFile();
    expect(text()).toContain(ar['dk.imp.debt.title']);
  });

  it('is read only: Import is off', async () => {
    const rig = await makeRig();
    await show(<ImportPage env={env(rig, { readOnly: true })} readFile={readOk} />);
    await pickFile();
    expect(button('Import').disabled).toBe(true);
  });
});

describe('from the backup page', () => {
  it('shows the import card; the owner PIN opens the wizard; the chip shows until Go live', async () => {
    const rig = await makeRig();
    await show(<DeskApp deps={rig.deps} />);
    await signIn('Ana', ANA_PIN);
    await click(button('Backup'));
    expect(root().querySelector('[data-testid=dk-import-card]')).not.toBeNull();
    expect(root().querySelector('[data-testid=dk-parallel]')).toBeNull();
    await click(button('Import data'));
    expect(q('[role=dialog]').textContent).toContain('Importing from the old program');
    await fill(q<HTMLInputElement>('#dk-owner-pin'), OWNER_PIN);
    await click(button('Open'));
    expect(root().querySelector('[data-testid=imp-file]')).not.toBeNull();
  });

  it('shows Parallel run after an import, and not after Go live', async () => {
    const report = JSON.stringify({ at: 1, members: 3, subscriptions: 2, payments: 1 });
    const rig = await makeRig({ meta: { import_last: report } });
    await show(<DeskApp deps={rig.deps} />);
    await signIn('Ana', ANA_PIN);
    expect(root().querySelector('[data-testid=dk-parallel]')?.textContent).toBe('Parallel run');
    unmount();
    mount();
    const live = await makeRig({ meta: { import_last: report, go_live_at: '1765300000000' } });
    await show(<DeskApp deps={live.deps} />);
    await signIn('Ana', ANA_PIN);
    expect(root().querySelector('[data-testid=dk-parallel]')).toBeNull();
  });
});
