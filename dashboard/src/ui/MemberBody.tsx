import { useCallback, useEffect, useMemo, useRef, useState } from 'preact/hooks';
import type { Failure } from '../core/failure';
import { useOnline } from '../core/online';
import type { Lang } from '../core/prefs';
import type { ManagedGym } from '../gyms/gyms';
import { useI18n, type I18n } from '../i18n';
import {
  EARLIEST,
  METRICS,
  NOTE_MAX,
  RANGES,
  cleanNote,
  kindOf,
  latestAndChange,
  metricsWithData,
  newEntryId,
  parseMetric,
  series,
  type BodyData,
  type BodyDraft,
  type BodyEntry,
  type BodyPhoto,
  type BodyRepository,
  type MetricDef,
  type MetricKey,
  type NumberProblem,
  type Range,
} from '../members/body';
import type { Member } from '../members/members';
import { cairoDate, dateLabel, num } from '../progress/weeks';
import { LineChart } from './Charts';
import { Dialog } from './Dialog';
import { Icon } from './icons';
import { failureText } from './memberText';
import { ErrorView, LoadingView, StateBlock } from './states';

// A member's body measurements on the owner web (docs/designs/body_progress.md §3.9). Only for
// someone who may see them (`members_body`, the owner always) and only when the member shared
// them with this gym. Gym entries can be added, changed and deleted here; the member's own are
// read only. Photos open only after "Show photos", through 120-second signed URLs that live in
// memory and are used as `<img src>` (never a link, never stored). Metric units only (kg, cm).

type T = I18n['t'];

type Loaded = { readonly state: 'loading' } | { readonly state: 'failed'; readonly failure: Failure } | { readonly state: 'ready'; readonly data: BodyData };

function useBody(repo: BodyRepository, membershipId: string, refreshKey: number) {
  const [data, setData] = useState<Loaded>({ state: 'loading' });
  const token = useRef(0);
  const ready = useRef(false);
  const reload = useCallback(async () => {
    const mine = ++token.current;
    ready.current = false;
    setData({ state: 'loading' });
    const result = await repo.entriesFor(membershipId);
    if (mine !== token.current) return;
    ready.current = result.ok;
    setData(result.ok ? { state: 'ready', data: result.value } : { state: 'failed', failure: result.failure });
  }, [repo, membershipId]);
  /** Swap the numbers quietly; keep what is on screen when it fails (and start over if nothing was on screen yet). */
  const quiet = useCallback(async () => {
    const mine = ++token.current;
    const result = await repo.entriesFor(membershipId);
    if (mine !== token.current) return;
    if (!result.ok) {
      if (!ready.current) void reload();
      return;
    }
    ready.current = true;
    setData({ state: 'ready', data: result.value });
  }, [repo, membershipId, reload]);
  useEffect(() => {
    void reload();
    return () => {
      token.current++;
    };
  }, [reload]);
  const first = useRef(refreshKey);
  useEffect(() => {
    if (first.current === refreshKey) return;
    first.current = refreshKey;
    void quiet();
  }, [refreshKey, quiet]);
  return { data, reload, quiet };
}

const unitText = (t: T, def: MetricDef): string => (def.unit === '' ? '' : def.unit === '%' ? '%' : t(`body.unit.${def.unit}`));

/** "81.5 kg" with Western digits. */
function withUnit(t: T, lang: Lang, def: MetricDef, value: number): string {
  const unit = unitText(t, def);
  const text = num(lang, value, def.decimals);
  return unit === '' ? text : unit === '%' ? `${text}%` : `${text} ${unit}`;
}

const signedText = (lang: Lang, value: number, def: MetricDef): string => `${value > 0 ? '+' : value < 0 ? '−' : ''}${num(lang, Math.abs(value), def.decimals)}`;

interface Props {
  readonly gym: ManagedGym;
  readonly member: Member;
  readonly body: BodyRepository;
  /** Bumped by the page to reload the numbers quietly (a `body` signal, the 30 s timer, focus). */
  readonly refreshKey?: number;
}

