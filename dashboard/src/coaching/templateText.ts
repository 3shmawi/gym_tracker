import type { I18n } from '../i18n';
import { kcal, mealsOf, shownKcal, type MealTemplate } from './nutrition';
import { asRecord } from './coaching';

type T = I18n['t'];

/** "4 meals, 9 options" */
export function mealsSummary(t: T, template: MealTemplate): string {
  const meals = mealsOf(template.body) ?? [];
  const options = meals.reduce((n, m) => n + m.options.length, 0);
  return t('nutrition.tpl.mealsAndOptions', { meals: t('nutrition.tpl.meals', { n: meals.length }), options: t('nutrition.tpl.options', { n: options }) });
}

/** "1,800 kcal, 150 g protein" */
export function targetSummary(t: T, template: MealTemplate): string {
  const targets = asRecord(template.body?.targets);
  const [protein, carbs, fat] = [Number(targets.protein_g), Number(targets.carbs_g), Number(targets.fat_g)];
  return t('nutrition.tpl.target', { kcal: shownKcal(kcal(protein, carbs, fat)), protein });
}

export const templateSummary = (t: T, template: MealTemplate): string => `${mealsSummary(t, template)} · ${targetSummary(t, template)}`;
