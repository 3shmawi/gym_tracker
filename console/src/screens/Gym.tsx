// One gym or coach, with the owner's private note (docs/features/owner_console.md).
import type { ComponentChildren } from 'preact';
import { useEffect, useLayoutEffect, useState } from 'preact/hooks';
import { call } from '../core/api.ts';
import { mergeActivity } from '../core/activity.ts';
import { DAY_MS } from '../core/search.ts';
import type { GymData, GymRow } from '../core/shapes.ts';
import { errorText, fill, useI18n, type ErrorKind } from '../i18n/index.ts';
import type { Strings } from '../i18n/en.ts';
import { Icon } from '../ui/icons.tsx';
import { Button, ErrorText, useAlive } from '../ui/parts.tsx';
import { Shell, type ShellProps } from '../ui/shell.tsx';
import { Plan } from './Gyms.tsx';
import { useLeave } from './Leave.tsx';
import { Resend } from './Resend.tsx';

const NOTE_MAX = 4000;
/** From here the count is shown. */
const NOTE_WARN = 3500;

/** The note as it is being typed, and the version that was there when typing began. */
interface Draft {
  readonly text: string;
  readonly version: number;
}

export function Gym({ row, onBack, onGone, ...shell }: ShellProps & { row: GymRow; onBack: () => void; onGone: (error: 'no_session' | 'not_found') => void }) {
  const { t } = useI18n();
  const [data, setData] = useState<GymData | null>(null);
  const [error, setError] = useState<ErrorKind | null>(null);
  const [loading, setLoading] = useState(false);
  const [draft, setDraft] = useState<Draft | null>(null);
  const [save, setSave] = useState<{ busy: boolean; error: ErrorKind | null; done: boolean }>({ busy: false, error: null, done: false });
  const [resending, setResending] = useState(false);
  const alive = useAlive();

  async function load(dropDraft = false) {
    setLoading(true);
    const answer = await call('gym', { gym_id: row.id });
    if (!alive()) return;
    setLoading(false);
    if (answer.ok) {
      setData(answer.data);
      setError(null);
      if (dropDraft) {
        setDraft(null);
        setSave({ busy: false, error: null, done: false });
      }
    } else if (answer.error === 'no_session' || answer.error === 'not_found') onGone(answer.error);
    else if (answer.error !== 'stale') setError(answer.error);
  }

  useEffect(() => {
    void load();
  }, []);

  useLayoutEffect(() => {
    window.scrollTo(0, 0);
  }, []);

  const saved = data?.note?.body ?? '';
  const dirty = draft !== null && draft.text.trim() !== saved.trim();

  async function saveNote() {
    if (!draft) return;
    setSave({ busy: true, error: null, done: false });
    const answer = await call('save_note', { gym_id: row.id, body: draft.text, version: draft.version });
    if (!alive()) return;
    if (answer.ok) {
      const { note } = answer.data;
      setData((now) => now && { ...now, note });
      setDraft(null);
      setSave({ busy: false, error: null, done: true });
    } else if (answer.error === 'no_session' || answer.error === 'not_found') onGone(answer.error);
    else setSave({ busy: false, error: answer.error === 'stale' ? null : answer.error, done: false });
  }

  const gone = save.error === 'gym_not_found' || error === 'gym_not_found';
  const { leave, dialog } = useLeave(dirty && !gone, t.leaveBody);
  const gym = data ?? row;
  return (
    <Shell
      {...shell}
      tab="gyms"
      busy={loading}
      onStay={() => void load()}
      onTab={(tab) => { leave(() => { if (tab === 'gyms') onBack(); else shell.onTab(tab); }); }}
      onSignOut={() => { leave(shell.onSignOut); }}
      back={
        <div>
          <button type="button" class="btn btn-quiet back" data-testid="back" onClick={() => { leave(onBack); }}>
            <Icon name="back" />
            <span class="btn-text">{t.allGyms}</span>
          </button>
        </div>
      }
      title={<bdi>{gym.name}</bdi>}
      sub={
        <>
          {gym.kind === 'coach' ? t.kindCoach : t.kindGym}
          {gym.owner !== null && (
            <>
              {' · '}
              <bdi>{gym.owner}</bdi>
            </>
          )}
        </>
      }
    >
      {gone ? (
        <p class="cap" role="status" data-testid="gym-gone">
          {t.gymGone}
        </p>
      ) : (
        <>
          <ErrorText text={error && errorText(t, error, 'action')} />
          {error && (
            <div>
              <Button onClick={() => void load()} busy={loading} testid="retry">
                {t.retry}
              </Button>
            </div>
          )}
          {data ? (
            <div class="grid">
              {/* Two stacks, so that a long card in one leaves no gap in the other. */}
              <div class="grid-col">
                <Subscription gym={data} />
                <People gym={data} offline={!shell.online} onResend={() => { setResending(true); }} />
                <Notes
                  text={draft?.text ?? saved}
                  dirty={dirty}
                  busy={save.busy}
                  error={save.error}
                  done={save.done}
                  offline={!shell.online}
                  onInput={(text) => {
                    setDraft((now) => ({ text, version: now?.version ?? data.note?.version ?? 0 }));
                    setSave((now) => ({ ...now, done: false }));
                  }}
                  onSave={() => void saveNote()}
                  onLoad={() => void load(true)}
                />
              </div>
              <div class="grid-col">
                <DeskCard gym={data} />
                <Recent gym={data} />
              </div>
            </div>
          ) : (
            !error && (
              <div class="card skeleton" role="status" aria-label={t.loading} data-testid="loading">
                <span />
                <span />
                <span />
                <span />
              </div>
            )
          )}
        </>
      )}
      {resending && data && <Resend gym={data} onSent={() => void load()} onClose={() => { setResending(false); }} onGone={onGone} />}
      {dialog}
    </Shell>
  );
}

