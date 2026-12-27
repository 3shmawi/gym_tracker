// The screens that only say something.
import { ORIGIN } from '../core/origin.ts';
import { useI18n } from '../i18n/index.ts';
import { Banner, Button, Tile, Title } from '../ui/parts.tsx';

export function Done({ recovery, onSignIn }: { recovery: boolean; onSignIn: () => void }) {
  const { t } = useI18n();
  return (
    <>
      <Tile tone="ok" icon="check" big />
      <Title>{t.doneTitle}</Title>
      {recovery && (
        <Banner tone="warn" icon="alert" title={t.deleteOld} testid="delete-old" />
      )}
      <Button kind="primary" full icon="face" onClick={onSignIn} testid="done-sign-in">
        {t.signInNow}
      </Button>
    </>
  );
}

export function Expired({ enrol, onNext, onSignIn }: { enrol: boolean; onNext: () => void; onSignIn: () => void }) {
  const { t } = useI18n();
  return (
    <>
      <Tile tone="ok" icon="lock" big />
      <div>
        <Title>{enrol ? t.enrolExpiredTitle : t.expiredTitle}</Title>
        <p class="sub">{enrol ? t.enrolExpiredBody : t.expiredBody}</p>
      </div>
      <Button kind="primary" full icon={enrol ? 'key' : 'face'} onClick={onNext} testid="expired-next">
        {enrol ? t.newCode : t.signInAgain}
      </Button>
      {/* The answer that setup finished may have been lost on the way. */}
      {enrol && (
        <Button kind="quiet" full onClick={onSignIn} testid="expired-sign-in">
          {t.backToSignIn}
        </Button>
      )}
    </>
  );
}

export function Off({ onRetry }: { onRetry: () => void }) {
  const { t } = useI18n();
  return (
    <>
      <Tile tone="warn" icon="off" big />
      <div>
        <Title>{t.offTitle}</Title>
        <p class="sub">{t.offBody}</p>
      </div>
      <Button full onClick={onRetry}>
        {t.retry}
      </Button>
    </>
  );
}

export function Unsupported() {
  const { t } = useI18n();
  return (
    <>
      <Tile tone="warn" icon="alert" big />
      <div>
        <Title>{t.unsupportedTitle}</Title>
        <p class="sub">{t.unsupportedBody}</p>
      </div>
    </>
  );
}

/** Not a link: a page at another address must not send anyone anywhere. */
export function WrongAddress() {
  const { t } = useI18n();
  return (
    <>
      <Tile tone="danger" icon="alert" big />
      <div>
        <Title>{t.addressTitle}</Title>
        <p class="sub">
          <bdi dir="ltr">{ORIGIN}</bdi>
        </p>
      </div>
    </>
  );
}
