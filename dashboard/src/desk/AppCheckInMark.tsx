import { useI18n, type MessageKey } from '../i18n';
import type { TodayCheckIn } from '../desksync/checkin';
import { Icon } from '../ui/icons';

const HINT: Record<string, MessageKey> = {
  active: 'dk.ci.hint.active',
  frozen: 'dk.ci.hint.frozen',
  expired: 'dk.ci.hint.expired',
  not_started: 'dk.ci.hint.not_started',
  no_sessions: 'dk.ci.hint.no_sessions',
  none: 'dk.ci.hint.none',
};

/** The mark of a check-in a member made from the Azm app, and the flag when the app and the desk disagreed. */
export function AppCheckInMark({ row }: { readonly row: Pick<TodayCheckIn, 'source' | 'hint' | 'hintDiffers'> }) {
  const { t } = useI18n();
  if (row.source !== 'app') return null;
  const hint = row.hint === null ? undefined : HINT[row.hint];
  return (
    <>
      <span class="dk-appmark">
        <Icon name="phone" /> {t('dk.ci.fromApp')}
      </span>
      {row.hintDiffers && hint !== undefined ? <span class="dk-appflag">{t('dk.ci.hintDiffers', { hint: t(hint) })}</span> : null}
    </>
  );
}
