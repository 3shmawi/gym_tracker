import { useCallback, useEffect, useState } from 'preact/hooks';
import { checkIntegrity, type PairingStep } from '../desksync/deskState';
import { pairingStep } from '../desksync/pairing';
import { DebugView } from './DebugView';
import type { DeskDeps } from './deps';
import { PairingPage } from './PairingPage';
import { RepairPage } from './RepairPage';
import { ShellPage } from './ShellPage';
import { BootView, FailView } from './StateViews';

type Boot = { kind: 'loading' } | { kind: 'fail' } | { kind: 'pairing'; step: PairingStep } | { kind: 'repair' } | { kind: 'shell' };

/**
 * Azm Desk: decides what the window shows (docs/features/desk.md, W1b UI):
 * pairing until the first run is done, repair mode when the daily integrity
 * check failed, else the shell. The old sync debug screen stays in dev builds
 * (`#debug`) only.
 */
export function DeskApp({ deps }: { readonly deps: DeskDeps }) {
  const [boot, setBoot] = useState<Boot>({ kind: 'loading' });

  const load = useCallback(async () => {
    try {
      const step = await pairingStep({ store: deps.store, pin: deps.pin });
      if (step !== 'done') {
        setBoot({ kind: 'pairing', step });
        return;
      }
      const integrity = await checkIntegrity({ store: deps.store, pin: deps.pin }, Date.now());
      setBoot(integrity === 'corrupt' ? { kind: 'repair' } : { kind: 'shell' });
    } catch {
      setBoot({ kind: 'fail' });
    }
  }, [deps]);

  useEffect(() => {
    void load();
  }, [load]);

  if (import.meta.env.DEV && window.location.hash === '#debug') return <DebugView deps={deps} />;

  switch (boot.kind) {
    case 'loading':
      return <BootView />;
    case 'fail':
      return (
        <FailView
          onRetry={() => {
            setBoot({ kind: 'loading' });
            void load();
          }}
        />
      );
    case 'pairing':
      return <PairingPage deps={deps} initial={boot.step} onDone={() => { setBoot({ kind: 'loading' }); void load(); }} />;
    case 'repair':
      return <RepairPage deps={deps} onRepaired={() => { setBoot({ kind: 'loading' }); void load(); }} />;
    case 'shell':
      return <ShellPage deps={deps} onReload={() => undefined} />;
  }
}
