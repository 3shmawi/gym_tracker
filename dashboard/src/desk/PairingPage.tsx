import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import { useHold } from './updateUi';
import { useI18n } from '../i18n';
import { PairingError, type PairingCode, type PairingProgress } from '../desksync/pairing';
import type { PairingStep } from '../desksync/deskState';
import { normalizePin } from '../desksync/pin';
import type { DeskDeps } from './deps';
import { usePinKeys } from './hooks';
import { CODE_LENGTH, CodeStep, PinStep, RestoreStep } from './PairingView';
import { PIN_LENGTH } from './PinPad';
import { captureException } from './monitoring';

const CODE_ERRORS: ReadonlySet<string> = new Set(['code_unknown', 'code_expired', 'code_used']);
const KNOWN: ReadonlySet<string> = new Set(['code_unknown', 'code_expired', 'code_used', 'throttled', 'offline', 'bad_pin', 'error']);

function codeOf(error: unknown): PairingCode {
  const code = error instanceof PairingError ? error.code : 'error';
  return KNOWN.has(code) ? (code as PairingCode) : 'error';
}

const startStep = (step: PairingStep): 1 | 2 | 3 => (step === 'code' ? 1 : step === 'owner_pin' ? 2 : 3);

/**
 * First run (board 2): code → owner PIN → restore. The code and the PIN live in
 * this component's memory only until `completePairing` answers; they are
 * cleared on success, on leaving the step and on unmount. A restart resumes at
 * the step `pairingStep` reports.
 */
export function PairingPage({ deps, initial, onDone }: { readonly deps: DeskDeps; readonly initial: PairingStep; readonly onDone: () => void }) {
  const { t } = useI18n();
  const resumed = initial !== 'code';
  const [step, setStep] = useState<1 | 2 | 3>(startStep(initial));
  const [code, setCode] = useState<string[]>(() => Array.from({ length: CODE_LENGTH }, () => ''));
  const [deviceName, setDeviceName] = useState(() => t('dk.pair.deviceDefault'));
  const [codeError, setCodeError] = useState<PairingCode | null>(null);
  const [phase, setPhase] = useState<'first' | 'again'>('first');
  const [typed, setTyped] = useState('');
  const [pinMessage, setPinMessage] = useState<'mismatch' | PairingCode | null>(null);
  const [progress, setProgress] = useState<PairingProgress>('pair');
  const [gym, setGym] = useState<string | null>(null);
  const [runError, setRunError] = useState<PairingCode | null>(null);
  const [busy, setBusy] = useState(false);
  useHold(deps.updates, 'pairing', busy);
  const firstPin = useRef('');
  const confirmedPin = useRef('');
  const alive = useRef(true);

  useEffect(() => {
    alive.current = true;
    return () => {
      alive.current = false;
      firstPin.current = '';
      confirmedPin.current = '';
    };
  }, []);

  const run = useCallback(
    async (ownerPin: string) => {
      setStep(3);
      setBusy(true);
      setRunError(null);
      setProgress('pair');
      try {
        await deps.completePairing({
          code: code.join(''),
          deviceName: deviceName.trim(),
          ownerPin,
          ownerName: t('dk.sw.role.owner'),
          onProgress: (next) => {
            if (!alive.current) return;
            setProgress(next);
            if (next !== 'pair' && next !== 'owner_pin') void deps.store.getMeta('gym_name').then((name) => { if (alive.current) setGym(name); });
          },
        });
        confirmedPin.current = '';
        if (alive.current) onDone();
      } catch (error: unknown) {
        if (!alive.current) return;
        const failure = codeOf(error);
        if (CODE_ERRORS.has(failure)) {
          confirmedPin.current = '';
          // A used or expired code can't work again: empty the boxes for a new one.
          if (failure !== 'code_unknown') setCode(Array.from({ length: CODE_LENGTH }, () => ''));
          setStep(1);
          setCodeError(failure);
        } else if (failure === 'bad_pin') {
          setStep(2);
          setPhase('first');
          setPinMessage('bad_pin');
        } else {
          if (failure === 'error') captureException(error, 'pairing');
          setRunError(failure);
        }
      } finally {
        if (alive.current) setBusy(false);
      }
    },
    [deps, code, deviceName, onDone, t],
  );

  // A restart in the middle of the restore continues by itself.
  useEffect(() => {
    if (initial === 'restore') void run('');
    // Once, at mount.
  }, []);

  const confirm = (): void => {
    if (typed.length !== PIN_LENGTH) return;
    const pin = normalizePin(typed);
    setTyped('');
    setPinMessage(null);
    if (phase === 'first') {
      firstPin.current = pin;
      setPhase('again');
      return;
    }
    if (pin !== firstPin.current) {
      firstPin.current = '';
      setPhase('first');
      setPinMessage('mismatch');
      return;
    }
    firstPin.current = '';
    confirmedPin.current = pin;
    void run(pin);
  };

  const back = (): boolean => {
    if (typed !== '') {
      setTyped('');
      return true;
    }
    if (phase === 'again') {
      firstPin.current = '';
      setPhase('first');
      return true;
    }
    if (!resumed) {
      setStep(1);
      return true;
    }
    return false;
  };

  const handlers = {
    onDigit: (digit: string) => {
      setTyped((value) => (value.length < PIN_LENGTH ? value + digit : value));
    },
    onBackspace: () => {
      setTyped((value) => value.slice(0, -1));
    },
    onEnter: confirm,
    onEscape: back,
  };
  usePinKeys(step === 2, handlers, normalizePin);

  return (
    <main class="dk-center-page">
      {step === 1 ? (
        <CodeStep
          code={code}
          deviceName={deviceName}
          error={codeError}
          onCode={(next) => {
            setCode(next);
            setCodeError(null);
          }}
          onDeviceName={setDeviceName}
          onNext={() => {
            setCodeError(null);
            setPinMessage(null);
            // Every visit starts at "choose a PIN": an earlier visit may have ended at "again".
            firstPin.current = '';
            setPhase('first');
            setTyped('');
            setStep(2);
          }}
        />
      ) : null}
      {step === 2 ? (
        <PinStep
          phase={phase}
          digits={typed.length}
          message={pinMessage}
          canGoBack={!resumed}
          onDigit={handlers.onDigit}
          onClear={() => {
            setTyped('');
          }}
          onConfirm={confirm}
          onBack={() => {
            firstPin.current = '';
            setPhase('first');
            setTyped('');
            setStep(1);
          }}
        />
      ) : null}
      {step === 3 ? (
        <RestoreStep
          gym={gym}
          progress={progress}
          error={runError}
          busy={busy}
          onRetry={() => {
            void run(confirmedPin.current);
          }}
        />
      ) : null}
    </main>
  );
}
