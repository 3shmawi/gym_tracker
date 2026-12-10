import { useState } from 'preact/hooks';
import { normalizePin } from '../desksync/pin';
import type { StaffRow } from '../desksync/staff';
import type { DeskDeps } from './deps';
import { useNow, usePinKeys } from './hooks';
import { PIN_LENGTH } from './PinPad';
import { StaffSwitchView, type SwitchMessage } from './StaffSwitchView';

/**
 * Wires the staff switch: the PIN is kept in this component only, checked in
 * Rust, and cleared after every try and on unmount. A fifth wrong try shows
 * the lockout with its countdown.
 */
export function StaffSwitchPage({ deps, staff, closable, onUnlocked, onClose }: { readonly deps: Pick<DeskDeps, 'staff'>; readonly staff: StaffRow[]; readonly closable: boolean; readonly onUnlocked: () => void; readonly onClose: () => void }) {
  const [selectedId, setSelectedId] = useState<string | null>(() => deps.staff.current?.id ?? staff[0]?.id ?? null);
  const [typed, setTyped] = useState('');
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<SwitchMessage>(null);
  const [locks, setLocks] = useState<Record<string, number>>({});
  const selected = staff.find((s) => s.id === selectedId) ?? null;
  const until = selectedId === null ? undefined : locks[selectedId];
  const now = useNow(until === undefined ? null : 1000);
  const locked = selected !== null && until !== undefined && until > now;

  const confirm = (): void => {
    if (selectedId === null || typed.length !== PIN_LENGTH || busy) return;
    const id = selectedId;
    const pin = typed;
    setTyped('');
    setBusy(true);
    setMessage(null);
    deps.staff
      .unlock(id, pin)
      .then(
        (result) => {
          if (result.ok) {
            onUnlocked();
          } else if (result.lockedUntil !== null && result.lockedUntil > Date.now()) {
            const lockedUntil = result.lockedUntil;
            setLocks((current) => ({ ...current, [id]: lockedUntil }));
          } else {
            setMessage({ kind: 'wrong', triesLeft: result.triesLeft });
          }
        },
        (error: unknown) => {
          setMessage(error === 'no_pin' ? { kind: 'no_pin' } : { kind: 'error' });
        },
      )
      .finally(() => {
        setBusy(false);
      });
  };

  usePinKeys(
    !locked && selected !== null,
    {
      onDigit: (digit) => {
        if (!busy) setTyped((value) => (value.length < PIN_LENGTH ? value + digit : value));
      },
      onBackspace: () => {
        setTyped((value) => value.slice(0, -1));
      },
      onEnter: confirm,
      onEscape: () => {
        if (typed === '') return false;
        setTyped('');
        return true;
      },
    },
    normalizePin,
  );

  return (
    <StaffSwitchView
      staff={staff}
      selectedId={selectedId}
      digits={typed.length}
      busy={busy}
      message={message}
      lock={locked && selected !== null && until !== undefined ? { name: selected.name, until } : null}
      now={now}
      closable={closable}
      onSelect={(id) => {
        setSelectedId(id);
        setTyped('');
        setMessage(null);
      }}
      onDigit={(digit) => {
        setTyped((value) => (value.length < PIN_LENGTH ? value + digit : value));
      }}
      onClear={() => {
        setTyped('');
      }}
      onConfirm={confirm}
      onClose={onClose}
      onOther={() => {
        const other = staff.find((s) => s.id !== selectedId);
        setSelectedId(other?.id ?? selectedId);
        setTyped('');
        setMessage(null);
      }}
    />
  );
}
