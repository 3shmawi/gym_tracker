import { useEffect, useState } from 'preact/hooks';
import { useI18n } from '../i18n';
import { restoreFromLocal, type LocalCopy } from '../desksync/backup';
import { checkIntegrity } from '../desksync/deskState';
import type { DeskDeps } from './deps';
import { useOwnerGate } from './OwnerGate';
import { RepairView } from './StateViews';

/** Repair mode: the daily check failed. The newest local copy goes back after the owner PIN. */
export function RepairPage({ deps, onRepaired }: { readonly deps: DeskDeps; readonly onRepaired: () => void }) {
  const { t } = useI18n();
  const [copies, setCopies] = useState<LocalCopy[]>([]);
  const [busy, setBusy] = useState(false);
  const [failed, setFailed] = useState(false);
  const { requestOwner, dialog } = useOwnerGate(deps.staff);

  useEffect(() => {
    deps.backup.localList().then(setCopies, () => {
      setCopies([]);
    });
  }, [deps.backup]);

  const newest = copies.reduce<LocalCopy | null>((best, copy) => (best === null || copy.at > best.at ? copy : best), null);

  const repair = async (): Promise<void> => {
    if (newest === null) return;
    if (!(await requestOwner({ code: 'repair_from_copy', label: t('dk.repair.action'), warning: t('dk.owner.restoreWarn') }))) return;
    setBusy(true);
    setFailed(false);
    try {
      await restoreFromLocal(deps.backup, newest.name);
      const result = await checkIntegrity(deps, Date.now(), true);
      if (result === 'ok') {
        onRepaired();
        return;
      }
      setFailed(true);
    } catch {
      setFailed(true);
    } finally {
      setBusy(false);
    }
  };

  return (
    <>
      <RepairView hasCopies={newest !== null} busy={busy} failed={failed} onRepair={() => void repair()} />
      {dialog}
    </>
  );
}
