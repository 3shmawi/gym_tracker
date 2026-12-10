import { useCallback, useEffect, useLayoutEffect, useState } from 'preact/hooks';
import { makeLocalCopy } from '../desksync/backup';
import { loadShellInput, shellState, type Banner, type ShellInput } from '../desksync/deskState';
import type { StaffRow } from '../desksync/staff';
import type { SyncStatus } from '../desksync/sync';
import { BackupPage } from './BackupPage';
import type { DeskDeps } from './deps';
import { useNow, useOnlineNow } from './hooks';
import { useOwnerGate } from './OwnerGate';
import { ShellView, type DeskPage } from './ShellView';
import { StaffSwitchPage } from './StaffSwitchPage';
import { BootView, FailView, PlaceholderView, RevokedView } from './StateViews';

/** The desk once paired and healthy: the staff gate, the window, the pages. */
export function ShellPage({ deps, onReload }: { readonly deps: DeskDeps; readonly onReload: () => void }) {
  const now = useNow(30_000);
  const online = useOnlineNow();
  const [status, setStatus] = useState<SyncStatus>(deps.syncer.getStatus());
  const [input, setInput] = useState<ShellInput | null>(null);
  const [gym, setGym] = useState('');
  const [staffList, setStaffList] = useState<StaffRow[] | null>(null);
  const [failed, setFailed] = useState(false);
  const [who, setWho] = useState<StaffRow | null>(deps.staff.current);
  const [switching, setSwitching] = useState(false);
  const [page, setPage] = useState<DeskPage>('today');
  const [busy, setBusy] = useState(false);
  const { requestOwner, dialog } = useOwnerGate(deps.staff);

  const reload = useCallback(async () => {
    try {
      const [next, name, staff] = await Promise.all([
        loadShellInput({ store: deps.store, sync: deps.syncer.getStatus(), step: 'done', online }),
        deps.store.getMeta('gym_name'),
        deps.staff.listStaff(),
      ]);
      setInput(next);
      setGym(name ?? '');
      setStaffList(staff);
      setFailed(false);
    } catch {
      setFailed(true);
    }
  }, [deps, online]);

  useEffect(() => {
    void reload();
  }, [reload, status]);

  useEffect(() => deps.syncer.subscribe(setStatus), [deps.syncer]);

  // F12 switches the person at the desk (not while someone is still to sign in).
  useLayoutEffect(() => {
    if (who === null) return undefined;
    const onKey = (event: KeyboardEvent) => {
      if (event.key !== 'F12') return;
      event.preventDefault();
      setSwitching((open) => !open);
    };
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('keydown', onKey);
    };
  }, [who]);

  if (failed && input === null) return <FailView onRetry={() => void reload()} />;
  if (input === null || staffList === null) return <BootView />;

  const state = shellState(input, now);
  const readOnly = state.mode === 'read_only';
  const lastSyncAt = Math.max(status.lastPushAt ?? 0, status.lastPullAt ?? 0) || null;

  if (who === null) {
    return (
      <StaffSwitchPage
        deps={deps}
        staff={staffList}
        closable={false}
        onClose={() => undefined}
        onUnlocked={() => {
          setWho(deps.staff.current);
        }}
      />
    );
  }

  const bannerAction = (kind: Banner['kind']): void => {
    if (kind !== 'no_backup') return;
    setBusy(true);
    makeLocalCopy(deps)
      .then(() => deps.syncer.refresh())
      .catch(() => undefined)
      .finally(() => {
        setBusy(false);
        void reload();
      });
  };

  const content =
    page === 'backup' ? (
      <BackupPage deps={deps} status={status} shell={state} readOnly={readOnly} requestOwner={requestOwner} onChanged={() => { void reload(); onReload(); }} />
    ) : page === 'settings' ? (
      <PlaceholderView page="settings" />
    ) : input.deskState === 'revoked' ? (
      <RevokedView />
    ) : (
      <PlaceholderView page="today" />
    );

  return (
    <>
      <ShellView gymName={gym} now={now} staff={who} chip={state.chip} lastSyncAt={lastSyncAt} banners={state.banners} page={page} busy={busy} onNavigate={setPage} onSwitch={() => { setSwitching(true); }} onBannerAction={bannerAction}>
        {content}
      </ShellView>
      {switching ? (
        <StaffSwitchPage
          deps={deps}
          staff={staffList}
          closable
          onClose={() => {
            setSwitching(false);
          }}
          onUnlocked={() => {
            setWho(deps.staff.current);
            setSwitching(false);
          }}
        />
      ) : null}
      {dialog}
    </>
  );
}
