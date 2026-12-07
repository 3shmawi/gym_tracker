import type { I18n } from '../i18n';
import type { GymSection } from '../exercises/gymSections';
import type { ArrangedGroup, ArrangedSection, SectionId } from '../exercises/sections';
import type { PlanName } from '../plans/model';

/** The heading of a section: its muscle, or "Written by you". */
export function sectionTitle(t: I18n['t'], id: SectionId): string {
  return id === 'own' ? t('plan.ownExercise') : t(`ex.muscle.${id}`);
}

/** A gym's name for a section: the page's language first, the other when that one is empty. */
export function gymName(lang: I18n['lang'], name: PlanName): string {
  const first = lang === 'ar' ? name.ar : name.en;
  return first !== '' ? first : lang === 'ar' ? name.en : name.ar;
}

/** The heading of a shown section (built-in, gym, written by you or hidden). */
export function arrangedTitle(t: I18n['t'], lang: I18n['lang'], section: Pick<ArrangedSection<unknown>, 'kind' | 'muscle' | 'gym'>): string {
  if (section.kind === 'gym' && section.gym) return gymName(lang, section.gym.name);
  if (section.kind === 'hidden') return t('gs.hidden');
  if (section.kind === 'muscle' && section.muscle) return sectionTitle(t, section.muscle);
  return sectionTitle(t, 'own');
}

/** The sub-heading of a group, or null for a gym section's own exercises. */
export function groupTitle(t: I18n['t'], lang: I18n['lang'], group: Pick<ArrangedGroup<unknown>, 'heading'>): string | null {
  switch (group.heading.kind) {
    case 'sub':
      return t(`ex.sub.${group.heading.sub}`);
    case 'gym':
      return gymName(lang, group.heading.section.name);
    default:
      return null;
  }
}

/** Where a built-in exercise sits: "Legs › Quads" (a one-target section is just "Core"). */
export function builtInPath(t: I18n['t'], muscle: string, sub: string | null): string {
  return sub ? t('gs.builtIn', { section: muscle, sub }) : muscle;
}

/** A gym section for a select: sub-sections are indented. */
export function gymSectionLabel(lang: I18n['lang'], section: GymSection, indent: boolean): string {
  return `${indent ? '   ' : ''}${gymName(lang, section.name)}`;
}
