import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { DebugView, type DebugDeps } from '../src/desk/DebugView';
import { DeskApiError } from '../src/desksync/api';
import type { BackupCommands, LocalCopy, RestoreStep } from '../src/desksync/backup';
import { DeskStore } from '../src/desksync/store';
import { Syncer } from '../src/desksync/sync';
import { I18nContext, makeI18n, messageTables } from '../src/i18n';
import { nodeSqliteDb } from './desksync/nodeDb';

let host: HTMLElement;
beforeEach(() => {
  host = document.createElement('div');
  document.body.appendChild(host);
});
afterEach(() => {
  render(null, host);
  host.remove();
});

const COPY = { name: '1765300000000.azmbak', at: 1_765_300_000_000, bytes: 1234 };

function fakeBackup(copies: LocalCopy[] = []): BackupCommands & { restored: string[]; made: number } {
  const calls = { restored: [] as string[], made: 0 };
  const info = { key_id: 'k', snapshot_seq: 0, snapshot_pulled_through: 0, at: 1_765_300_000_000 };
  return {
    get restored() {
      return calls.restored;
    },
    get made() {
      return calls.made;
    },
    snapshotMake: () => Promise.reject(new Error('unused')),
    take: () => Promise.reject(new Error('unused')),
    restoreSnapshot: () => Promise.reject(new Error('unused')),
    localMake: () => {
      calls.made += 1;
      return Promise.resolve({ ...info, bytes: 10, name: COPY.name, extra_failed: false });
    },
    localList: (kind) => Promise.resolve(kind === 'pre_update' ? [] : copies),
    localRestore: (name) => {
      calls.restored.push(name);
      return Promise.resolve({ snapshot_seq: 0, snapshot_pulled_through: 0, snapshot_at: 0 });
    },
  };
}

function deps(
  pair: DebugDeps['pair'] = () => Promise.resolve(),
  backup: BackupCommands = fakeBackup(),
  restoreCloud: DebugDeps['restoreCloud'] = () => Promise.resolve(),
): { deps: DebugDeps; store: DeskStore } {
  const store = new DeskStore(nodeSqliteDb());
  const api = {
    push: () => Promise.resolve({ server_time: 1, chain_seq: 0, results: [] }),
    pull: () => Promise.resolve({ rows: [], through: 0 }),
    status: () => Promise.reject(new DeskApiError(0, 'network')),
  };
  const syncer = new Syncer({ store, api });
  return { deps: { store, syncer, pair, backup, restoreCloud }, store };
}

function field(id: string): HTMLInputElement {
  const input = host.querySelector<HTMLInputElement>(`#${id}`);
  if (input === null) throw new Error(`missing ${id}`);
  return input;
}

async function show(lang: 'ar' | 'en', d: DebugDeps): Promise<void> {
  await act(() => {
    render(
      <I18nContext.Provider value={makeI18n(lang)}>
        <DebugView deps={d} />
      </I18nContext.Provider>,
      host,
    );
  });
  await act(() => new Promise((resolve) => setTimeout(resolve, 20)));
}

const type = async (input: HTMLInputElement, value: string) => {
  await act(() => {
    input.value = value;
    input.dispatchEvent(new Event('input', { bubbles: true }));
  });
};

