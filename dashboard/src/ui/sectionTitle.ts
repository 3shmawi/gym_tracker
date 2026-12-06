import type { I18n } from '../i18n';
import type { SectionId } from '../exercises/sections';

/** The heading of a section: its muscle, or "Written by you". */
export function sectionTitle(t: I18n['t'], id: SectionId): string {
  return id === 'own' ? t('plan.ownExercise') : t(`ex.muscle.${id}`);
}
