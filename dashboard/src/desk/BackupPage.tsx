import { useCallback, useEffect, useState } from 'preact/hooks';
import { StateBlock } from '../ui/states';
import { useI18n } from '../i18n';
import { makeLocalCopy, restoreFromLocal, type LocalCopy } from '../desksync/backup';
import { buildDiagnostics } from '../desksync/diagnostics';
import { importState, type ImportState } from '../importer/run';
import type { ShellState } from '../desksync/deskState';
import type { SyncStatus } from '../desksync/sync';
import { BackupView, type BackupData, type Notice } from './BackupView';
import type { DeskDeps } from './deps';
import { useNow } from './hooks';
import { LoadingBlock } from './StateViews';
import { useHold } from './updateUi';
import { PRE_PREFIX, preKey } from './BackupView';

/** Asks for the owner PIN once for one action. [code] is logged (stable); [label] and [warning] are shown. */
export interface OwnerRequest {
  code: string;
  label: string;
  warning?: string;
}
export type RequestOwner = (request: OwnerRequest) => Promise<boolean>;

type Load = { kind: 'loading' } | { kind: 'error' } | { kind: 'ready'; copies: LocalCopy[]; preUpdate: LocalCopy[]; refused: number; extraDir: string | null; imports: ImportState };

/** Wires the backup page to the desk: reads the copies and the refused txs, runs the copy, the restore and the support report. */
export function BackupPage({ deps, status, shell, readOnly, requestOwner, onChanged, onOpenImport }: { readonly deps: DeskDeps; readonly status: SyncStatus; readonly shell: ShellState; readonly readOnly: boolean; readonly requestOwner: RequestOwner; readonly onChanged: () => void; readonly onOpenImport?: () => void }) {
  const { t } = useI18n();
  const now = useNow(30_000);
  const [load, setLoad] = useState<Load>({ kind: 'loading' });
  const [selected, setSelected] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState<Notice>(null);
  const [report, setReport] = useState<'idle' | 'copied' | 'failed'>('idle');
  const [restoring, setRestoring] = useState(false);
  // The update waits while a copy or a restore runs.
  useHold(deps.updates, 'backup', busy && !restoring);
  useHold(deps.updates, 'restore', busy && restoring);

  const reload = useCallback(async () => {
    try {
      const copies = await deps.backup.localList('daily');
      // Made right before an update installed: the newest 3, listed as "Before update X.Y.Z".
      const preUpdate = await deps.backup.localList('pre_update').catch(() => [] as LocalCopy[]);
      const rows = await deps.store.read<{ n: number }>("SELECT count(*) AS n FROM outbox WHERE status IN ('rejected', 'blocked')");
      const extraDir = await deps.store.getMeta('backup_extra_dir');
      const imports = await importState({ store: deps.store });
      setLoad({ kind: 'ready', copies, preUpdate, refused: rows[0]?.n ?? 0, extraDir: extraDir === null || extraDir === '' ? null : extraDir, imports });
      setSelected((current) => (current !== null && (copies.some((c) => c.name === current) || preUpdate.some((c) => preKey(c.name) === current)) ? current : (copies[0]?.name ?? null)));
    } catch {
      setLoad({ kind: 'error' });
    }
  }, [deps]);

  // Again whenever a sync run or a copy changes what the cards show.
  useEffect(() => {
    void reload();
  }, [reload, status.lastPushAt, status.lastPullAt, status.lastLocalCopyAt, status.lastSnapshotAt, status.pending]);

  if (load.kind === 'loading') return <LoadingBlock />;
  if (load.kind === 'error') {
    return (
      <StateBlock icon="alert" tone="err" title={t('dk.bk.err.title')}>
        <p class="sub">{t('dk.fail.body')}</p>
        <button
          type="button"
          class="btn pri"
          onClick={() => {
            setLoad({ kind: 'loading' });
            void reload();
          }}
        >
          {t('dk.retry')}
        </button>
      </StateBlock>
    );
  }

  const lastSyncAt = Math.max(status.lastPushAt ?? 0, status.lastPullAt ?? 0) || null;
  const cloudEnded = status.state === 'cloud_expired';
  const live: BackupData['live'] = cloudEnded ? 'ended' : shell.chip.kind === 'error' ? 'error' : shell.chip.kind === 'offline' ? 'offline' : 'on';
  const data: BackupData = {
    now,
    live,
    pending: status.pending,
    lastSyncAt,
    cloudEnded,
    lastSnapshotAt: status.lastSnapshotAt,
    lastLocalCopyAt: status.lastLocalCopyAt,
    copies: load.copies,
    preUpdate: load.preUpdate,
    refused: load.refused,
    extraDir: load.extraDir,
    photosPending: status.photosPending,
    ...(onOpenImport === undefined ? {} : { importCard: load.imports }),
  };

  const makeCopy = async (): Promise<void> => {
    setBusy(true);
    setNotice('making');
    try {
      const made = await makeLocalCopy(deps);
      await deps.syncer.refresh();
      setNotice(made.extra_failed ? 'extra_failed' : 'made');
      await reload();
      onChanged();
    } catch {
      setNotice('make_failed');
    } finally {
      setBusy(false);
    }
  };

  const restore = async (): Promise<void> => {
    const name = selected;
    if (name === null) return;
    if (!(await requestOwner({ code: 'restore_local_copy', label: t('dk.owner.action.restore'), warning: t('dk.owner.restoreWarn') }))) return;
    setBusy(true);
    setRestoring(true);
    setNotice(null);
    try {
      await restoreFromLocal(deps.backup, name.startsWith(PRE_PREFIX) ? name.slice(PRE_PREFIX.length) : name, name.startsWith(PRE_PREFIX) ? 'pre_update' : 'daily');
      await deps.syncer.refresh();
      setNotice('restored');
      await reload();
      onChanged();
      void deps.syncer.syncNow();
    } catch {
      setNotice('restore_failed');
    } finally {
      setBusy(false);
      setRestoring(false);
    }
  };

  const sendReport = async (): Promise<void> => {
    try {
      const rows = await deps.store.read<{ status: string; code: string | null; n: number }>("SELECT status, code, count(*) AS n FROM outbox WHERE status IN ('rejected', 'blocked') GROUP BY status, code ORDER BY status, code");
      const meta = await deps.store.read<{ key: string; value: string }>("SELECT key, value FROM desk_meta WHERE key IN ('desk_state', 'license')");
      const get = (key: string): string | null => meta.find((m) => m.key === key)?.value ?? null;
      const text = buildDiagnostics({
        appVersion: await deps.appVersion(),
        deskState: get('desk_state'),
        license: get('license') === '' ? null : get('license'),
        mode: shell.mode,
        chip: shell.chip.kind,
        pending: status.pending,
        refused: rows.map((r) => ({ status: r.status, code: r.code, count: r.n })),
        lastPushAt: status.lastPushAt,
        lastPullAt: status.lastPullAt,
        lastSnapshotAt: status.lastSnapshotAt,
        lastLocalCopyAt: status.lastLocalCopyAt,
        errorCodes: [status.lastError, status.lastSnapshotError, status.lastLocalError],
      });
      await deps.copyText(text);
      setReport('copied');
    } catch {
      setReport('failed');
    }
  };

  return (
    <BackupView
      data={data}
      selected={selected}
      readOnly={readOnly}
      busy={busy}
      notice={notice}
      report={report}
      onSelect={setSelected}
      onRestore={() => void restore()}
      onMakeCopy={() => void makeCopy()}
      onSendReport={() => void sendReport()}
      {...(onOpenImport === undefined ? {} : { onOpenImport })}
    />
  );
}