export function MemberBody({ gym, member, body, refreshKey = 0 }: Props) {
  const { t } = useI18n();
  const { data, reload, quiet } = useBody(body, member.id, refreshKey);
  const title = <h2 class="h2" id="s-body">{t('body.title')}</h2>;
  if (data.state === 'loading') {
    return (
      <section class="panel" aria-labelledby="s-body" aria-busy="true">
        {title}
        <span class="sr-only">{t('body.loading')}</span>
        <LoadingView />
      </section>
    );
  }
  if (data.state === 'failed') {
    return (
      <section class="panel" aria-labelledby="s-body">
        {title}
        {data.failure.kind === 'forbidden' ? (
          <StateBlock icon="lock" title={t('state.errorTitle')}><p class="sub">{failureText(t, data.failure, member.name)}</p></StateBlock>
        ) : (
          <ErrorView failure={data.failure} onRetry={() => void reload()} />
        )}
      </section>
    );
  }
  if (!data.data.shared) {
    return (
      <section class="panel" aria-labelledby="s-body">
        {title}
        <StateBlock icon="lock" title={t('body.notSharedTitle')}>
          <p class="sub">{t('body.notShared', { name: member.name, gym: gym.name })}</p>
        </StateBlock>
      </section>
    );
  }
  return <SharedBody member={member} body={body} data={data.data} title={title} reloadQuiet={quiet} />;
}

function SharedBody({ member, body, data, title, reloadQuiet }: { readonly member: Member; readonly body: BodyRepository; readonly data: BodyData; readonly title: preact.JSX.Element; readonly reloadQuiet: () => Promise<void> }) {
  const { t, lang } = useI18n();
  const online = useOnline();
  const [range, setRange] = useState<Range>('3m');
  const [picked, setPicked] = useState<MetricKey | null>(null);
  const [editing, setEditing] = useState<BodyEntry | 'new' | null>(null);
  const [deleting, setDeleting] = useState<BodyEntry | null>(null);
  const [notice, setNotice] = useState('');
  const [problem, setProblem] = useState<Failure | null>(null);
  const [busy, setBusy] = useState(false);
  const now = useMemo(() => new Date(), [data]);

  const entries = data.entries;
  const available = metricsWithData(entries);
  const metric = available.find((m) => m.key === picked) ?? available[0];
  const points = metric ? series(entries, metric.key, range, now) : [];
  const summary = metric ? latestAndChange(points, metric) : null;
  const rangeName = t(`body.rangeName.${range}`);

  const chartLabel = (() => {
    if (!metric || !summary) return '';
    const first = points[0];
    return points.length < 2 || !first
      ? t('body.chartLabelOne', { metric: t(metric.label), range: rangeName, value: withUnit(t, lang, metric, summary.latest.value) })
      : t('body.chartLabel', { metric: t(metric.label), range: rangeName, first: withUnit(t, lang, metric, first.value), last: withUnit(t, lang, metric, summary.latest.value) });
  })();

  const remove = async () => {
    if (!deleting || busy) return;
    setBusy(true);
    const result = await body.remove(member.id, deleting.id);
    setBusy(false);
    setDeleting(null);
    if (result.ok) {
      setProblem(null);
      setNotice(t('body.deleted'));
      await reloadQuiet();
    } else {
      setNotice('');
      setProblem(result.failure);
      if (result.failure.reason === 'not_shared') await reloadQuiet();
    }
  };

  const newestFirst = useMemo(() => [...entries].reverse(), [entries]);

  return (
    <section class="panel stack" aria-labelledby="s-body">
      {title}
      <div class="acts-row">
        <button type="button" class="btn pri" disabled={!online || busy} onClick={() => { setNotice(''); setProblem(null); setEditing('new'); }}>
          <Icon name="plus" />
          {t('body.add')}
        </button>
        {online ? null : <span class="cap">{t('body.offlineNote')}</span>}
      </div>
      <div class="live" role="status">{notice ? <div class="banner ok"><Icon name="check" />{notice}</div> : null}</div>
      {problem ? (
        <div class="banner err stack-xs" role="alert">
          <span class="row-icon"><Icon name="alert" /><b>{failureText(t, problem, member.name)}</b></span>
          <span><button type="button" class="btn sm" onClick={() => { setProblem(null); }}>{t('fail.ok')}</button></span>
        </div>
      ) : null}

      {entries.length === 0 ? (
        <StateBlock icon="chart" title={t('body.noneTitle')}><p class="sub">{t('body.noneBody')}</p></StateBlock>
      ) : (
        <>
          <div class="chips" role="group" aria-label={t('body.metricLabel')}>
            {available.map((m) => (
              <button key={m.key} type="button" class="chip" aria-pressed={metric?.key === m.key} onClick={() => { setPicked(m.key); }}>{t(m.label)}</button>
            ))}
          </div>
          <div class="seg" role="group" aria-label={t('body.rangeLabel')}>
            {RANGES.map((r) => (
              <button key={r} type="button" class={range === r ? 'on' : ''} aria-pressed={range === r} onClick={() => { setRange(r); }}>{t(`body.range.${r}`)}</button>
            ))}
          </div>
          {metric && summary ? (
            <>
              <div class="stats">
                <div class="stat">
                  <span class="cap">{t('body.latestTitle')}</span>
                  <b class="num">{withUnit(t, lang, metric, summary.latest.value)}</b>
                  <span class="cap">{dateLabel(lang, summary.latest.at)}</span>
                </div>
                <div class="stat">
                  <span class="cap">{t('body.changeTitle', { range: rangeName })}</span>
                  <b class="num">{summary.change === null ? t('prog.dash') : summary.change === 0 ? t('body.changeNone') : `${signedText(lang, summary.change, metric)} ${unitText(t, metric)}`.trim()}</b>
                </div>
              </div>
              <LineChart
                rtl={lang === 'ar'}
                recordLabel=""
                label={chartLabel}
                points={points.map((p, i) => ({
                  key: `${p.id}-${String(i)}`,
                  value: p.value,
                  record: false,
                  tick: i === 0 || i === points.length - 1 ? dateLabel(lang, p.at) : null,
                  tip: `${dateLabel(lang, p.at)}: ${withUnit(t, lang, metric, p.value)}`,
                }))}
              />
            </>
          ) : (
            <p class="cap">{t('body.chartNone', { metric: metric ? t(metric.label) : '', range: rangeName })}</p>
          )}

          <h3 class="h3">{t('body.entries')}</h3>
          <EntriesTable entries={newestFirst} columns={available} online={online} busy={busy} onEdit={(e) => { setNotice(''); setProblem(null); setEditing(e); }} onDelete={(e) => { setNotice(''); setProblem(null); setDeleting(e); }} />
          <p class="cap">{t('body.memberEntryNote')}</p>
        </>
      )}

      {data.photos && entries.length > 0 ? <PhotosBlock body={body} entries={entries} /> : null}

      {editing ? (
        <EntryDialog
          member={member}
          body={body}
          entry={editing === 'new' ? null : editing}
          onClose={() => { setEditing(null); }}
          onSaved={() => {
            setEditing(null);
            setProblem(null);
            setNotice(t('body.saved'));
            void reloadQuiet();
          }}
          onNotShared={() => { setEditing(null); void reloadQuiet(); }}
        />
      ) : null}
      {deleting ? (
        <Dialog titleId="body-del-title" onClose={() => { setDeleting(null); }}>
          <h2 class="h2" id="body-del-title">{t('body.deleteTitle')}</h2>
          <p class="sub">{t('body.deleteBody', { date: dateLabel(lang, deleting.measuredAt) })}</p>
          <div class="acts">
            <button type="button" class="btn" onClick={() => { setDeleting(null); }}>{t('member.cancel')}</button>
            <button type="button" class="btn danger" disabled={!online || busy} onClick={() => void remove()}>{t('body.deleteConfirm')}</button>
          </div>
        </Dialog>
      ) : null}
    </section>
  );
}

