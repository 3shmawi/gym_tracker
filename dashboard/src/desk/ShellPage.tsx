import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'preact/hooks';
import { makeLocalCopy } from '../desksync/backup';
import { openSession } from '../desksync/cash';
import { getCustomer } from '../desksync/customers';
import { loadSettings } from '../desksync/settings';
import { importState } from '../importer/run';
import { loadShellInput, shellState, type Banner, type ShellInput } from '../desksync/deskState';
import { can, type StaffRow } from '../desksync/staff';
import type { SyncStatus } from '../desksync/sync';
import { useI18n } from '../i18n';
import { DESK_ACTIONS, type DeskGuideAction } from '../guide/actions';
import { DeskHelp } from '../guide/HelpHost';
import { offeredDeskActions } from '../guide/offered';
import { pulseTarget } from '../guide/pulse';
import { suggestedDesk } from '../guide/suggested';
import { BackupPage } from './BackupPage';
import { CashPage } from './CashPage';
import { CheckInPage } from './CheckInPage';
import { FollowupPage } from './FollowupPage';
import { RequestsPage } from './RequestsPage';
import { ReportsPage } from './ReportsPage';
import { ExpensesPage } from './ExpensesPage';
import { ImportLoader } from './ImportLoader';
import type { DeskDeps } from './deps';
import { useNow, useOnlineNow } from './hooks';
import { EMPTY_FORM, type FormValues } from './MemberFormView';
import { MemberFormPage } from './MemberFormPage';
import { MembersPage } from './MembersPage';
import { useOwnerGate } from './OwnerGate';
import { UpdateDialog, useScreenBusy, useUpdateSnapshot, type UpdateUi } from './updateUi';
import { waitReasons, type WaitReason } from '../desksync/updates';
import { ctxOf, type PageEnv } from './pageEnv';
import { PhotosContext } from './PhotoAvatar';
import { useReduceEffects } from './prefs';
import { ShellView, type DeskPage, type Notice } from './ShellView';
import { SalesPage } from './SalesPage';
import { SettingsPage } from './SettingsPage';
import { StaffSwitchPage } from './StaffSwitchPage';
import { BootView, FailView, RevokedView } from './StateViews';
import { SubscriptionPage } from './SubscriptionPage';
import { TodayPage } from './TodayPage';

/** Where the window is: the page, and what it was opened for (a member, a search, a focus request). */
interface Route {
  page: DeskPage;
  customerId: string | null;
  query: string;
  /** A new value remounts the page (a search or a member asked for from elsewhere). */
  nonce: number;
  /** F2 again while on Check-in: put the cursor back in the scan field. */
  focus: number;
}

type FormState = { mode: 'new' } | { mode: 'edit'; id: string; initial: FormValues };

/** A plain notice stays 4 s, one with an action 8 s; an error until it is closed. */
const NOTICE_MS = 4_000;
const NOTICE_ACTION_MS = 8_000;
const MAX_NOTICES = 3;

