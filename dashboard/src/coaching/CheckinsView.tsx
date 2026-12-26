import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import type { Failure } from '../core/failure';
import type { Lang } from '../core/prefs';
import { useI18n, type I18n } from '../i18n';
import { METRICS, type MetricDef } from '../members/body';
import { num } from '../progress/weeks';
import { Dialog } from '../ui/Dialog';
import { Icon } from '../ui/icons';
import { formatDate } from '../ui/memberText';
import { ErrorView, LoadingView, StateBlock } from '../ui/states';
import type { Load } from './ClientsView';
import { REPLY_MAX, WEEKDAY_ORDER, replyProblem, type Checkin } from './checkins';
import { calendarDate, weekdayName } from './checkinsText';
import type { CoachingRepository } from './coaching';
import { coachingErrorText, coachingFailureText } from './coachingText';

type T = I18n['t'];

/** "Logged 3 of 4 planned": what the client did that week against their plan. */
export interface WeekWork {
  readonly done: number;
  /** Plan days; null when the client has no plan to compare with. */
  readonly planned: number | null;
}

export type WorkLoad = { readonly state: 'none' } | { readonly state: 'loading' } | { readonly state: 'failed' } | { readonly state: 'ready'; readonly workouts: (weekStart: string) => WeekWork };

/** The saved check-in day of one client: their own weekday (null = the space's day) and the space's day. */
export interface DaySetting {
  readonly own: number | null;
  readonly space: number;
}

export interface CheckinsViewProps {
  readonly coaching: CoachingRepository;
  readonly online: boolean;
  readonly clientName: string;
  readonly checkins: Load<readonly Checkin[]>;
  readonly work: WorkLoad;
  /** The check-in weekday now (0 = Sunday), when known: from the due date of this week. */
  readonly dayNow: number | null;
  /** The saved setting (migration 0059), or null when it could not be read: then the select starts on a prompt. */
  readonly daySetting: DaySetting | null;
  /** The week ('YYYY-MM-DD') the coach came for from This week. */
  readonly focusWeek: string | undefined;
  readonly onRetry: () => void;
  /** Saves a reply; resolves with the message to show when it did not work, or null. */
  readonly onReply: (checkin: Checkin, text: string) => Promise<string | null>;
  /** Saves the client's day (null = the space's day); resolves with the message when it did not work. */
  readonly onDay: (weekday: number | null) => Promise<string | null>;
}

const MOOD_FACES = ['😞', '🙁', '😐', '🙂', '😄'] as const;
const MOODS = ['coach.ci.mood.1', 'coach.ci.mood.2', 'coach.ci.mood.3', 'coach.ci.mood.4', 'coach.ci.mood.5'] as const;

const unitText = (t: T, def: MetricDef): string => (def.unit === '' ? '' : def.unit === '%' ? '%' : t(`body.unit.${def.unit}`));

function metricText(t: T, lang: Lang, def: MetricDef, value: number): string {
  const unit = unitText(t, def);
  const text = num(lang, Math.round(value * 10) / 10, 1);
  return unit === '' ? text : unit === '%' ? `${text}%` : `${text} ${unit}`;
}

function Scale({ label, value }: { readonly label: string; readonly value: number | null }) {
  const { t } = useI18n();
  if (value === null) return null;
  return (
    <div class="ci-fact">
      <dt class="cap">{label}</dt>
      <dd>{t('coach.ci.scale', { n: value })}</dd>
    </div>
  );
}

type Urls = { readonly state: 'loading' } | { readonly state: 'ready'; readonly urls: readonly (string | null)[] } | { readonly state: 'failed' };

/**
 * The photos of one check-in: signed URLs (60 s) fetched when the card shows, kept in this component's state only,
 * used as `<img src>`; never a link, never stored or logged. A photo that can't be signed shows a placeholder.
 */