function Fact({ name, children, testid }: { name: string; children: ComponentChildren; testid?: string }) {
  return (
    <div class="fact" data-testid={testid}>
      <dt>{name}</dt>
      <dd>{children}</dd>
    </div>
  );
}

function Subscription({ gym }: { gym: GymData }) {
  const { t, day } = useI18n();
  const when = (iso: string | null) => (iso === null ? '—' : <bdi class="num">{day(iso)}</bdi>);
  return (
    <section class="card" data-testid="subscription">
      <h2>{t.subscription}</h2>
      <dl class="fact-list">
        <Fact name={t.colPlan}>
          <Plan license={gym.license} />
        </Fact>
        <Fact name={t.trialEnds}>{when(gym.trialUntil)}</Fact>
        <Fact name={t.cloudEnds}>{when(gym.cloudUntil)}</Fact>
        <Fact name={t.addedOn}>{when(gym.createdAt)}</Fact>
      </dl>
    </section>
  );
}

function DeskCard({ gym }: { gym: GymData }) {
  const { t, date, ago } = useI18n();
  const desk = gym.desk;
  const behind = desk !== null && desk.appVersion !== null && desk.latestVersion !== null && desk.appVersion !== desk.latestVersion;
  const silent = desk !== null && Date.parse(desk.lastSeenAt ?? desk.pairedAt) < Date.now() - 2 * DAY_MS;
  const version = (value: string | null) => (value === null ? '—' : <bdi dir="ltr" class="num">{value}</bdi>);
  return (
    <section class="card" data-testid="desk">
      <div class="card-head">
        <h2>{t.desk}</h2>
        <div class="tags">
          {behind && <span class="tag tone-warn">{t.deskBehind}</span>}
          {silent && <span class="tag tone-warn">{t.deskSilent}</span>}
        </div>
      </div>
      {desk === null ? (
        <p class="cap">{t.deskNone}</p>
      ) : (
        <dl class="fact-list">
          <Fact name={t.deskVersion}>{version(desk.appVersion)}</Fact>
          <Fact name={t.deskLatest}>{version(desk.latestVersion)}</Fact>
          <Fact name={t.deskSync}>
            {desk.lastSeenAt === null ? (
              t.noActivity
            ) : (
              <>
                <bdi>{ago(desk.lastSeenAt)}</bdi> · <bdi>{date(desk.lastSeenAt)}</bdi>
              </>
            )}
          </Fact>
          <Fact name={t.deskPaired}>
            <bdi>{date(desk.pairedAt)}</bdi>
          </Fact>
        </dl>
      )}
    </section>
  );
}

function People({ gym, offline, onResend }: { gym: GymData; offline: boolean; onResend: () => void }) {
  const { t, day } = useI18n();
  const [copied, setCopied] = useState<boolean | null>(null);
  async function copy(text: string) {
    try {
      await navigator.clipboard.writeText(text);
      setCopied(true);
    } catch {
      setCopied(false);
    }
  }
  const email = gym.ownerEmail;
  return (
    <section class="card" data-testid="people">
      <h2>{t.people}</h2>
      <dl class="fact-list">
        <Fact name={t.ownerName}>
          {gym.owner === null ? '—' : <bdi>{gym.owner}</bdi>}
          {gym.ownerPending && gym.owner !== null && (
            <span class="tag tone-warn" data-testid="invite-state">
              {gym.invite?.expired ? t.inviteExpired : t.inviteWaiting}
            </span>
          )}
        </Fact>
        {gym.invite && (
          <Fact name={t.inviteUntil} testid="invite-until">
            <bdi class="num">{day(gym.invite.expiresAt)}</bdi>
          </Fact>
        )}
        <Fact name={t.ownerEmail}>
          {email === null ? (
            '—'
          ) : (
            <>
              <bdi dir="ltr" data-testid="owner-email">
                {email}
              </bdi>
              <Button icon="copy" label={t.copyEmail} onClick={() => void copy(email)} testid="copy-email">
                {t.copy}
              </Button>
            </>
          )}
        </Fact>
        {gym.kind === 'coach' ? (
          <Fact name={t.clients}>
            <bdi class="num">{gym.members}</bdi>
          </Fact>
        ) : (
          <>
            <Fact name={t.colMembers}>
              <bdi class="num">{gym.members}</bdi>
            </Fact>
            <Fact name={t.captains}>
              <bdi class="num">{gym.staff}</bdi>
            </Fact>
          </>
        )}
      </dl>
      <p class="notice" role="status">
        {copied === null ? '' : copied ? t.copied : t.copyFailed}
      </p>
      {gym.invite && (
        <div>
          <Button onClick={onResend} disabled={offline} testid="resend-invite">
            {t.resend}
          </Button>
        </div>
      )}
    </section>
  );
}

