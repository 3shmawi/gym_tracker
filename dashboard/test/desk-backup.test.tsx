import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { DeskApp } from '../src/desk/DeskApp';
import { buildDiagnostics } from '../src/desksync/diagnostics';
import { ANA_PIN, button, click, COPY, fill, makeRig, mount, OWNER, OWNER_PIN, press, q, root, settle, show, signIn, text, unmount, type Rig } from './deskHarness';

beforeEach(() => {
  mount();
  window.location.hash = '';
});
afterEach(() => {
  unmount();
  vi.restoreAllMocks();
});

async function openBackup(options: Parameters<typeof makeRig>[0] = {}, lang: 'en' | 'ar' = 'en'): Promise<Rig> {
  const rig = await makeRig(options);
  await show(<DeskApp deps={rig.deps} />, lang);
  await signIn('Ana', ANA_PIN);
  await click(button(lang === 'en' ? 'Backup' : 'النسخ الاحتياطي'));
  return rig;
}

const NAME = 'Secret Person';

function refuse(rig: Rig, count: number): void {
  for (let n = 1; n <= count; n += 1) {
    rig.db.raw.exec(
      `INSERT INTO outbox (seq, tx_id, "table", action, "row", prev_hash, hash, created_at, sent_at, status, code) VALUES (${n}, 'tx${n}', 'customers', 'insert', '{"name":"${NAME}","phone":"01000000000"}', '${'a'.repeat(64)}', '${'b'.repeat(64)}', 1, 2, 'rejected', 'amount_over_limit')`,
    );
  }
}

describe('the backup page', () => {
  it('shows the three layers, the restore list and the extra folder, in Arabic', async () => {
    await openBackup({ copies: [COPY], meta: { backup_extra_dir: 'E:\\Azm Backups' } }, 'ar');
    expect(q('h1').textContent).toBe('بياناتك في أمان');
    const layers = Array.from(root().querySelectorAll('.dk-layer h2')).map((h) => h.textContent);
    expect(layers).toEqual(['رفع أول بأول', 'نسخة يومية مشفّرة', 'نسخة على الجهاز']);
    expect(q('.dk-path bdi').textContent).toBe('E:\\Azm Backups');
    expect(q('.dk-path bdi').getAttribute('dir')).toBe('ltr');
    expect(text()).toContain('11.2 ميجا');
    expect(root().querySelector('[style]')).toBeNull();
  });

  it('shows "not yet" and "not set" when there is nothing', async () => {
    await openBackup({ meta: { last_local_copy_at: '' } });
    expect(text()).toContain('No copies on this PC yet.');
    expect(q('.dk-path').textContent).toBe('Not set');
    expect(text()).toContain('You choose the folder in Settings');
    expect(root().querySelector('.dk-refused')).toBeNull();
    expect(root().querySelector('a[href]')).toBeNull();
    expect(button(/Restore this copy/).disabled).toBe(true);
  });

  it('makes a copy now and says so', async () => {
    const rig = await openBackup();
    await click(button('Make a copy now'));
    expect(rig.backup.made).toBe(1);
    expect(q('[role=status].okt').textContent).toBe('The copy was made.');
    expect(await rig.store.getMeta('last_local_copy_at')).toBe('1765300000000');
  });

  it('tells the person when the copy could not be made', async () => {
    const rig = await openBackup();
    vi.spyOn(rig.backup, 'localMake').mockRejectedValue(new Error('disk'));
    await click(button('Make a copy now'));
    expect(q('[role=alert]').textContent).toBe('The copy could not be made. Try again.');
  });

  it('shows the error state with a retry when the copies cannot be listed', async () => {
    const rig = await makeRig({ copies: [COPY] });
    const list = vi.spyOn(rig.backup, 'localList').mockRejectedValueOnce(new Error('disk'));
    await show(<DeskApp deps={rig.deps} />);
    await signIn('Ana', ANA_PIN);
    await click(button('Backup'));
    expect(text()).toContain('The backup page could not load');
    await click(button('Try again'));
    // The failed read, then the retry: the daily copies and the ones made before an update.
    expect(list).toHaveBeenCalledTimes(3);
    expect(q('h1').textContent).toBe('Your data is safe');
  });

  it('offline: the live card says so', async () => {
    vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false);
    await openBackup();
    expect(q('.dk-layer .badge').textContent).toBe('Offline');
  });
});