/** The desk once paired and healthy: the staff gate, the window, the pages. */
export function ShellPage({ deps, onReload }: { readonly deps: DeskDeps; readonly onReload: () => void }) {
  const now = useNow(30_000);
  const online = useOnlineNow();
  const [status, setStatus] = useState<SyncStatus>(deps.syncer.getStatus());
  const [input, setInput] = useState<ShellInput | null>(null);
  const [gym, setGym] = useState('');
  // null until the first read; then whether a cash shift is open.
  const [shiftOpen, setShiftOpen] = useState<boolean | null>(null);
  const [staffList, setStaffList] = useState<StaffRow[] | null>(null);
  const [failed, setFailed] = useState(false);
  const [who, setWho] = useState<StaffRow | null>(deps.staff.current);
  const [switching, setSwitching] = useState(false);
  const [helpOpen, setHelpOpen] = useState(false);
  // The person whom the owner's PIN opened Follow-up for (they lack `remind`): it ends when someone else signs in.
  const [remindFor, setRemindFor] = useState<string | null>(null);
  // Same for Reports (they lack `reports`): ends when someone else signs in. The owner's PIN only lets them look.
  const [reportsFor, setReportsFor] = useState<string | null>(null);
  // Same for Requests (they lack `requests`).
  const [requestsFor, setRequestsFor] = useState<string | null>(null);
  const [route, setRoute] = useState<Route>({ page: 'today', customerId: null, query: '', nonce: 0, focus: 0 });
  const page = route.page;
  const [search, setSearch] = useState('');
  const searchRef = useRef<HTMLInputElement>(null);
  const [form, setForm] = useState<FormState | null>(null);
  const [notices, setNotices] = useState<Notice[]>([]);
  const noticeId = useRef(0);
  const pushNotice = useCallback((n: Omit<Notice, 'id'>): void => {
    noticeId.current += 1;
    const id = noticeId.current;
    setNotices((list) => [...list, { ...n, id }].slice(-MAX_NOTICES));
  }, []);
  const dismissNotice = useCallback((id: number): void => {
    setNotices((list) => list.filter((n) => n.id !== id));
  }, []);
  const [version, setVersion] = useState(0);
  // The owner opened the import (PIN asked on the way in); the page is mounted only then.
  const [importOk, setImportOk] = useState(false);
  const [parallel, setParallel] = useState(false);
  const { t } = useI18n();
  const [busy, setBusy] = useState(false);
  const { requestOwner, dialog } = useOwnerGate(deps.staff);
  const reduceEffects = useReduceEffects();
  const updates = useUpdateSnapshot(deps.updates);
  const screen = useScreenBusy();
  const [updateOpen, setUpdateOpen] = useState(false);

  const reload = useCallback(async () => {
    try {
      const [next, name, staff, shift, imports] = await Promise.all([
        loadShellInput({ store: deps.store, sync: deps.syncer.getStatus(), step: 'done', online }),
        deps.store.getMeta('gym_name'),
        deps.staff.listStaff(),
        loadSettings(deps.store).then((settings) => openSession(deps.store, settings)),
        importState({ store: deps.store }),
      ]);
      setParallel(imports.last !== null && imports.goLiveAt === null);
      setShiftOpen(shift !== null);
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
  }, [reload, status, version]);

  useEffect(() => deps.syncer.subscribe(setStatus), [deps.syncer]);

  // The update went away (paused, blocked, not available): the dialog goes with it.
  useEffect(() => {
    if (updates.ready === null) setUpdateOpen(false);
  }, [updates.ready]);

  // What happened to the update the last run began: said once.
  useEffect(() => {
    const outcome = updates.outcome;
    if (outcome === null) return;
    deps.updates.dismissOutcome();
    pushNotice({
      text: t(outcome.kind === 'installed' ? 'dk.update.outcome.installed' : 'dk.update.outcome.failed', { version: outcome.to, from: outcome.from }),
      error: outcome.kind === 'failed',
      undo: undefined,
    });
  }, [updates.outcome, deps.updates, t, pushNotice]);

  const readOnly = input !== null && shellState(input, now).mode === 'read_only';
  const ctx = useMemo(() => ctxOf(deps), [deps]);

  const go = useCallback((next: DeskPage, extra: Partial<Route> = {}): void => {
    setRoute((current) => ({ page: next, customerId: null, query: '', nonce: current.nonce + 1, focus: current.focus, ...extra }));
  }, []);

  const notify = useCallback((text: string, opts: { error?: boolean; undo?: { label: string; run: () => void } } = {}): void => {
    const id = noticeId.current + 1;
    pushNotice({ text, error: opts.error === true, undo: opts.undo === undefined ? undefined : { label: opts.undo.label, run: () => { dismissNotice(id); opts.undo?.run(); } } });
  }, [pushNotice, dismissNotice]);

  // A notice goes away by itself (errors stay until closed).
  useEffect(() => {
    const ids = notices.filter((n) => !n.error).map((n) => ({ id: n.id, ms: n.undo === undefined ? NOTICE_MS : NOTICE_ACTION_MS }));
    const timers = ids.map(({ id, ms }) => setTimeout(() => { dismissNotice(id); }, ms));
    return () => {
      timers.forEach((timer) => { clearTimeout(timer); });
    };
  }, [notices, dismissNotice]);

  const newMember = useCallback((): void => {
    if (readOnly) {
      notify(t('dk.err.read_only'), { error: true });
      return;
    }
    setForm({ mode: 'new' });
  }, [readOnly, notify, t]);

  const editMember = useCallback(
    (id: string): void => {
      void getCustomer(deps.store, id).then((row) => {
        if (row === null || row.anonymized_at !== null) {
          notify(t('dk.err.not_found'), { error: true });
          return;
        }
        setForm({ mode: 'edit', id, initial: { name: row.name, phone: row.phone ?? '', gender: row.gender ?? '', birth_year: row.birth_year === null ? '' : String(row.birth_year), notes: row.notes ?? '' } });
      }, () => {
        notify(t('dk.err.generic'), { error: true });
      });
    },
    [deps, notify, t],
  );

  // F12 switches the person at the desk (not while someone is still to sign in).
  // F2 / F3 / Ctrl K are global (also while typing); every shortcut is off behind a dialog.
  useLayoutEffect(() => {
    if (who === null) return undefined;
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'F12') {
        event.preventDefault();
        setSwitching((open) => !open);
        return;
      }
      if (document.querySelector('[role="dialog"]') !== null) return;
      if ((event.ctrlKey || event.metaKey) && !event.altKey && (event.code === 'KeyK' || event.key.toLowerCase() === 'k')) {
        event.preventDefault();
        searchRef.current?.focus();
        searchRef.current?.select();
      } else if (event.key === 'F2') {
        event.preventDefault();
        setRoute((current) => (current.page === 'checkin' ? { ...current, focus: current.focus + 1 } : { page: 'checkin', customerId: null, query: '', nonce: current.nonce + 1, focus: current.focus + 1 }));
      } else if (event.key === 'F3') {
        event.preventDefault();
        newMember();
      } else if (event.key === 'F1') {
        event.preventDefault();
        setHelpOpen(true);
      }
    };
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('keydown', onKey);
    };
  }, [who, newMember]);

  if (failed && input === null) return <FailView onRetry={() => void reload()} />;
  if (input === null || staffList === null) return <BootView />;

  const state = shellState(input, now);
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

  // Why "Restart to update" waits: the update dialog itself is not one of them.
  const ui: WaitReason[] = [];
  if (shiftOpen === true) ui.push('shift');
  if (screen.dialogs - (updateOpen ? 1 : 0) > 0 || form !== null || switching) ui.push('dialog');
  if (screen.printing) ui.push('printing');
  if (status.restoreStep !== null) ui.push('restore');
  const waiting = waitReasons(ui, updates.holds, status.state === 'syncing');
  const update: UpdateUi | null =
    updates.ready === null
      ? null
      : {
          version: updates.ready.version,
          rollback: updates.ready.rollback,
          waiting,
          installing: updates.installing,
          error: updates.installError,
          onRestart: () => {
            if (updateOpen) void deps.updates.install(waiting);
            else {
              deps.updates.dismissInstallError();
              setUpdateOpen(true);
            }
          },
        };

  const env: PageEnv = {
    deps,
    ctx,
    staff: who,
    readOnly,
    requestOwner,
    refresh: `${version}:${status.lastPullAt ?? 0}`,
    changed: () => {
      setVersion((n) => n + 1);
    },
    notify,
    openMember: (customerId) => {
      go('members', { customerId });
    },
    sell: (customerId) => {
      go('sell', { customerId });
    },
    openSettings: () => {
      go('settings');
    },
    newMember,
    editMember,
    gymName: gym,
    remindUnlocked: remindFor === who.id,
    requestsUnlocked: requestsFor === who.id,
    update,
  };
  const canFollow = can(who, 'remind') || remindFor === who.id;

  /** Opens Follow-up: with `remind` at once, else after the owner's PIN. */
  const openFollowup = (): void => {
    if (canFollow) {
      go('followup');
      return;
    }
    void requestOwner({ code: 'followup_open', label: t('dk.owner.action.remind') }).then((ok) => {
      if (!ok) return;
      setRemindFor(who.id);
      go('followup');
    });
  };

  const canRequests = can(who, 'requests') || requestsFor === who.id;

  /** Opens Requests: with `requests` at once, else after the owner's PIN (refused: stay where we are). */
  const openRequests = (): void => {
    if (canRequests) {
      go('requests');
      return;
    }
    void requestOwner({ code: 'requests_open', label: t('dk.owner.action.requests') }).then((ok) => {
      if (!ok) return;
      setRequestsFor(who.id);
      go('requests');
    });
  };

  const canReports = can(who, 'reports') || reportsFor === who.id;

  /** Opens Reports: with `reports` at once, else after the owner's PIN (refused: stay where we are). */
  const openReports = (): void => {
    if (canReports) {
      go('reports');
      return;
    }
    void requestOwner({ code: 'reports_open', label: t('dk.owner.action.reports') }).then((ok) => {
      if (!ok) return;
      setReportsFor(who.id);
      go('reports');
    });
  };

  const openImport = (): void => {
    void requestOwner({ code: 'import_open', label: t('dk.owner.action.import') }).then((ok) => {
      if (!ok) return;
      setImportOk(true);
      go('import');
    });
  };

  const content =
    page === 'import' && importOk ? (
      <ImportLoader env={env} />
    ) : page === 'backup' ? (
      <BackupPage deps={deps} status={status} shell={state} readOnly={readOnly} requestOwner={requestOwner} onOpenImport={openImport} onChanged={() => { void reload(); onReload(); }} />
    ) : page === 'settings' ? (
      <SettingsPage env={env} />
    ) : page === 'sell' && route.customerId !== null ? (
      <SubscriptionPage key={route.nonce} env={env} customerId={route.customerId} />
    ) : page === 'cash' ? (
      <CashPage env={env} />
    ) : page === 'expenses' ? (
      <ExpensesPage env={env} />
    ) : page === 'sales' ? (
      <SalesPage env={env} />
    ) : page === 'checkin' ? (
      <CheckInPage env={env} focusTick={route.focus} />
    ) : page === 'followup' && canFollow ? (
      <FollowupPage env={env} />
    ) : page === 'requests' && canRequests ? (
      <RequestsPage env={env} />
    ) : page === 'reports' && canReports ? (
      <ReportsPage env={env} />
    ) : page === 'members' ? (
      <MembersPage key={route.nonce} env={env} customerId={route.customerId} query={route.query} />
    ) : input.deskState === 'revoked' ? (
      <RevokedView />
    ) : (
      <TodayPage env={env} onCheckIn={() => { go('checkin', { focus: route.focus + 1 }); }} onFollowup={openFollowup} onRequests={openRequests} />
    );

  return (
    <PhotosContext.Provider value={{ photos: deps.photos, tick: status.photosFetched }}>
      <ShellView
        gymName={gym}
        now={now}
        staff={who}
        chip={state.chip}
        lastSyncAt={lastSyncAt}
        banners={state.banners}
        noShift={shiftOpen === false && !readOnly && (page === 'today' || page === 'checkin' || page === 'members' || page === 'sales')}
        onOpenShift={() => { go('cash'); }}
        page={(page === 'followup' && !canFollow) || (page === 'requests' && !canRequests) || (page === 'reports' && !canReports) ? 'today' : page}
        showFollowup={canFollow}
        showRequests={canRequests}
        busy={busy}
        onNavigate={(next) => {
          if (next === 'reports') openReports();
          else go(next);
        }}
        onSwitch={() => { setSwitching(true); }}
        onHelp={() => { setHelpOpen(true); }}
        onBannerAction={bannerAction}
        search={{
          value: search,
          inputRef: searchRef,
          onChange: setSearch,
          onSubmit: () => {
            const query = search.trim();
            if (query === '') return;
            setSearch('');
            go('members', { query });
          },
          onClear: () => { setSearch(''); },
        }}
        notices={notices}
        parallelRun={parallel}
        update={update}
        reduceEffects={reduceEffects}
        onDismissNotice={dismissNotice}
      >
        {content}
      </ShellView>
      {form === null ? null : (
        <MemberFormPage
          env={env}
          mode={form.mode}
          customerId={form.mode === 'edit' ? form.id : null}
          initial={form.mode === 'edit' ? form.initial : EMPTY_FORM}
          onClose={() => { setForm(null); }}
        />
      )}
      {helpOpen ? (
        <DeskHelp
          offered={offeredDeskActions(who)}
          suggested={suggestedDesk(page, offeredDeskActions(who))}
          onClose={() => { setHelpOpen(false); }}
          onOpen={(action: DeskGuideAction) => {
            const def = DESK_ACTIONS.find((candidate) => candidate.id === action);
            if (def === undefined) return;
            setHelpOpen(false);
            go(def.page);
            if (def.target !== undefined) pulseTarget(def.target);
          }}
        />
      ) : null}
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
      {updateOpen && update !== null ? (
        <UpdateDialog
          update={update}
          onLater={() => {
            setUpdateOpen(false);
          }}
        />
      ) : null}
      {dialog}
    </PhotosContext.Provider>
  );
}
