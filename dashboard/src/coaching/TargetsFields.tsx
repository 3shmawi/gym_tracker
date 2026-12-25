import { useI18n } from '../i18n';
import { Icon } from '../ui/icons';
import { kcal, parseGrams, shownKcal, type Form, type Problem } from './nutrition';

export type TargetKey = 'protein' | 'carbs' | 'fat' | 'water';

const FIELDS = [
  ['protein', 'nutrition.protein'],
  ['carbs', 'nutrition.carbs'],
  ['fat', 'nutrition.fat'],
  ['water', 'nutrition.water'],
] as const;

/** The calories of the typed targets, or null while a macro doesn't parse. */
export function typedKcal(values: Pick<Form, 'protein' | 'carbs' | 'fat'>): number | null {
  const [protein, carbs, fat] = [parseGrams(values.protein), parseGrams(values.carbs), parseGrams(values.fat)];
  return protein !== null && carbs !== null && fat !== null ? kcal(protein, carbs, fat) : null;
}

/** The four daily targets and what they add up to (a client's plan and a meal template). */
export function TargetsFields({ values, problem, onType }: { readonly values: Pick<Form, TargetKey>; readonly problem: Problem | null; readonly onType: (key: TargetKey, value: string) => void }) {
  const { t } = useI18n();
  const total = typedKcal(values);
  return (
    <>
      <div class="nut-fields">
        {FIELDS.map(([key, label]) => (
          <div key={key} class="field">
            <label for={`nut-${key}`}>{t(label)}</label>
            <input id={`nut-${key}`} class={`in${problem === key ? ' bad' : ''}`} inputMode={key === 'water' ? 'decimal' : 'numeric'} autocomplete="off" dir="ltr" maxLength={8} value={values[key]} aria-invalid={problem === key} data-testid={`nutrition-${key}`} onInput={(event) => { onType(key, event.currentTarget.value); }} />
          </div>
        ))}
      </div>
      {total !== null ? (
        <p class="sub" data-testid="nutrition-kcal">
          <b>{t('nutrition.kcal', { kcal: total })}</b> {t('nutrition.kcalSeen', { shown: shownKcal(total) })}
        </p>
      ) : null}
    </>
  );
}

export function FieldError({ text, testId }: { readonly text: string; readonly testId?: string }) {
  return <span class="errt" data-testid={testId}><Icon name="alert" />{text}</span>;
}