/** The server's coarse word; one this page doesn't know is "other". */
function word(t: Strings, what: string): string {
  const words: Record<string, string> = {
    members: t.what_members,
    staff: t.what_staff,
    plans: t.what_plans,
    exercises: t.what_exercises,
    invites: t.what_invites,
    settings: t.what_settings,
    desk: t.what_desk,
    coaching: t.what_coaching,
  };
  return Object.hasOwn(words, what) ? (words[what] ?? t.what_other) : t.what_other;
}

/** Lines of recent activity before "Show all". */
const RECENT_LINES = 6;

function Recent({ gym }: { gym: GymData }) {
  const { t, date, day, ago } = useI18n();
  const [all, setAll] = useState(false);
  const lines = mergeActivity(gym.activity, day);
  const shown = all ? lines : lines.slice(0, RECENT_LINES);
  return (
    <section class="card" data-testid="recent">
      <h2>{t.recent}</h2>
      <dl class="fact-list">
        <Fact name={t.colLast} testid="last-activity">
          {gym.lastActivity === null ? (
            t.noActivity
          ) : (
            <>
              <bdi>{ago(gym.lastActivity)}</bdi> · <bdi>{date(gym.lastActivity)}</bdi>
            </>
          )}
        </Fact>
      </dl>
      {gym.activity.length === 0 ? (
        <p class="cap">{t.recentNone}</p>
      ) : (
        <ul class="list">
          {shown.map((entry, i) => (
            <li class="log-row" key={i} data-testid="activity">
              <span class="log-what strong">
                {word(t, entry.what)}
                {entry.count > 1 && (
                  <>
                    {' '}
                    <bdi class="cap num" data-testid="times">
                      {fill(t.recentTimes, { n: entry.count })}
                    </bdi>
                  </>
                )}
              </span>
              <bdi class="cap">{date(entry.at)}</bdi>
            </li>
          ))}
        </ul>
      )}
      {lines.length > shown.length && (
        <div>
          <Button onClick={() => { setAll(true); }} testid="recent-all">
            {t.recentAll}
          </Button>
        </div>
      )}
      <p class="cap">{t.recentNote}</p>
    </section>
  );
}

function Notes(props: {
  text: string;
  dirty: boolean;
  busy: boolean;
  error: ErrorKind | null;
  done: boolean;
  offline: boolean;
  onInput: (text: string) => void;
  onSave: () => void;
  onLoad: () => void;
}) {
  const { t } = useI18n();
  // Code points after trimming, as the server counts them.
  // eslint-disable-next-line @typescript-eslint/no-misused-spread
  const length = [...props.text.trim()].length;
  const tooLong = length > NOTE_MAX;
  const blocked = props.error === 'blocked';
  return (
    <section class="card" data-testid="notes">
      <h2>{t.notesTitle}</h2>
      <p class="cap" id="note-hint">
        {t.notesHint}
      </p>
      <label class="field">
        <span class="visually-hidden">{t.notesLabel}</span>
        <textarea
          rows={5}
          dir="auto"
          value={props.text}
          readOnly={props.busy}
          aria-describedby="note-hint"
          aria-invalid={tooLong}
          data-testid="note"
          onInput={(event) => { props.onInput(event.currentTarget.value); }}
        />
      </label>
      {length > NOTE_WARN && (
        <p class={tooLong ? 'error' : 'cap'} data-testid="note-count">
          <bdi dir="ltr" class="num">
            {fill(t.notesCount, { n: length })}
          </bdi>
          {tooLong && <span> {t.notesTooLong}</span>}
        </p>
      )}
      <ErrorText text={props.error && errorText(t, props.error, 'action')} />
      <div class="actions actions-start">
        <Button onClick={props.onSave} busy={props.busy} disabled={!props.dirty || tooLong || blocked || props.offline} testid="save-note">
          {t.save}
        </Button>
        {props.error === 'note_changed' && (
          <Button onClick={props.onLoad} testid="load-note">
            {t.noteLoad}
          </Button>
        )}
      </div>
      <p class="notice" role="status" data-testid="note-saved">
        {props.done ? t.noteSaved : ''}
      </p>
    </section>
  );
}
