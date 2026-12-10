import type { ComponentChildren } from 'preact';
import { useState } from 'preact/hooks';
import type { StaffSession } from '../desksync/staff';
import type { OwnerRequest, RequestOwner } from './BackupPage';
import { OwnerPinView } from './OwnerPinView';

interface Pending {
  request: OwnerRequest;
  resolve: (ok: boolean) => void;
}

/**
 * `requestOwner(...)` opens the owner PIN dialog and answers true once the PIN
 * was right (and `owner_pin_used` is logged), false when it is cancelled.
 * Render `dialog` somewhere in the tree.
 */
export function useOwnerGate(staff: Pick<StaffSession, 'ownerApprove'>): { requestOwner: RequestOwner; dialog: ComponentChildren } {
  const [pending, setPending] = useState<Pending | null>(null);
  const [wrong, setWrong] = useState(false);
  const [busy, setBusy] = useState(false);

  const requestOwner: RequestOwner = (request) =>
    new Promise<boolean>((resolve) => {
      setWrong(false);
      setBusy(false);
      setPending({ request, resolve });
    });

  const finish = (ok: boolean): void => {
    pending?.resolve(ok);
    setPending(null);
  };

  const dialog =
    pending === null ? null : (
      <OwnerPinView
        action={pending.request.label}
        extra={pending.request.warning}
        wrong={wrong}
        busy={busy}
        onCancel={() => {
          finish(false);
        }}
        onSubmit={(pin) => {
          setBusy(true);
          setWrong(false);
          void staff
            .ownerApprove(pin, pending.request.code)
            .then(
              (ok) => ok,
              () => false,
            )
            .then((ok) => {
              setBusy(false);
              if (ok) finish(true);
              else setWrong(true);
            });
        }}
      />
    );
  return { requestOwner, dialog };
}