describe('DebugView (dev-only sync debug screen)', () => {
  it('shows the pairing form when unpaired and pairs with the typed values', async () => {
    const calls: [string, string][] = [];
    const { deps: d, store } = deps(async (code, name) => {
      calls.push([code, name]);
      await store.setMeta('desk_id', 'desk');
      await store.setMeta('gym_name', 'Iron Gym');
    });
    await show('ar', d);
    expect(host.querySelector('h1')?.textContent).toBe('عزم — الريسبشن');
    expect(host.textContent).toContain('اربط الجهاز ده');
    const button = host.querySelector<HTMLButtonElement>('button[type=submit]');
    expect(button?.disabled).toBe(true);
    await type(field('desk-code'), 'ABCD1234');
    await type(field('desk-name'), 'Front PC');
    expect(button?.disabled).toBe(false);
    await act(() => {
      host.querySelector('form')?.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
    });
    await act(() => new Promise((resolve) => setTimeout(resolve, 20)));
    expect(calls).toEqual([['ABCD1234', 'Front PC']]);
    expect(host.textContent).toContain('Iron Gym');
    expect(host.querySelector('[style]')).toBeNull();
  });

  it('shows a readable message when pairing fails', async () => {
    const { deps: d } = deps(() => Promise.reject(new DeskApiError(404, 'code_unknown')));
    await show('en', d);
    await type(field('desk-code'), 'ABCD1234');
    await type(field('desk-name'), 'PC');
    await act(() => {
      host.querySelector('form')?.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
    });
    await act(() => new Promise((resolve) => setTimeout(resolve, 20)));
    expect(host.querySelector('[role=alert]')?.textContent).toBe('This code is not right. Check it and try again.');
  });

  it('shows the sync details when paired, writes a test customer and syncs', async () => {
    const { deps: d, store } = deps();
    await store.setMeta('desk_id', 'desk');
    await store.setMeta('gym_name', 'Iron Gym');
    await show('en', d);
    expect(host.querySelector('h1')?.textContent).toBe('Azm Desk');
    expect(host.querySelector('dl')?.textContent).toContain('Iron Gym');
    expect(host.querySelector('dl')?.textContent).toContain('Waiting to send');
    const [syncNow, write] = Array.from(host.querySelectorAll<HTMLButtonElement>('button'));
    expect([syncNow?.textContent, write?.textContent]).toEqual(['Sync now', 'Write test customer']);
    expect(host.querySelector('dl')?.textContent).toContain('Last Cloud snapshot');
    expect(host.querySelector('dl')?.textContent).toContain('Last local copy');
    await act(() => {
      write?.click();
    });
    await act(() => new Promise((resolve) => setTimeout(resolve, 20)));
    expect(await store.pendingCount()).toBe(1);
    expect(await store.getMeta('next_barcode')).toBe('2');
    expect(d.syncer.getStatus().pending).toBe(1);
    await act(() => {
      syncNow?.click();
    });
    await act(() => new Promise((resolve) => setTimeout(resolve, 20)));
    expect(host.querySelector('[style]')).toBeNull();
  });

  const buttonByText = (text: string): HTMLButtonElement => {
    const found = Array.from(host.querySelectorAll<HTMLButtonElement>('button')).find((b) => b.textContent === text);
    if (found === undefined) throw new Error(`no button ${text}`);
    return found;
  };
  const settle = () => act(() => new Promise((resolve) => setTimeout(resolve, 20)));

  it('makes a local copy now and lists the copies', async () => {
    const backup = fakeBackup([COPY]);
    const { deps: d, store } = deps(undefined, backup);
    await store.setMeta('desk_id', 'desk');
    await store.setMeta('pulled_through', '5');
    await show('en', d);
    expect(host.querySelector('ul')?.querySelectorAll('li')).toHaveLength(1);
    await act(() => {
      buttonByText('Make local copy now').click();
    });
    await settle();
    expect(backup.made).toBe(1);
    expect(await store.getMeta('last_local_copy_at')).toBe('1765300000000');
    expect(d.syncer.getStatus().lastLocalCopyAt).toBe(1_765_300_000_000);
  });

  it('restores a local copy only after a confirmation', async () => {
    const backup = fakeBackup([COPY]);
    const { deps: d, store } = deps(undefined, backup);
    await store.setMeta('desk_id', 'desk');
    await store.setMeta('pulled_through', '5');
    await show('en', d);
    await act(() => {
      buttonByText('Restore').click();
    });
    expect(host.querySelector('[role=alertdialog]')).not.toBeNull();
    expect(backup.restored).toEqual([]);
    await act(() => {
      buttonByText('Cancel').click();
    });
    expect(host.querySelector('[role=alertdialog]')).toBeNull();
    await act(() => {
      buttonByText('Restore').click();
    });
    await act(() => {
      buttonByText('Yes, restore').click();
    });
    await settle();
    expect(backup.restored).toEqual([COPY.name]);
  });

  it('offers the Cloud restore on an empty PC and shows its steps', async () => {
    const seen: RestoreStep[] = [];
    const { deps: d, store } = deps(undefined, undefined, (onProgress) => {
      for (const step of ['download', 'renumber', 'pull', 'done'] as const) {
        onProgress(step);
        seen.push(step);
      }
      return Promise.resolve();
    });
    await store.setMeta('desk_id', 'desk');
    await store.setMeta('pulled_through', '0');
    await show('en', d);
    await act(() => {
      buttonByText('Restore from Cloud').click();
    });
    await settle();
    expect(seen).toEqual(['download', 'renumber', 'pull', 'done']);
    expect(host.textContent).toContain('Restore finished.');
  });

  it('hides the Cloud restore once the PC has data, and shows Continue when one is unfinished', async () => {
    const { deps: d, store } = deps();
    await store.setMeta('desk_id', 'desk');
    await store.setMeta('pulled_through', '9');
    await show('en', d);
    expect(host.textContent).not.toContain('Restore from Cloud');
    await store.setMeta('restore_step', 'pull');
    await act(() => d.syncer.refresh());
    await settle();
    expect(host.textContent).toContain('Continue the restore');
    expect(host.textContent).toContain('Restore step');
  });

  it('says why a Cloud restore failed', async () => {
    const { deps: d, store } = deps(undefined, undefined, () => Promise.reject(new DeskApiError(0, 'network')));
    await store.setMeta('desk_id', 'desk');
    await store.setMeta('pulled_through', '0');
    await show('en', d);
    await act(() => {
      buttonByText('Restore from Cloud').click();
    });
    await settle();
    expect(host.querySelector('[role=alert]')?.textContent).toBe('The restore failed. Check the internet and try again.');
  });

  it('has an Arabic string for every key it uses', () => {
    for (const key of Object.keys(messageTables.en).filter((k) => k.startsWith('desk.'))) {
      expect(messageTables.ar[key as keyof typeof messageTables.ar]).toBeTruthy();
    }
  });
});