function Photos({ checkin, coaching, date }: { readonly checkin: Checkin; readonly coaching: CoachingRepository; readonly date: string }) {
  const { t } = useI18n();
  const [urls, setUrls] = useState<Urls>({ state: 'loading' });
  const [open, setOpen] = useState<number | null>(null);
  const token = useRef(0);
  const key = checkin.photoIds.join(',');

  const fetchUrls = useCallback(async () => {
    const mine = ++token.current;
    const result = await coaching.photoUrls(checkin.personId, checkin.photoIds);
    if (mine !== token.current) return;
    setUrls(result.ok ? { state: 'ready', urls: result.value } : { state: 'failed' });
  }, [coaching, checkin.personId, key]);

  useEffect(() => {
    setUrls({ state: 'loading' });
    setOpen(null);
    void fetchUrls();
    return () => {
      token.current++;
    };
  }, [fetchUrls]);

  const urlOf = (i: number): string | null => (urls.state === 'ready' ? (urls.urls[i] ?? null) : null);
  const label = (i: number) => t('coach.ci.photoAlt', { n: i + 1, date });

  return (
    <section class="stack-xs" aria-label={t('coach.ci.photos')} data-testid="checkin-photos">
      <h4 class="cap strong">{t('coach.ci.photos')}</h4>
      <ul class="ci-photos plain-list">
        {checkin.photoIds.map((id, i) => {
          const url = urlOf(i);
          return (
            <li key={id}>
              {urls.state === 'loading' ? (
                <span class="ci-photo ph" role="status">{t('coach.ci.photoLoading')}</span>
              ) : url ? (
                <button
                  type="button"
                  class="ci-photo"
                  aria-label={t('coach.ci.photoOpen', { n: i + 1 })}
                  data-testid="checkin-photo"
                  onClick={() => {
                    setOpen(i);
                    // A fresh URL for the large view: the first one may be past its 60 seconds.
                    void fetchUrls();
                  }}
                >
                  <img src={url} alt={label(i)} loading="lazy" referrerpolicy="no-referrer" />
                </button>
              ) : (
                <span class="ci-photo ph" data-testid="checkin-photo-broken"><Icon name="alert" />{t('coach.ci.photoBroken')}</span>
              )}
            </li>
          );
        })}
      </ul>
      {open !== null ? (
        <Dialog titleId="checkin-photo-title" onClose={() => { setOpen(null); }} className="wide">
          <h2 class="h2" id="checkin-photo-title">{label(open)}</h2>
          {urlOf(open) ? <img class="ci-big" src={urlOf(open) ?? ''} alt={label(open)} referrerpolicy="no-referrer" /> : <p class="sub" role="status">{t('coach.ci.photoBroken')}</p>}
          <div class="acts">
            <button type="button" class="btn" data-testid="checkin-photo-close" onClick={() => { setOpen(null); }}>{t('coach.ci.photoClose')}</button>
          </div>
        </Dialog>
      ) : null}
    </section>
  );
}

