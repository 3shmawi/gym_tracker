import { Icon } from '../ui/icons';
import { useI18n } from '../i18n';
import type { LocalCopy } from '../desksync/backup';
import type { ImportState } from '../importer/run';
import { ago, dayWhen, megabytes } from './format';

export interface BackupData {
  now: number;
  /** The live upload: on, offline, stopped, or the Cloud ended. */
  live: 'on' | 'offline' | 'error' | 'ended';
  pending: number;
  lastSyncAt: number | null;
  cloudEnded: boolean;
  lastSnapshotAt: number | null;
  lastLocalCopyAt: number | null;
  copies: LocalCopy[];
  /** Copies made right before an update installed ("Before update X.Y.Z"). */
  preUpdate?: LocalCopy[];
  /** Txs the server refused or blocked. */
  refused: number;
  /** The extra folder from `desk_meta.backup_extra_dir`, or null. */
  extraDir: string | null;
  /** Member photos waiting in the upload queue. */
  photosPending?: number;
  /** The import card (the old program): the last report and Go live. Left out: no card. */
  importCard?: ImportState;
}

export type Notice = 'making' | 'made' | 'extra_failed' | 'make_failed' | 'restored' | 'restore_failed' | null;

export interface BackupViewProps {
  data: BackupData;
  selected: string | null;
  readOnly: boolean;
  busy: boolean;
  notice: Notice;
  report: 'idle' | 'copied' | 'failed';
  onSelect: (name: string) => void;
  onRestore: () => void;
  onMakeCopy: () => void;
  onSendReport: () => void;
  /** Opens the import wizard (the owner PIN is asked first). */
  onOpenImport?: () => void;
}

const NOTICE_KEY = {
  making: 'dk.bk.local.making',
  made: 'dk.bk.local.made',
  extra_failed: 'dk.bk.local.extraFailed',
  make_failed: 'dk.bk.local.failed',
  restored: 'dk.bk.restore.done',
  restore_failed: 'dk.bk.restore.failed',
} as const;

/** Board 10, the backup page: three layers, restore from a local copy, refused txs, the extra folder. */
/** A pre-update copy is selected by this key, so it never clashes with a daily copy of the same name. */
export const PRE_PREFIX = 'pre-update/';
export const preKey = (name: string): string => `${PRE_PREFIX}${name}`;

