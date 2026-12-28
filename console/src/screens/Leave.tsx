// Asks before typed text is thrown away, on every page that has some.
import { useState } from 'preact/hooks';
import { useI18n } from '../i18n/index.ts';
import { Button, Dialog } from '../ui/parts.tsx';

export function useLeave(dirty: boolean, body: string) {
  const { t } = useI18n();
  /** Where the person was going when asked. */
  const [leaving, setLeaving] = useState<{ go: () => void } | null>(null);
  return {
    /** Goes at once, or asks first when there is unsaved text. */
    leave: (go: () => void) => {
      if (dirty) setLeaving({ go });
      else go();
    },
    dialog: leaving && (
      <Dialog title={t.leaveTitle} onClose={() => { setLeaving(null); }}>
        <p>{body}</p>
        <div class="actions">
          <Button onClick={() => { setLeaving(null); }} testid="leave-stay">
            {t.leaveStay}
          </Button>
          <Button kind="danger" onClick={leaving.go} testid="leave-go">
            {t.leaveGo}
          </Button>
        </div>
      </Dialog>
    ),
  };
}
