import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { DeskApp, type DeskDeps } from '../src/desk/DeskApp';
import { DeskApiError } from '../src/desksync/api';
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

function deps(pair: DeskDeps['pair'] = () => Promise.resolve()): { deps: DeskDeps; store: DeskStore } {
  const store = new DeskStore(nodeSqliteDb());
  const api = {
    push: () => Promise.resolve({ server_time: 1, chain_seq: 0, results: [] }),
    pull: () => Promise.resolve({ rows: [], through: 0 }),
    status: () => Promise.reject(new DeskApiError(0, 'network')),
  };
  const syncer = new Syncer({ store, api });
  return { deps: { store, syncer, pair }, store };
}

function field(id: string): HTMLInputElement {
  const input = host.querySelector<HTMLInputElement>(`#${id}`);
  if (input === null) throw new Error(`missing ${id}`);
  return input;
}

async function show(lang: 'ar' | 'en', d: DeskDeps): Promise<void> {
  await act(() => {
    render(
      <I18nContext.Provider value={makeI18n(lang)}>
        <DeskApp deps={d} />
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

describe('DeskApp (sync debug screen)', () => {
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

  it('has an Arabic string for every key it uses', () => {
    for (const key of Object.keys(messageTables.en).filter((k) => k.startsWith('desk.'))) {
      expect(messageTables.ar[key as keyof typeof messageTables.ar]).toBeTruthy();
    }
  });
});