/** The reply: one box per check-in; the saved reply shows with "Edit reply". */
function ReplyBox({ checkin, online, onReply }: { readonly checkin: Checkin; readonly online: boolean; readonly onReply: CheckinsViewProps['onReply'] }) {
  const { t, lang } = useI18n();
  const [editing, setEditing] = useState(checkin.reply === null);
  const [draft, setDraft] = useState(checkin.reply ?? '');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [saved, setSaved] = useState(false);
  const id = `ci-reply-${checkin.id}`;
  const length = Array.from(draft).length;
  const tooLong = length > REPLY_MAX;

  const problemText = (): string => {
    const problem = replyProblem(draft);
    return problem === 'empty' ? t('coach.ci.err.empty') : problem === 'too_long' ? t('coach.ci.err.long') : problem === 'bad_chars' ? t('coach.ci.err.chars') : '';
  };

  const submit = (event: Event) => {
    event.preventDefault();
    if (busy || !online) return;
    const refused = problemText();
    if (refused !== '') {
      setError(refused);
      return;
    }
    setBusy(true);
    setError('');
    setSaved(false);
    void onReply(checkin, draft.trim()).then((message) => {
      setBusy(false);
      if (message !== null) setError(message);
      else {
        setSaved(true);
        setEditing(false);
      }
    });
  };

  if (!editing && checkin.reply !== null) {
    return (
      <div class="ci-reply stack-xs" data-testid="checkin-reply-shown">
        <h4 class="cap strong">{t('coach.ci.reply')}</h4>
        <p class="ci-text" dir="auto" data-testid="checkin-reply-text">{checkin.reply}</p>
        {checkin.repliedAt ? <span class="cap">{t('coach.ci.replied', { date: formatDate(lang, checkin.repliedAt) })}</span> : null}
        <div class="live" role="status">{saved ? <span class="cap" data-testid="checkin-reply-saved"><Icon name="check" /> {t('coach.ci.saved')}</span> : null}</div>
        <span>
          <button type="button" class="btn sm" data-testid="checkin-reply-edit" disabled={!online} onClick={() => { setDraft(checkin.reply ?? ''); setSaved(false); setEditing(true); }}>
            {t('coach.ci.edit')}
          </button>
        </span>
      </div>
    );
  }

  return (
    <form class="ci-reply stack-xs" onSubmit={submit} noValidate>
      <div class="field">
        <label for={id}>{t('coach.ci.reply')}</label>
        <textarea
          id={id}
          class={`in${error !== '' || tooLong ? ' bad' : ''}`}
          rows={3}
          dir="auto"
          value={draft}
          aria-invalid={error !== '' || tooLong}
          aria-describedby={`${id}-hint ${id}-count`}
          data-testid="checkin-reply-input"
          onInput={(event) => { setDraft(event.currentTarget.value); setError(''); }}
        />
        <span id={`${id}-hint`} class="hint">{t('coach.ci.replyHint')}</span>
        <span id={`${id}-count`} class={`cap${tooLong ? ' errt' : ''}`} data-testid="checkin-reply-count">{t('coach.ci.count', { n: String(length) })}</span>
      </div>
      <div class="live" role="alert">{error !== '' ? <span class="errt" data-testid="checkin-reply-error"><Icon name="alert" />{error}</span> : null}</div>
      <div class="acts-row">
        <button type="submit" class="btn pri" data-testid="checkin-reply-save" disabled={busy || !online}>{busy ? t('coach.ci.saving') : t('coach.ci.save')}</button>
        {checkin.reply !== null ? (
          <button type="button" class="btn ghost" onClick={() => { setEditing(false); setError(''); }}>{t('member.cancel')}</button>
        ) : null}
      </div>
    </form>
  );
}

