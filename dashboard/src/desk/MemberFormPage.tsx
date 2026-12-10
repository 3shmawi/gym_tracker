import { useState } from 'preact/hooks';
import { createCustomer, updateCustomer } from '../desksync/customers';
import { useI18n, type MessageKey } from '../i18n';
import { errorField, errorKey } from './errorText';
import { MemberFormView, type FormField, type FormValues } from './MemberFormView';
import type { PageEnv } from './pageEnv';

const FIELDS: readonly string[] = ['name', 'phone', 'gender', 'birth_year', 'notes'];

/** Wires the member form to `createCustomer` / `updateCustomer`; closes on success. */
export function MemberFormPage({ env, mode, customerId, initial, onClose }: { readonly env: PageEnv; readonly mode: 'new' | 'edit'; readonly customerId: string | null; readonly initial: FormValues; readonly onClose: () => void }) {
  const { t } = useI18n();
  const [errors, setErrors] = useState<Partial<Record<FormField, MessageKey>>>({});
  const [general, setGeneral] = useState<MessageKey | null>(null);
  const [busy, setBusy] = useState(false);

  const submit = (values: FormValues): void => {
    setBusy(true);
    setErrors({});
    setGeneral(null);
    const actor = { staff: env.staff };
    const save = async (): Promise<void> => {
      if (mode === 'new') {
        const made = await createCustomer(env.ctx, actor, values);
        env.changed();
        onClose();
        env.notify(t('dk.mf.created', { barcode: made.barcode }));
        env.openMember(made.id);
        return;
      }
      if (customerId === null) return;
      await updateCustomer(env.ctx, actor, customerId, values);
      env.changed();
      onClose();
      env.notify(t('dk.mf.saved'));
    };
    save()
      .catch((error: unknown) => {
        const field = errorField(error);
        if (field !== null && FIELDS.includes(field)) setErrors({ [field]: errorKey(error) });
        else setGeneral(errorKey(error));
      })
      .finally(() => {
        setBusy(false);
      });
  };

  return <MemberFormView mode={mode} initial={initial} errors={errors} general={general} busy={busy} onSubmit={submit} onCancel={onClose} />;
}