function EntriesTable({ entries, columns, online, busy, onEdit, onDelete }: { readonly entries: readonly BodyEntry[]; readonly columns: readonly MetricDef[]; readonly online: boolean; readonly busy: boolean; readonly onEdit: (e: BodyEntry) => void; readonly onDelete: (e: BodyEntry) => void }) {
  const { t, lang } = useI18n();
  const dash = t('prog.dash');
  return (
    <div class="tblbox" tabIndex={0} role="group" aria-label={t('body.entries')}>
      <table class="t stack-t">
        <caption class="sr-only">{t('body.entries')}</caption>
        <thead>
          <tr>
            <th scope="col">{t('prog.colDate')}</th>
            {columns.map((m) => <th scope="col" key={m.key}>{t(m.label)}</th>)}
            <th scope="col">{t('body.colSource')}</th>
            <th scope="col">{t('body.colNote')}</th>
            <th scope="col"><span class="sr-only">{t('body.colActions')}</span></th>
          </tr>
        </thead>
        <tbody>
          {entries.map((e) => {
            const date = dateLabel(lang, e.measuredAt);
            const gymEntry = e.source === 'gym';
            return (
              <tr key={e.id}>
                <th scope="row">{date}</th>
                {columns.map((m) => {
                  const v = e.values[m.key];
                  return <td class="num" key={m.key} data-label={t(m.label)}>{v === undefined ? dash : withUnit(t, lang, m, v)}</td>;
                })}
                <td data-label={t('body.colSource')}>
                  <span class={`badge ${gymEntry ? 'ok' : ''}`}>{gymEntry ? (e.kind === 'inbody' ? t('body.src.gymInBody') : t('body.src.gym')) : t('body.src.member')}</span>
                </td>
                <td class="plain-text" data-label={t('body.colNote')}>{e.note ?? dash}</td>
                <td data-label={t('body.colActions')}>
                  {gymEntry ? (
                    <span class="acts-row">
                      <button type="button" class="btn sm" disabled={!online || busy} aria-label={t('body.editFor', { date })} onClick={() => { onEdit(e); }}>{t('body.edit')}</button>
                      <button type="button" class="btn sm danger" disabled={!online || busy} aria-label={t('body.deleteFor', { date })} onClick={() => { onDelete(e); }}>{t('body.delete')}</button>
                    </span>
                  ) : null}
                </td>
              </tr>
            );
          })}
        </tbody>
      </table>
    </div>
  );
}