function Card({ checkin, props, focused }: { readonly checkin: Checkin; readonly props: CheckinsViewProps; readonly focused: boolean }) {
  const { t, lang } = useI18n();
  const week = calendarDate(lang, checkin.weekStart);
  const box = useRef<HTMLLIElement>(null);
  useEffect(() => {
    if (!focused) return;
    const el = box.current;
    if (!el) return;
    if ('scrollIntoView' in el) el.scrollIntoView({ block: 'start' });
    el.focus({ preventScroll: true });
  }, [focused]);
  const body = checkin.body;
  const shown = body ? METRICS.filter((m) => body.values[m.key] !== undefined) : [];
  const work = props.work.state === 'ready' ? props.work.workouts(checkin.weekStart) : null;
  return (
    <li class={`panel ci${focused ? ' focus' : ''}`} ref={box} tabIndex={-1} id={`ci-${checkin.weekStart}`} data-testid="checkin" data-week={checkin.weekStart}>
      <header class="ci-head">
        <h3 class="h2">{t('coach.ci.weekOf', { date: week })}</h3>
        <span class="cap">{t('coach.ci.sentOn', { date: formatDate(lang, checkin.submittedAt) })}</span>
      </header>
      <dl class="ci-facts">
        <div class="ci-fact">
          <dt class="cap">{t('coach.ci.mood')}</dt>
          <dd data-testid="checkin-mood"><span aria-hidden="true">{MOOD_FACES[checkin.mood - 1]}</span> {t(MOODS[checkin.mood - 1] ?? 'coach.ci.mood.3')}</dd>
        </div>
        <Scale label={t('coach.ci.energy')} value={checkin.energy} />
        <Scale label={t('coach.ci.sleep')} value={checkin.sleep} />
        <Scale label={t('coach.ci.hunger')} value={checkin.hunger} />
        {checkin.adherence !== null ? (
          <div class="ci-fact">
            <dt class="cap">{t('coach.ci.adherence')}</dt>
            <dd data-testid="checkin-adherence">{t('coach.ci.pct', { n: checkin.adherence })}</dd>
          </div>
        ) : null}
      </dl>
      {work ? (
        <p class="sub" data-testid="checkin-work">
          <b>{t('coach.ci.workouts')}: </b>
          {work.planned !== null && work.planned > 0 ? t('coach.ci.logged', { done: work.done, planned: work.planned }) : t('coach.ci.loggedNoPlan', { done: work.done })}
        </p>
      ) : props.work.state === 'failed' ? (
        <p class="cap">{t('coach.ci.workoutsFailed')}</p>
      ) : null}
      {checkin.nutrition ? (
        <div class="stack-xs" data-testid="checkin-nutrition">
          <h4 class="cap strong">
            {t('coach.ci.nutrition')}
            <span class="cap"> · {t('coach.ci.nutritionDates', { from: calendarDate(lang, checkin.nutrition.from), to: calendarDate(lang, checkin.nutrition.to) })}</span>
          </h4>
          <dl class="ci-facts">
            {([['nutrition.followed', checkin.nutrition.followed], ['nutrition.partly', checkin.nutrition.partly], ['nutrition.notFollowed', checkin.nutrition.notFollowed], ['nutrition.notLogged', checkin.nutrition.notLogged]] as const).map(([label, count]) => (
              <div class="ci-fact" key={label}>
                <dt class="cap">{t(label)}</dt>
                <dd>{num(lang, count)}</dd>
              </div>
            ))}
          </dl>
        </div>
      ) : null}
      {checkin.notes !== null ? (
        <div class="stack-xs">
          <h4 class="cap strong">{t('coach.ci.notes')}</h4>
          <p class="ci-text" dir="auto" data-testid="checkin-notes">{checkin.notes}</p>
        </div>
      ) : null}
      {body && shown.length > 0 ? (
        <div class="stack-xs" data-testid="checkin-body">
          <h4 class="cap strong">{t('coach.ci.body')}{body.measuredAt ? <span class="cap"> · {t('coach.ci.bodyOn', { date: formatDate(lang, body.measuredAt) })}</span> : null}</h4>
          <dl class="ci-facts">
            {shown.map((m) => (
              <div class="ci-fact" key={m.key}>
                <dt class="cap">{t(m.label)}</dt>
                <dd>{metricText(t, lang, m, body.values[m.key] ?? 0)}</dd>
              </div>
            ))}
          </dl>
        </div>
      ) : null}
      {checkin.photoIds.length > 0 ? <Photos checkin={checkin} coaching={props.coaching} date={week} /> : null}
      <ReplyBox checkin={checkin} online={props.online} onReply={props.onReply} />
    </li>
  );
}