export function BackupView({ data, selected, readOnly, busy, notice, report, onSelect, onRestore, onMakeCopy, onSendReport, onOpenImport }: BackupViewProps) {
  const i18n = useI18n();
  const { t, lang } = i18n;
  const liveBadge = { on: ['ok', 'dk.bk.live.on'], offline: ['warn', 'dk.bk.live.offline'], error: ['err', 'dk.bk.live.error'], ended: ['warn', 'dk.bk.live.ended'] } as const;
  const [liveTone, liveKey] = liveBadge[data.live];
  const snapKey = data.cloudEnded ? 'dk.bk.snap.ended' : data.lastSnapshotAt === null ? 'dk.bk.snap.none' : 'dk.bk.snap.on';
  const snapTone = data.cloudEnded ? 'warn' : data.lastSnapshotAt === null ? 'warn' : 'ok';
  const noticeBad = notice === 'make_failed' || notice === 'restore_failed' || notice === 'extra_failed';

  return (
    <div class="stack dk-backup">
      <div class="dk-hero">
        <div class="dk-hero-ic" aria-hidden="true">
          <Icon name="shield" />
        </div>
        <div>
          <h1 class="dk-title">
            {t('dk.bk.title1')}
            <span class="acc">{t('dk.bk.title2')}</span>
          </h1>
          <p class="sub">{t('dk.bk.sub')}</p>
        </div>
      </div>

      <div class="dk-layers">
        <section class="dk-layer" aria-labelledby="dk-l1">
          <div class="row-between">
            <h2 id="dk-l1" class="dk-h3">
              {t('dk.bk.live.title')}
            </h2>
            <span class={`badge ${liveTone}`}>{t(liveKey)}</span>
          </div>
          <div class="dk-big-v">{data.lastSyncAt === null ? t('dk.bk.live.never') : ago(i18n, data.now, data.lastSyncAt)}</div>
          <p class="cap">{t('dk.bk.live.body', { n: data.pending })}</p>
        </section>
        <section class="dk-layer" aria-labelledby="dk-l2">
          <div class="row-between">
            <h2 id="dk-l2" class="dk-h3">
              {t('dk.bk.snap.title')}
            </h2>
            <span class={`badge ${snapTone}`}>{t(snapKey)}</span>
          </div>
          <div class="dk-big-v">{data.lastSnapshotAt === null ? t('dk.bk.never') : dayWhen(i18n, lang, data.now, data.lastSnapshotAt)}</div>
          <p class="cap">{t('dk.bk.snap.body')}</p>
        </section>
        <section class="dk-layer" aria-labelledby="dk-l3">
          <div class="row-between">
            <h2 id="dk-l3" class="dk-h3">
              {t('dk.bk.local.title')}
            </h2>
            <span class={`badge ${data.lastLocalCopyAt === null ? 'warn' : 'ok'}`}>{t(data.lastLocalCopyAt === null ? 'dk.bk.local.none' : 'dk.bk.local.on')}</span>
          </div>
          <div class="dk-big-v">{data.lastLocalCopyAt === null ? t('dk.bk.never') : dayWhen(i18n, lang, data.now, data.lastLocalCopyAt)}</div>
          <p class="cap">{t('dk.bk.local.body')}</p>
          <button type="button" class="btn sm self-start" data-guide-target="backup-copy" disabled={busy} onClick={onMakeCopy}>
            {t('dk.bk.local.make')}
          </button>
        </section>
      </div>

      {notice === null ? null : (
        <p class={noticeBad ? 'errt' : 'okt'} role={noticeBad ? 'alert' : 'status'}>
          {t(NOTICE_KEY[notice])}
        </p>
      )}

      <div class="dk-two">
        <section class="panel" aria-labelledby="dk-restore">
          <h2 id="dk-restore" class="h2">
            {t('dk.bk.restore.title')}
          </h2>
          <p class="cap">{t('dk.bk.restore.body')}</p>
          {data.copies.length === 0 && (data.preUpdate ?? []).length === 0 ? (
            <p class="sub">{t('dk.bk.restore.none')}</p>
          ) : (
            <fieldset class="dk-copies">
              <legend class="sr-only">{t('dk.bk.restore.list')}</legend>
              {data.copies.map((copy) => (
                <label key={copy.name} class={`dk-copy${copy.name === selected ? ' on' : ''}`}>
                  <input type="radio" name="dk-copy" checked={copy.name === selected} onChange={() => { onSelect(copy.name); }} />
                  <span class="grow">{dayWhen(i18n, lang, data.now, copy.at)}</span>
                  <span class="num cap">{t('dk.bk.restore.size', { n: megabytes(lang, copy.bytes) })}</span>
                </label>
              ))}
              {(data.preUpdate ?? []).map((copy) => (
                <label key={preKey(copy.name)} class={`dk-copy${preKey(copy.name) === selected ? ' on' : ''}`} data-testid="dk-pre-update-copy">
                  <input type="radio" name="dk-copy" checked={preKey(copy.name) === selected} onChange={() => { onSelect(preKey(copy.name)); }} />
                  <span class="grow">
                    {copy.update_to === undefined ? dayWhen(i18n, lang, data.now, copy.at) : `${t('dk.update.beforeUpdate', { version: copy.update_to })} · ${dayWhen(i18n, lang, data.now, copy.at)}`}
                  </span>
                  <span class="num cap">{t('dk.bk.restore.size', { n: megabytes(lang, copy.bytes) })}</span>
                </label>
              ))}
            </fieldset>
          )}
          <button type="button" class="btn danger self-start" disabled={busy || readOnly || selected === null} onClick={onRestore}>
            {t('dk.bk.restore.action')}
          </button>
          {readOnly ? <p class="cap">{t('dk.readOnly')}</p> : null}
        </section>

        <div class="stack-col">
          {data.refused > 0 ? (
            <section class="dk-refused" aria-labelledby="dk-ref">
              <h2 id="dk-ref" class="dk-h3">
                {t('dk.bk.refused.title', { n: data.refused })}
              </h2>
              <p class="cap">{t('dk.bk.refused.body')}</p>
              <button type="button" class="btn dk-dark-btn self-start" onClick={onSendReport}>
                {t('dk.bk.refused.send')}
              </button>
              <p class="cap">{t('dk.bk.refused.privacy')}</p>
              {report === 'idle' ? null : (
                <p class={report === 'copied' ? 'okt' : 'errt'} role="status">
                  {t(report === 'copied' ? 'dk.bk.refused.copied' : 'dk.bk.refused.copyFailed')}
                </p>
              )}
            </section>
          ) : null}
          {data.importCard === undefined || onOpenImport === undefined ? null : (
            <section class="panel" aria-labelledby="dk-import" data-testid="dk-import-card">
              <h2 id="dk-import" class="dk-h3">
                {t('dk.imp.card.title')}
              </h2>
              <p class="cap">
                {data.importCard.goLiveAt !== null
                  ? t('dk.imp.card.live', { date: dayWhen(i18n, lang, data.now, data.importCard.goLiveAt) })
                  : data.importCard.last === null
                    ? t('dk.imp.card.none')
                    : t('dk.imp.card.last', { members: data.importCard.last.members, subs: data.importCard.last.subscriptions, payments: data.importCard.last.payments })}
              </p>
              <button type="button" class="btn sm self-start" data-guide-target="import-open" onClick={onOpenImport}>
                {t('dk.imp.card.open')}
              </button>
            </section>
          )}
          <section class="panel" aria-labelledby="dk-extra">
            <h2 id="dk-extra" class="dk-h3">
              {t('dk.bk.extra.title')}
            </h2>
            <p class="cap">{t('dk.bk.extra.body')}</p>
            <p class="dk-path">
              <bdi dir="ltr">{data.extraDir ?? t('dk.bk.extra.none')}</bdi>
            </p>
            <p class="cap">{t('dk.bk.extra.note')}</p>
            {(data.photosPending ?? 0) > 0 ? (
              <p class="cap" role="status" data-testid="dk-photos-waiting">
                {t(data.photosPending === 1 ? 'dk.bk.photos.waitingOne' : 'dk.bk.photos.waiting', { n: data.photosPending ?? 0 })}
              </p>
            ) : null}
          </section>
        </div>
      </div>
    </div>
  );
}