// ---------------------------------------------------------------------------
// The form
// ---------------------------------------------------------------------------

type Problems = Partial<Record<MetricKey | 'date' | 'note' | 'any', 'required' | NumberProblem | 'bad'>>;

const text = (v: number | undefined): string => (v === undefined ? '' : String(v));

function problemText(t: T, def: MetricDef, problem: NumberProblem): string {
  switch (problem) {
    case 'format':
      return t('body.err.format');
    case 'whole':
      return t('body.err.whole');
    case 'decimals':
      return t('body.err.decimals', { n: def.decimals });
    case 'range':
      return t('body.err.range', { min: def.min, max: def.max });
  }
}

function EntryDialog({ member, body, entry, onClose, onSaved, onNotShared }: { readonly member: Member; readonly body: BodyRepository; readonly entry: BodyEntry | null; readonly onClose: () => void; readonly onSaved: () => void; readonly onNotShared: () => void }) {
  const { t } = useI18n();
  const online = useOnline();
  const id = useRef(entry?.id ?? newEntryId());
  const today = cairoDate(new Date());
  const original = entry ? cairoDate(entry.measuredAt) : null;
  const [date, setDate] = useState(original ?? today);
  const [raw, setRaw] = useState<Partial<Record<MetricKey, string>>>(() => Object.fromEntries(METRICS.map((m) => [m.key, text(entry?.values[m.key])])));
  const [note, setNote] = useState(entry?.note ?? '');
  const [problems, setProblems] = useState<Problems>({});
  const [failure, setFailure] = useState<Failure | null>(null);
  const [saving, setSaving] = useState(false);
  const startedMore = METRICS.some((m) => m.group === 'more' && raw[m.key] !== '');
  const startedInBody = METRICS.some((m) => m.group === 'inbody' && raw[m.key] !== '');

  const submit = async (event: Event) => {
    event.preventDefault();
    if (saving || !online) return;
    const found: { -readonly [K in keyof Problems]: Problems[K] } = {};
    const values: { -readonly [K in MetricKey]?: number } = {};
    for (const m of METRICS) {
      const parsed = parseMetric(raw[m.key] ?? '', m);
      if (!parsed.ok) found[m.key] = parsed.problem;
      else if (parsed.value !== null) values[m.key] = parsed.value;
    }
    if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || date > today || date < EARLIEST.toISOString().slice(0, 10) || Number.isNaN(new Date(`${date}T12:00:00Z`).getTime())) found.date = 'bad';
    const cleaned = cleanNote(note);
    if (!cleaned.ok) found.note = 'bad';
    if (Object.keys(found).length === 0 && Object.keys(values).length === 0) found.any = 'required';
    setProblems(found);
    if (Object.keys(found).length > 0 || !cleaned.ok) return;
    // The same day keeps the time the entry already had; a new day is noon (UTC), the same day in Cairo.
    const measuredAt = entry && date === original ? entry.measuredAt : new Date(`${date}T12:00:00Z`);
    const draft: BodyDraft = { id: id.current, measuredAt, values, note: cleaned.note };
    setSaving(true);
    setFailure(null);
    const result = await body.save(member.id, draft);
    setSaving(false);
    if (result.ok) onSaved();
    else if (result.failure.reason === 'not_shared') onNotShared();
    else setFailure(result.failure);
  };

  const field = (m: MetricDef) => {
    const problem = problems[m.key];
    const inputId = `body-${m.key}`;
    return (
      <div class="field" key={m.key}>
        <label for={inputId}>{`${t(m.label)}${unitText(t, m) === '' ? '' : ` (${unitText(t, m)})`}`}</label>
        <input
          id={inputId}
          class={`in plain${problem ? ' bad' : ''}`}
          type="text"
          inputMode={m.decimals === 0 ? 'numeric' : 'decimal'}
          autocomplete="off"
          maxLength={12}
          dir="ltr"
          value={raw[m.key] ?? ''}
          aria-invalid={problem !== undefined}
          aria-describedby={problem ? `${inputId}-err` : undefined}
          onInput={(e) => { setRaw({ ...raw, [m.key]: e.currentTarget.value }); }}
        />
        {problem && problem !== 'required' && problem !== 'bad' ? <span id={`${inputId}-err`} class="errt"><Icon name="alert" />{problemText(t, m, problem)}</span> : null}
      </div>
    );
  };

  const kind = kindOf(Object.fromEntries(METRICS.flatMap((m) => { const p = parseMetric(raw[m.key] ?? '', m); return p.ok && p.value !== null ? [[m.key, p.value]] : []; })));
  const hasProblems = Object.keys(problems).length > 0;

  return (
    <Dialog titleId="body-form-title" initialFocus="#body-weight_kg" onClose={onClose}>
      <h2 class="h2" id="body-form-title">{entry ? t('body.form.editTitle') : t('body.form.addTitle')}</h2>
      <form class="stack" onSubmit={(e) => void submit(e)} noValidate>
        <p class="hint">{t('body.form.units')}</p>
        <div class="field">
          <label for="body-date">{t('body.form.date')}</label>
          <input id="body-date" class={`in plain${problems.date ? ' bad' : ''}`} type="date" dir="ltr" value={date} min={EARLIEST.toISOString().slice(0, 10)} max={today} aria-invalid={problems.date !== undefined} aria-describedby={problems.date ? 'body-date-err' : undefined} onInput={(e) => { setDate(e.currentTarget.value); }} />
          {problems.date ? <span id="body-date-err" class="errt"><Icon name="alert" />{t('body.err.date')}</span> : null}
        </div>
        {METRICS.filter((m) => m.group === 'main').map(field)}
        <details open={startedMore || undefined}>
          <summary>{t('body.form.more')}</summary>
          <fieldset class="perms bare">
            <legend class="sr-only">{t('body.form.more')}</legend>
            {METRICS.filter((m) => m.group === 'more').map(field)}
          </fieldset>
        </details>
        <details open={startedInBody || undefined}>
          <summary>{t('body.form.inbody')}</summary>
          <fieldset class="perms bare">
            <legend class="sr-only">{t('body.form.inbody')}</legend>
            {METRICS.filter((m) => m.group === 'inbody').map(field)}
          </fieldset>
        </details>
        <div class="field">
          <label for="body-note">{t('body.form.note')}</label>
          <input id="body-note" class={`in plain${problems.note ? ' bad' : ''}`} type="text" autocomplete="off" value={note} aria-invalid={problems.note !== undefined} aria-describedby={problems.note ? 'body-note-err' : 'body-note-hint'} onInput={(e) => { setNote(e.currentTarget.value); }} />
          {problems.note ? <span id="body-note-err" class="errt"><Icon name="alert" />{t('body.err.note', { max: NOTE_MAX })}</span> : <span id="body-note-hint" class="hint">{t('body.form.noteHint', { max: NOTE_MAX })}</span>}
        </div>
        {kind === 'inbody' ? <span class="cap">{t('body.form.inbodyKind')}</span> : null}
        {problems.any ? <span class="errt" role="alert"><Icon name="alert" />{t('body.err.needOne')}</span> : null}
        {hasProblems && !problems.any ? <span class="errt" role="alert"><Icon name="alert" />{t('body.err.fix')}</span> : null}
        {failure ? (
          <div class="banner err" role="alert"><Icon name="alert" />{failureText(t, failure, member.name)}</div>
        ) : null}
        <div class="acts">
          <button type="button" class="btn" onClick={onClose}>{t('member.cancel')}</button>
          <button type="submit" class="btn pri" disabled={saving || !online}>{saving ? t('body.form.saving') : t('body.form.save')}</button>
        </div>
      </form>
    </Dialog>
  );
}