/** "Check-in day": a select that sets this client's weekday (or hands them back to the space's day). */
function DayPanel({ props }: { readonly props: CheckinsViewProps }) {
  const { t, lang } = useI18n();
  const [value, setValue] = useState('');
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState<{ readonly tone: 'ok' | 'err'; readonly text: string } | null>(null);
  const { daySetting } = props;
  const change = (raw: string) => {
    if (raw === '' || busy) return;
    const weekday = raw === 'default' ? null : Number(raw);
    setValue(raw);
    setBusy(true);
    setNotice(null);
    void props.onDay(weekday).then((message) => {
      setBusy(false);
      setValue('');
      setNotice(message === null ? { tone: 'ok', text: weekday === null ? t('coach.ci.day.savedDefault') : t('coach.ci.day.saved') } : { tone: 'err', text: message });
    });
  };
  return (
    <section class="panel stack-sm" aria-labelledby="ci-day" data-testid="checkin-day">
      <h2 class="h2" id="ci-day">{t('coach.ci.day.label')}</h2>
      {props.dayNow !== null ? <p class="sub" data-testid="checkin-day-now">{t('coach.ci.day.hint', { day: weekdayName(lang, props.dayNow) })}</p> : null}
      <div class="field">
        <label for="ci-day-select" class="sr-only">{t('coach.ci.day.label')}</label>
        <select id="ci-day-select" class="in" value={daySetting ? (daySetting.own === null ? 'default' : String(daySetting.own)) : value} disabled={!props.online || busy} data-testid="checkin-day-select" onChange={(event) => { change(event.currentTarget.value); }}>
          {daySetting ? null : <option value="">{t('coach.ci.day.change')}</option>}
          <option value="default">{daySetting ? t('coach.ci.day.defaultWith', { day: weekdayName(lang, daySetting.space) }) : t('coach.ci.day.default')}</option>
          {WEEKDAY_ORDER.map((d) => (
            <option key={d} value={String(d)}>{weekdayName(lang, d)}</option>
          ))}
        </select>
      </div>
      <div class="live" role="status">
        {notice ? (
          <div class={`banner ${notice.tone}`} data-testid={notice.tone === 'ok' ? 'checkin-day-ok' : 'checkin-day-error'}>
            <Icon name={notice.tone === 'ok' ? 'check' : 'alert'} />
            {notice.text}
          </div>
        ) : null}
      </div>
    </section>
  );
}

/** The client page's Check-ins tab: newest first, the plan against what they did, a reply box under each, and the day. */
export function CheckinsView(props: CheckinsViewProps) {
  const { t, lang } = useI18n();
  const { checkins } = props;
  let body;
  if (checkins.state === 'loading') body = <LoadingView />;
  else if (checkins.state === 'failed') body = <ErrorView failure={checkins.failure} onRetry={props.onRetry} />;
  else if (checkins.value.length === 0) {
    body = (
      <div class="panel" data-testid="checkin-empty">
        <StateBlock icon="check" title={props.dayNow === null ? t('coach.ci.emptyNoDay') : t('coach.ci.empty', { day: weekdayName(lang, props.dayNow) })}>
          <p class="sub">{t('coach.ci.sub')}</p>
        </StateBlock>
      </div>
    );
  } else {
    body = (
      <ul class="stack plain-list" aria-label={t('coach.tab.checkins')} data-testid="checkin-list">
        {checkins.value.map((c) => (
          <Card key={c.id} checkin={c} props={props} focused={props.focusWeek === c.weekStart} />
        ))}
      </ul>
    );
  }
  return (
    <div class="stack" data-testid="checkins-tab">
      <DayPanel props={props} />
      {body}
    </div>
  );
}

/** Text for a failed call or a refusal inside a successful one; shared by the tab's save handlers. */
export function failureOrRefusal(t: T, result: { readonly ok: true; readonly value: { readonly ok: true } | { readonly ok: false; readonly error: Parameters<typeof coachingErrorText>[1] } } | { readonly ok: false; readonly failure: Failure }): string | null {
  if (!result.ok) return coachingFailureText(t, result.failure);
  return result.value.ok ? null : coachingErrorText(t, result.value.error);
}
