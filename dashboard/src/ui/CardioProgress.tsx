import { useState } from 'preact/hooks';
import { useI18n } from '../i18n';
import { formatClock } from '../plans/cardioEntry';
import { cardioDistance, cardioPace } from '../plans/text';
import { byExercise, hasCardioValues, type CardioRow, type ExercisePoint } from '../progress/progress';
import { dateLabel, num } from '../progress/weeks';
import { LineChart } from './Charts';
import { ExerciseThumb } from './Picture';

// The member's cardio (docs/designs/cardio_logging.md, "Coach's web"): the
// latest and best round of each exercise, then one exercise's distance (or time
// when no workout has a distance) as a chart and a table. No records here.

interface Props {
  readonly rows: readonly CardioRow[];
  readonly points: readonly ExercisePoint[];
  readonly exName: (id: string) => string;
  /** How this exercise's distances are written: the plan's choice, else the library's. */
  readonly inMeters: (id: string) => boolean;
  readonly cover: (id: string) => string | undefined;
  readonly cloudName: string | null;
}

export function CardioProgress({ rows, points, exName, inMeters, cover, cloudName }: Props) {
  const { t, lang } = useI18n();
  const [picked, setPicked] = useState<string | null>(null);
  const chosen = rows.some((r) => r.exerciseId === picked) ? (picked ?? '') : (rows[0]?.exerciseId ?? '');
  const series = byExercise(points.filter((p) => p.isCardio)).get(chosen) ?? [];
  const dash = t('prog.dash');

  const distance = (p: ExercisePoint) => (p.cardioMeters === null ? null : cardioDistance({ t, lang }, p.cardioMeters, inMeters(p.exerciseId)));
  const time = (p: ExercisePoint) => (p.cardioSecs === null ? null : formatClock(p.cardioSecs));
  const pace = (p: ExercisePoint) => cardioPace(t, p.cardioSecs, p.cardioMeters);
  /** "5 km · 29:40 · 5:56 /km", each part isolated; "Done" for a bare set. */
  const result = (p: ExercisePoint | null) => {
    if (p === null || !hasCardioValues(p)) return <span>{t('cardio.done')}</span>;
    const parts = [distance(p), time(p), pace(p)].filter((x) => x !== null);
    return (
      <span>
        {parts.map((x, i) => (
          <span key={i}>{i > 0 ? ' · ' : ''}<bdi class="cardio-part">{x}</bdi></span>
        ))}
      </span>
    );
  };
  const rounds = (p: ExercisePoint) => (p.rounds === null ? dash : num(lang, p.rounds));

  const byDistance = series.some((p) => p.cardioMeters !== null);
  const charted = series.flatMap((p) => {
    const value = byDistance ? (p.cardioMeters === null ? null : p.cardioMeters / 1000) : p.cardioSecs === null ? null : p.cardioSecs / 60;
    return value === null ? [] : [{ p, value }];
  });
  const shown = (v: number) => num(lang, v, 2);

  return (
    <>
      <h3 class="h3">{t('prog.cardioTitle')}</h3>
      <div class="tblbox" tabIndex={0} role="group" aria-label={t('prog.cardioSumTitle')}>
        <table class="t stack-t">
          <caption class="sr-only">{t('prog.cardioSumTitle')}</caption>
          <thead><tr><th scope="col">{t('prog.colExercise')}</th><th scope="col">{t('prog.colCardioLatest')}</th><th scope="col">{t('prog.colRounds')}</th><th scope="col">{t('prog.colCardioBest')}</th><th scope="col">{t('prog.colCardioWorkouts')}</th><th scope="col">{t('prog.colLastDate')}</th></tr></thead>
          <tbody>
            {rows.map((r) => (
              <tr key={r.exerciseId}>
                <th scope="row" class="plain-text">{exName(r.exerciseId)}</th>
                <td data-label={t('prog.colCardioLatest')}>{result(r.latest)}</td>
                <td class="num" data-label={t('prog.colRounds')}>{rounds(r.latest)}</td>
                <td data-label={t('prog.colCardioBest')}>{result(r.best)}</td>
                <td class="num" data-label={t('prog.colCardioWorkouts')}>{num(lang, r.workouts)}</td>
                <td data-label={t('prog.colLastDate')}>{dateLabel(lang, r.lastAt)}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <div class="ex-pick">
        <ExerciseThumb cloudName={cloudName} cover={cover(chosen)} exerciseId={chosen} />
        <div class="field">
          <label for="cardio-pick">{t('prog.cardioPick')}</label>
          <select id="cardio-pick" class="in" value={chosen} onChange={(e) => { setPicked(e.currentTarget.value); }}>
            {rows.map((r) => (
              <option key={r.exerciseId} value={r.exerciseId}>{exName(r.exerciseId)}</option>
            ))}
          </select>
        </div>
      </div>
      {charted.length > 0 ? (
        <LineChart
          points={charted.map(({ p, value }, i) => ({
            key: `${p.sessionId}-${String(i)}`,
            value,
            record: false,
            tick: i === 0 || i === charted.length - 1 ? dateLabel(lang, p.finishedAt) : null,
            tip: `${dateLabel(lang, p.finishedAt)}: ${[distance(p), time(p)].filter((x) => x !== null).join(' · ')}`,
          }))}
          recordLabel={t('prog.record')}
          label={t(byDistance ? 'prog.cardioChartKm' : 'prog.cardioChartMin', { exercise: exName(chosen), first: shown(charted[0]?.value ?? 0), last: shown(charted.at(-1)?.value ?? 0) })}
        />
      ) : null}
      <details class="tbl">
        <summary>{t('prog.showTable')}</summary>
        <div class="tblbox" tabIndex={0} role="group" aria-label={`${t('prog.cardioTitle')}: ${exName(chosen)}`}>
          <table class="t stack-t">
            <caption class="sr-only">{t('prog.cardioTitle')}: {exName(chosen)}</caption>
            <thead><tr><th scope="col">{t('prog.colDate')}</th><th scope="col">{t('prog.colDistance')}</th><th scope="col">{t('prog.colTime')}</th><th scope="col">{t('prog.colPace')}</th><th scope="col">{t('prog.colRounds')}</th></tr></thead>
            <tbody>
              {[...series].reverse().map((p, i) => (
                <tr key={`${p.sessionId}-${String(i)}`}>
                  <th scope="row">{dateLabel(lang, p.finishedAt)}</th>
                  <td data-label={t('prog.colDistance')}>{hasCardioValues(p) ? <bdi>{distance(p) ?? dash}</bdi> : t('cardio.done')}</td>
                  <td data-label={t('prog.colTime')}><bdi>{time(p) ?? dash}</bdi></td>
                  <td data-label={t('prog.colPace')}><bdi>{pace(p) ?? dash}</bdi></td>
                  <td class="num" data-label={t('prog.colRounds')}>{rounds(p)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </details>
    </>
  );
}
