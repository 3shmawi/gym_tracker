import { useCallback, useEffect, useMemo, useRef, useState } from 'preact/hooks';
import { goLive, ImportError, importState, loadExisting, runImport, type ImportReport, type ImportState } from '../importer/run';
import { changeMapping, guessMapping } from '../importer/generic';
import { type Mapping, type MappingChange } from '../importer/mapping';
import { buildPlan, type Existing } from '../importer/plan';
import { readAccessFile, type ReadOutcome } from '../importer/readClient';
import type { SourceDb } from '../importer/source';
import { businessDate } from '../desksync/days';
import { loadSettings } from '../desksync/settings';
import { useHold } from './updateUi';
import { useI18n } from '../i18n';
import { StateBlock } from '../ui/states';
import { useActionDialog } from './ActionDialog';
import { errorKey } from './errorText';
import { useNow } from './hooks';
import { ImportView, readErrorKey, type ImportStep, type RunFailure, type TableInfo } from './ImportView';
import type { PageEnv } from './pageEnv';
import { LoadingBlock } from './StateViews';

type Loaded = { kind: 'loading' } | { kind: 'error' } | { kind: 'ready'; state: ImportState; existing: Existing; today: string };

/**
 * Wires the import wizard to the desk. Reached from the Backup page after the
 * owner PIN (`ShellPage` only mounts it then), so writes here run as the owner.
 * The file is read in a worker and never leaves this PC.
 */
export function ImportPage({ env, readFile = readAccessFile }: { readonly env: PageEnv; readonly readFile?: (file: File) => Promise<ReadOutcome> }) {
  const { t, lang } = useI18n();
  const now = useNow(30_000);
  const { ask, dialog } = useActionDialog();
  const input = useRef<HTMLInputElement>(null);
  const [loaded, setLoaded] = useState<Loaded>({ kind: 'loading' });
  const [step, setStep] = useState<ImportStep>(1);
  const [file, setFile] = useState<{ name: string; size: number } | null>(null);
  const [reading, setReading] = useState(false);
  const [error, setError] = useState<ReturnType<typeof readErrorKey> | null>(null);
  const [db, setDb] = useState<SourceDb | null>(null);
  const [mapping, setMapping] = useState<Mapping | null>(null);
  const [progress, setProgress] = useState<{ done: number; total: number } | null>(null);
  const [failure, setFailure] = useState<RunFailure | null>(null);
  const [report, setReport] = useState<ImportReport | null>(null);
  const [busy, setBusy] = useState(false);
  // An update waits while a file is read or rows are imported.
  useHold(env.deps.updates, 'import', busy || reading || progress !== null);
  const actor = useMemo(() => ({ staff: env.staff, ownerApproved: true }), [env.staff]);
  const { store } = env.deps;

  const load = useCallback(async () => {
    try {
      const [state, existing, settings] = await Promise.all([importState(env.ctx), loadExisting(env.ctx), loadSettings(store)]);
      setLoaded({ kind: 'ready', state, existing, today: businessDate(env.ctx, settings) });
    } catch {
      setLoaded({ kind: 'error' });
    }
  }, [env.ctx, store]);

  useEffect(() => {
    void load();
  }, [load]);

  const oldPackageName = t('dk.imp.oldPackage');
  const plan = useMemo(() => {
    if (loaded.kind !== 'ready' || db === null || mapping === null) return null;
    return buildPlan(db, mapping, loaded.existing, loaded.today, { oldPackageName });
    // `lang` is in the list: the "Old package" name follows the language.
  }, [loaded, db, mapping, oldPackageName, lang]);

  const tables: TableInfo[] = useMemo(() => (db === null ? [] : db.tables().map((x) => ({ name: x.name, columns: db.columns(x.name) }))), [db]);

  if (loaded.kind === 'loading') return <LoadingBlock />;
  if (loaded.kind === 'error') {
    return (
      <StateBlock icon="alert" tone="err" title={t('dk.fail.title')}>
        <p class="sub">{t('dk.fail.body')}</p>
        <button
          type="button"
          class="btn pri"
          onClick={() => {
            setLoaded({ kind: 'loading' });
            void load();
          }}
        >
          {t('dk.retry')}
        </button>
      </StateBlock>
    );
  }

  const reset = (): void => {
    setStep(1);
    setFile(null);
    setDb(null);
    setMapping(null);
    setError(null);
    setProgress(null);
    setFailure(null);
    setReport(null);
  };

  const pick = async (picked: File): Promise<void> => {
    setError(null);
    setReading(true);
    setFile({ name: picked.name, size: picked.size });
    try {
      const outcome = await readFile(picked);
      if (!outcome.ok) {
        setFile(null);
        setError(readErrorKey(outcome.code));
        return;
      }
      setDb(outcome.db);
      setMapping(guessMapping(outcome.db));
      setStep(2);
    } finally {
      setReading(false);
    }
  };

  const doImport = async (): Promise<void> => {
    if (plan === null) return;
    setBusy(true);
    setError(null);
    setFailure(null);
    setReport(null);
    setProgress({ done: 0, total: plan.bundles.length });
    setStep(3);
    try {
      const result = await runImport(env.ctx, actor, plan, { onProgress: setProgress });
      setReport(result);
      env.changed();
      await load();
    } catch (cause: unknown) {
      if (cause instanceof ImportError && cause.code === 'failed') {
        setFailure({ done: cause.done, total: cause.total, key: errorKey(cause.cause) });
      } else if (cause instanceof ImportError) {
        setStep(2);
        setError(cause.code === 'live' ? 'dk.imp.err.live' : 'dk.imp.err.nothing');
        await load();
      } else {
        setFailure({ done: 0, total: plan.bundles.length, key: errorKey(cause) });
      }
    } finally {
      setBusy(false);
    }
  };

  const startWorking = async (): Promise<void> => {
    setError(null);
    if (!(await env.requestOwner({ code: 'import_go_live', label: t('dk.owner.action.goLive') }))) return;
    const done = await ask({
      title: t('dk.imp.live.confirmTitle'),
      body: t('dk.imp.live.confirmBody'),
      confirm: t('dk.imp.live.button'),
      run: () => goLive(env.ctx, actor),
    });
    if (!done) return;
    env.changed();
    await load();
  };

  return (
    <>
      <ImportView
        step={step}
        state={loaded.state}
        file={file}
        reading={reading}
        error={error}
        plan={plan}
        mapping={mapping}
        tables={tables}
        oldPackageName={oldPackageName}
        progress={progress}
        failure={failure}
        report={report}
        busy={busy}
        readOnly={env.readOnly}
        now={now}
        fileInput={input}
        onChooseFile={() => { input.current?.click(); }}
        onFile={(picked) => void pick(picked)}
        onOtherFile={reset}
        onMapping={(change: MappingChange) => {
          if (db !== null && mapping !== null) setMapping(changeMapping(db, mapping, change));
        }}
        onImport={() => void doImport()}
        onBack={reset}
        onNext={() => { setStep(4); }}
        onAgain={reset}
        onLive={() => void startWorking()}
      />
      {dialog}
    </>
  );
}
