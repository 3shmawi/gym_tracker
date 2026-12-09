import { useEffect, useState } from 'preact/hooks';
import { useI18n, type MessageKey } from '../i18n';
import { DeskApiError } from '../desksync/api';
import { writeTestCustomer } from '../desksync/debug';
import { PairingError } from '../desksync/pairing';
import type { DeskStore } from '../desksync/store';
import type { Syncer, SyncState, SyncStatus } from '../desksync/sync';

export interface DeskDeps {
  store: DeskStore;
  syncer: Syncer;
  pair: (code: string, deviceName: string) => Promise<void>;
}

const STATE_KEY: Record<SyncState, MessageKey> = {
  unpaired: 'desk.state.unpaired',
  idle: 'desk.state.idle',
  syncing: 'desk.state.syncing',
  offline: 'desk.state.offline',
  revoked: 'desk.state.revoked',
  cloud_expired: 'desk.state.cloud_expired',
};

const ERROR_KEY: Record<string, MessageKey> = {
  code_unknown: 'desk.err.code_unknown',
  code_expired: 'desk.err.code_expired',
  code_used: 'desk.err.code_used',
  throttled: 'desk.err.throttled',
  network: 'desk.err.network',
  bad_request: 'desk.err.bad_request',
  already_paired: 'desk.err.already_paired',
};

interface Info {
  paired: boolean | null;
  gymName: string;
  pulledThrough: string;
}

/** Azm Desk, phase W1a-2: a bare sync debug screen. The front desk screens arrive in later phases. */
export function DeskApp({ deps }: { deps: DeskDeps }) {
  const { t } = useI18n();
  const { store, syncer } = deps;
  const [status, setStatus] = useState<SyncStatus>(syncer.getStatus());
  const [info, setInfo] = useState<Info>({ paired: null, gymName: '', pulledThrough: '0' });

  async function load(): Promise<void> {
    const deskId = await store.getMeta('desk_id');
    setInfo({
      paired: deskId !== null,
      gymName: (await store.getMeta('gym_name')) ?? '',
      pulledThrough: (await store.getMeta('pulled_through')) ?? '0',
    });
  }

  useEffect(() => {
    const off = syncer.subscribe((next) => {
      setStatus(next);
      void load();
    });
    void syncer.refresh().then(load);
    return off;
  }, [syncer, store]);

  return (
    <div class="app">
      <main class="standalone">
        <div class="card roomy">
          <h1 class="h2">{t('desk.title')}</h1>
          {info.paired === null ? <p class="sub">{t('desk.loading')}</p> : null}
          {info.paired === false ? <PairForm deps={deps} onPaired={load} /> : null}
          {info.paired === true ? <Paired deps={deps} status={status} info={info} /> : null}
        </div>
      </main>
    </div>
  );
}

function errorText(error: unknown, t: (key: MessageKey) => string): string {
  const code = error instanceof DeskApiError || error instanceof PairingError ? error.code : '';
  return t(ERROR_KEY[code] ?? 'desk.err.other');
}

function PairForm({ deps, onPaired }: { deps: DeskDeps; onPaired: () => Promise<void> }) {
  const { t } = useI18n();
  const [code, setCode] = useState('');
  const [name, setName] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function submit(event: Event): Promise<void> {
    event.preventDefault();
    setBusy(true);
    setError(null);
    try {
      await deps.pair(code, name);
      await onPaired();
      void deps.syncer.syncNow();
    } catch (failure: unknown) {
      setError(errorText(failure, t));
    } finally {
      setBusy(false);
    }
  }

  return (
    <form class="stack" onSubmit={(e) => void submit(e)}>
      <div class="stack-sm">
        <h2 class="h3">{t('desk.pairTitle')}</h2>
        <p class="sub">{t('desk.pairBody')}</p>
      </div>
      <div class="field">
        <label for="desk-code">{t('desk.code')}</label>
        <input id="desk-code" class="in otp-in" value={code} maxLength={16} autoComplete="off" autoCapitalize="characters" onInput={(e) => {
            setCode(e.currentTarget.value);
          }} />
      </div>
      <div class="field">
        <label for="desk-name">{t('desk.deviceName')}</label>
        <input id="desk-name" class="in" value={name} maxLength={80} autoComplete="off" onInput={(e) => {
            setName(e.currentTarget.value);
          }} />
      </div>
      {error === null ? null : (
        <p class="errt" role="alert">
          {error}
        </p>
      )}
      <button class="btn pri block" type="submit" disabled={busy || code.trim() === '' || name.trim() === ''}>
        {busy ? t('desk.pairing') : t('desk.pair')}
      </button>
    </form>
  );
}

function Paired({ deps, status, info }: { deps: DeskDeps; status: SyncStatus; info: Info }) {
  const { t, lang } = useI18n();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const when = (ms: number | null) => (ms === null ? t('desk.never') : new Date(ms).toLocaleString(lang === 'ar' ? 'ar-EG-u-nu-latn' : 'en'));

  async function run(job: () => Promise<unknown>): Promise<void> {
    setBusy(true);
    setError(null);
    try {
      await job();
    } catch {
      setError(t('desk.err.other'));
    } finally {
      setBusy(false);
    }
  }

  return (
    <div class="stack">
      <dl class="kv">
        <dt>{t('desk.gym')}</dt>
        <dd>{info.gymName}</dd>
        <dt>{t('desk.state')}</dt>
        <dd>{t(STATE_KEY[status.state])}</dd>
        <dt>{t('desk.chainSeq')}</dt>
        <dd>{status.chainSeq}</dd>
        <dt>{t('desk.pending')}</dt>
        <dd>{status.pending}</dd>
        <dt>{t('desk.pulledThrough')}</dt>
        <dd>{info.pulledThrough}</dd>
        <dt>{t('desk.lastPush')}</dt>
        <dd>{when(status.lastPushAt)}</dd>
        <dt>{t('desk.lastPull')}</dt>
        <dd>{when(status.lastPullAt)}</dd>
        <dt>{t('desk.lastError')}</dt>
        <dd>{status.lastError ?? t('desk.none')}</dd>
      </dl>
      {error === null ? null : (
        <p class="errt" role="alert">
          {error}
        </p>
      )}
      <div class="row-between">
        <button class="btn pri" type="button" disabled={busy} onClick={() => {
            void run(() => deps.syncer.syncNow());
          }}>
          {t('desk.syncNow')}
        </button>
        <button
          class="btn"
          type="button"
          disabled={busy}
          onClick={() => {
            void run(async () => {
              await writeTestCustomer(deps.store);
              await deps.syncer.refresh();
            });
          }}
        >
          {t('desk.writeTest')}
        </button>
      </div>
    </div>
  );
}
