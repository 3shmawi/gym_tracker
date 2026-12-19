import type { ActivityRow, GymField } from '../activity/activity';
import { libraryExercise } from '../exercises/catalog';
import type { Lang } from '../core/prefs';
import type { I18n, MessageKey } from '../i18n';
import { formatDate, roleLabel } from './memberText';

type T = I18n['t'];

const FIELD_KEYS: Readonly<Record<GymField, MessageKey>> = {
  name: 'activity.field.name',
  logo_path: 'activity.field.logo_path',
  history_after_end: 'activity.field.history_after_end',
  brand_color: 'activity.field.brand_color',
};

/** Who and what a row names: ids resolved to the names the page loaded (never stored in the log). */
export interface ActivityNames {
  readonly names: ReadonlyMap<string, string>;
}

function exerciseName(t: T, lang: Lang, id: string | undefined): string {
  const found = id ? libraryExercise(id) : undefined;
  if (!found) return t('activity.anExercise');
  return lang === 'ar' ? found.ar : found.en;
}

/** "{actor}" for a row: the person's name, or "Someone who has left". */
export function actorText(t: T, row: ActivityRow, ctx: ActivityNames): string {
  return (row.actorId ? ctx.names.get(row.actorId) : undefined) ?? t('activity.someoneLeft');
}

/** The sentence after the actor's name, in the page's language. */
export function activitySentence(t: T, lang: Lang, row: ActivityRow, ctx: ActivityNames): string {
  const member = (row.targetId ? ctx.names.get(row.targetId) : undefined) ?? t('activity.formerMember');
  const d = row.details;
  switch (row.kind) {
    case 'member_added':
      return t('activity.s.member_added', { member });
    case 'member_ended':
      return t('activity.s.member_ended', { member });
    case 'member_renamed':
      return t('activity.s.member_renamed', { member });
    case 'member_permissions_changed':
      return t('activity.s.member_permissions_changed', { member });
    case 'member_role_changed':
      return t('activity.s.member_role_changed', { member, role: d.to ? roleLabel(t, d.to) : roleLabel(t, 'trainee') });
    case 'staff_access_changed':
      return t('activity.s.staff_access_changed', { member });
    case 'captain_invited':
      return t('activity.s.captain_invited', { member });
    case 'captain_invite_resent':
      return t('activity.s.captain_invite_resent', { member });
    case 'captain_invite_revoked':
      return t('activity.s.captain_invite_revoked', { member });
    case 'captain_invite_declined':
      return t('activity.s.captain_invite_declined');
    case 'captain_joined':
      return t('activity.s.captain_joined');
    case 'plan_saved':
      return d.days === 1 ? t('activity.s.plan_saved_one', { member }) : t('activity.s.plan_saved', { member, days: d.days ?? 0 });
    case 'plan_template_applied':
      return t('activity.s.plan_template_applied', { member });
    case 'template_created':
      return t('activity.s.template_created');
    case 'template_updated':
      return t('activity.s.template_updated');
    case 'template_deleted':
      return t('activity.s.template_deleted');
    case 'exercise_pictures_saved':
      return t('activity.s.exercise_pictures_saved', { exercise: exerciseName(t, lang, d.exerciseId) });
    case 'exercise_video_set':
      return t('activity.s.exercise_video_set', { exercise: exerciseName(t, lang, d.exerciseId) });
    case 'exercise_video_removed':
      return t('activity.s.exercise_video_removed', { exercise: exerciseName(t, lang, d.exerciseId) });
    case 'invite_created':
      return d.codeKind === 'recover' ? t('activity.s.invite_created_recover', { member }) : t('activity.s.invite_created_join', { member });
    case 'invite_revoked':
      return t('activity.s.invite_revoked', { member });
    case 'desk_pairing_created':
      return t('activity.s.desk_pairing_created');
    case 'desk_revoked':
      return t('activity.s.desk_revoked');
    case 'body_entry_added':
      return t('activity.s.body_entry_added', { member });
    case 'body_entry_edited':
      return t('activity.s.body_entry_edited', { member });
    case 'body_entry_deleted':
      return t('activity.s.body_entry_deleted', { member });
    case 'gym_settings_changed': {
      if (!d.fields || d.fields.length === 0) return t('activity.s.gym_settings_changed');
      return t('activity.s.gym_settings_fields', { fields: d.fields.map((f) => t(FIELD_KEYS[f])).join(lang === 'ar' ? '، ' : ', ') });
    }
  }
}

/** "5 min ago" / "2 h ago", then "12 Oct 2026, 14:05". */
export function activityWhen(t: T, lang: Lang, at: Date, now: Date): string {
  const minutes = Math.floor((now.getTime() - at.getTime()) / 60_000);
  if (minutes < 1) return t('activity.justNow');
  if (minutes < 60) return t('activity.minutesAgo', { count: minutes });
  if (minutes < 24 * 60) return t('activity.hoursAgo', { count: Math.floor(minutes / 60) });
  const time = new Intl.DateTimeFormat(lang === 'ar' ? 'ar-EG-u-nu-latn' : 'en-GB', { hour: '2-digit', minute: '2-digit' }).format(at);
  return `${formatDate(lang, at)}, ${time}`;
}