// ---------------------------------------------------------------------------
// Photos
// ---------------------------------------------------------------------------

/** At most this many photos are signed and shown (the newest). */
const PHOTOS_SHOWN = 24;

type PhotosState =
  | { readonly state: 'hidden' }
  | { readonly state: 'loading' }
  | { readonly state: 'failed'; readonly failure: Failure }
  | { readonly state: 'ready'; readonly shown: readonly { readonly photo: BodyPhoto; readonly url: string | null }[]; readonly total: number };

function PhotosBlock({ body, entries }: { readonly body: BodyRepository; readonly entries: readonly BodyEntry[] }) {
  const { t, lang } = useI18n();
  const online = useOnline();
  const [state, setState] = useState<PhotosState>({ state: 'hidden' });
  const token = useRef(0);
  useEffect(() => () => { token.current++; }, []);
  const byId = useMemo(() => new Map(entries.map((e) => [e.id, e])), [entries]);

  const show = async () => {
    const mine = ++token.current;
    setState({ state: 'loading' });
    const rows = await body.photosFor(entries.map((e) => e.id));
    if (mine !== token.current) return;
    if (!rows.ok) {
      setState({ state: 'failed', failure: rows.failure });
      return;
    }
    const wanted = rows.value.filter((p) => byId.has(p.entryId)).sort((a, b) => (byId.get(b.entryId)?.measuredAt.getTime() ?? 0) - (byId.get(a.entryId)?.measuredAt.getTime() ?? 0)).slice(0, PHOTOS_SHOWN);
    const signed = await Promise.all(wanted.map(async (photo) => {
      const url = await body.signedPhotoUrl(photo.personId, photo.id);
      return { photo, url: url.ok ? url.value : null };
    }));
    if (mine !== token.current) return;
    setState({ state: 'ready', shown: signed, total: rows.value.length });
  };
  const hide = () => {
    token.current++;
    setState({ state: 'hidden' });
  };

  const groups = new Map<string, { readonly at: Date; readonly list: { readonly photo: BodyPhoto; readonly url: string | null }[] }>();
  if (state.state === 'ready') {
    for (const item of state.shown) {
      const at = byId.get(item.photo.entryId)?.measuredAt;
      if (!at) continue;
      const key = item.photo.entryId;
      const g = groups.get(key) ?? { at, list: [] };
      g.list.push(item);
      groups.set(key, g);
    }
  }

  return (
    <div class="stack" aria-labelledby="body-photos-title" role="group">
      <h3 class="h3" id="body-photos-title">{t('body.photos.title')}</h3>
      <p class="cap">{t('body.photos.note')}</p>
      {state.state === 'hidden' || state.state === 'failed' ? (
        <div class="acts-row">
          <button type="button" class="btn" disabled={!online} onClick={() => void show()}>{t('body.photos.show')}</button>
        </div>
      ) : null}
      {state.state === 'failed' ? <div class="banner err" role="alert"><Icon name="alert" />{failureText(t, state.failure)}</div> : null}
      {state.state === 'loading' ? <span class="cap" role="status">{t('body.photos.loading')}</span> : null}
      {state.state === 'ready' ? (
        <>
          <div class="acts-row"><button type="button" class="btn" onClick={hide}>{t('body.photos.hide')}</button></div>
          {groups.size === 0 ? <p class="cap">{t('body.photos.none')}</p> : null}
          {[...groups.entries()].map(([entryId, g]) => (
            <div key={entryId} class="photo-day">
              <h4 class="h3">{dateLabel(lang, g.at)}</h4>
              <div class="photo-grid">
                {g.list.map(({ photo, url }) => {
                  const alt = t('body.photos.alt', { pose: t(`body.pose.${photo.pose}`), date: dateLabel(lang, g.at) });
                  return url ? (
                    <figure class="photo" key={photo.id}>
                      <img src={url} alt={alt} referrerpolicy="no-referrer" draggable={false} width={160} height={200} />
                      <figcaption class="cap">{t(`body.pose.${photo.pose}`)}</figcaption>
                    </figure>
                  ) : (
                    <figure class="photo missing" key={photo.id}><span class="cap">{t('body.photos.failedOne')}</span></figure>
                  );
                })}
              </div>
            </div>
          ))}
          {state.total > state.shown.length ? <p class="cap">{t('body.photos.more', { count: state.shown.length })}</p> : null}
        </>
      ) : null}
    </div>
  );
}