describe('restoring a copy', () => {
  const ownerInput = () => q<HTMLInputElement>('#dk-owner-pin');

  it('asks the owner PIN, with the warning, and only then restores', async () => {
    const rig = await openBackup({ copies: [COPY] });
    await click(button(/Restore this copy/));
    const dialog = q('[role=dialog]');
    expect(dialog.getAttribute('aria-modal')).toBe('true');
    expect(dialog.textContent).toContain('Owner PIN needed');
    expect(dialog.textContent).toContain('Restoring a copy needs the owner PIN');
    expect(dialog.textContent).toContain('kept as a "broken" file');
    expect(ownerInput().type).toBe('password');
    expect(ownerInput().getAttribute('dir')).toBe('ltr');
    expect(rig.backup.restored).toEqual([]);
    await fill(ownerInput(), OWNER_PIN);
    await click(button('Open'));
    expect(rig.backup.restored).toEqual([COPY.name]);
    expect(root().querySelector('[role=dialog]')).toBeNull();
    expect(q('[role=status].okt').textContent).toBe('The copy was restored.');
    const events = await rig.store.read<{ details: string; staff_id: string }>("SELECT details FROM staff_events WHERE kind = 'owner_pin_used'");
    expect(JSON.parse(events[0]?.details ?? '{}')).toEqual({ action: 'restore_local_copy' });
  });

  it('a wrong owner PIN is refused, the field is emptied and nothing is restored', async () => {
    const rig = await openBackup({ copies: [COPY] });
    await click(button(/Restore this copy/));
    await fill(ownerInput(), '000000');
    await click(button('Open'));
    expect(q('[role=alert]').textContent).toBe('Wrong PIN, or the owner PIN is locked for a while.');
    expect(ownerInput().value).toBe('');
    expect(rig.backup.restored).toEqual([]);
  });

  it('Esc and Cancel close the dialog without restoring; focus returns to the button', async () => {
    const rig = await openBackup({ copies: [COPY] });
    const open = button(/Restore this copy/);
    open.focus();
    await click(open);
    expect(q('[role=dialog]')).not.toBeNull();
    await press('Escape');
    expect(root().querySelector('[role=dialog]')).toBeNull();
    expect(document.activeElement).toBe(open);
    await click(open);
    await click(button('Cancel'));
    expect(root().querySelector('[role=dialog]')).toBeNull();
    expect(rig.backup.restored).toEqual([]);
  });

  it('keeps Tab inside the dialog', async () => {
    await openBackup({ copies: [COPY] });
    await click(button(/Restore this copy/));
    const items = Array.from(root().querySelectorAll<HTMLElement>('[role=dialog] input, [role=dialog] button:not([disabled])'));
    items[items.length - 1]?.focus();
    const event = new KeyboardEvent('keydown', { key: 'Tab', bubbles: true, cancelable: true });
    document.dispatchEvent(event);
    expect(event.defaultPrevented).toBe(true);
    expect(document.activeElement).toBe(items[0]);
  });

  it('says so when the restore fails and changes nothing else', async () => {
    const rig = await openBackup({ copies: [COPY] });
    rig.backup.failRestore = true;
    await click(button(/Restore this copy/));
    await fill(ownerInput(), OWNER_PIN);
    await click(button('Open'));
    expect(q('[role=alert]').textContent).toBe('The restore failed. Nothing was changed.');
  });

  it('records which staff member was at the desk when the owner approved', async () => {
    const rig = await openBackup({ copies: [COPY] });
    await click(button(/Restore this copy/));
    await fill(ownerInput(), OWNER_PIN);
    await click(button('Open'));
    const rows = await rig.store.read<{ staff_id: string }>("SELECT staff_id FROM staff_events WHERE kind = 'owner_pin_used'");
    expect(rows[0]?.staff_id).not.toBe(OWNER);
  });
});

describe('refused operations and the support report', () => {
  it('shows the card with the count and copies a report with counts and codes only', async () => {
    const rig = await makeRig({ copies: [COPY] });
    refuse(rig, 2);
    await show(<DeskApp deps={rig.deps} />);
    await signIn('Ana', ANA_PIN);
    await click(button('Backup'));
    expect(q('.dk-refused h2').textContent).toBe('Operations not uploaded: 2');
    expect(text()).toContain('no names, no amounts, no keys');
    await click(button('Send a report to support'));
    expect(q('.dk-refused [role=status]').textContent).toBe('The report was copied. Paste it in a message to support.');
    const report = rig.copied[0] ?? '';
    expect(report).toContain('rejected: 2 x amount_over_limit');
    expect(report).toContain('app version: 0.1.0');
    expect(report).toContain('desk state: none');
    expect(report).toContain('mode: normal');
    for (const secret of [NAME, '01000000000', 'Iron Gym', 'Owner', 'Ana', 'aaaa', 'tx1', ANA_PIN, OWNER_PIN]) expect(report).not.toContain(secret);
  });

  it('says when the clipboard refuses', async () => {
    const rig = await makeRig();
    refuse(rig, 1);
    rig.deps.copyText = () => Promise.reject(new Error('denied'));
    await show(<DeskApp deps={rig.deps} />);
    await signIn('Ana', ANA_PIN);
    await click(button('Backup'));
    await click(button('Send a report to support'));
    expect(q('.dk-refused [role=status]').textContent).toBe('The report could not be copied.');
    await settle();
  });

  it('the refused txs also turn the sync chip red', async () => {
    const rig = await makeRig();
    refuse(rig, 1);
    await show(<DeskApp deps={rig.deps} />);
    await signIn('Ana', ANA_PIN);
    expect(q('.dk-chip').className).toContain('error');
  });

  it('the report builder drops anything that is not a short code', () => {
    const report = buildDiagnostics({
      appVersion: 'Secret Person 1.0',
      deskState: 'Secret Person',
      license: null,
      mode: 'normal',
      chip: 'error',
      pending: 3,
      refused: [{ status: 'rejected', code: 'ok_code', count: 1 }, { status: 'weird', code: 'Mr. X <script>', count: 2 }],
      lastPushAt: null,
      lastPullAt: 1_765_300_000_000,
      lastSnapshotAt: null,
      lastLocalCopyAt: null,
      errorCodes: ['network', 'The key is abc', null],
    });
    expect(report).not.toMatch(/Secret|Mr\. X|script|key is/);
    expect(report).toContain('app version: unknown');
    expect(report).toContain('other: 2 x other');
    expect(report).toContain('last errors: network, other');
    expect(report).toContain('last pull: 2025-12-09');
  });
});
