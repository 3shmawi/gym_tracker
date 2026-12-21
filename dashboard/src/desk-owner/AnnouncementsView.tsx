import type { ComponentChildren } from 'preact';
import type { Failure } from '../core/failure';
import { initials } from '../core/text';
import type { Lang } from '../core/prefs';
import { numberLocale, useI18n, type I18n, type MessageKey } from '../i18n';
import { Dialog } from '../ui/Dialog';
import { Icon } from '../ui/icons';
import { ErrorView, LoadingView, StateBlock } from '../ui/states';
import { BODY_MAX, TITLE_MAX, cleanAnnounce, codePoints, previewBody } from './announceText';
import { AUDIENCES, type AnnounceReach, type AnnouncementItem, type Audience } from './api';

// The owner's Announcements page, the part that only draws (docs/designs/gym_announcements.md
// 6.2, board 9): the form, the audience, the preview, the confirmation and the sent list. The
// page (AnnouncementsPage) owns the state and the calls. All text is a text node; names and
// texts go inside <bdi>.

export type ListState =
  | { readonly state: 'loading' }
  | { readonly state: 'failed'; readonly failure: Failure }
  | { readonly state: 'ready'; readonly items: readonly AnnouncementItem[]; readonly more: boolean; readonly moreState: 'idle' | 'loading' | 'failed' };

export interface Notice {
  readonly tone: 'ok' | 'err';
  readonly text: string;
}

export interface AnnouncementsViewProps {
  readonly gymName: string;
  readonly online: boolean;
  readonly reach: AnnounceReach;
  readonly title: string;
  readonly body: string;
  readonly audience: Audience;
  readonly list: ListState;
  readonly sending: boolean;
  readonly confirming: boolean;
  readonly notice: Notice | null;
  /** The owner may not send before this time (5 a day); null when nothing blocks. */
  readonly blockedUntil: Date | null;
  readonly onTitle: (value: string) => void;
  readonly onBody: (value: string) => void;
  readonly onAudience: (value: Audience) => void;
  readonly onAsk: () => void;
  /** The test send to the owner's own phone is going. */
  readonly testing: boolean;
  /** What the last test send came to; null when none or the text changed since. */
  readonly testNotice: Notice | null;
  readonly onTest: () => void;
  readonly onConfirm: () => void;
  readonly onCancel: () => void;
  readonly onMore: () => void;
  readonly onRetryList: () => void;
}

const AUDIENCE_KEY: Readonly<Record<Audience, MessageKey>> = { all: 'ann.aud.all', running: 'ann.aud.running', ended: 'ann.aud.ended' };

/** A date and time in the gym's zone (the browser's own when the zone is unknown). */
export function whenIn(lang: Lang, at: Date, zone: string, options: Intl.DateTimeFormatOptions): string {
  try {
    return new Intl.DateTimeFormat(numberLocale(lang), { ...options, timeZone: zone }).format(at);
  } catch {
    return new Intl.DateTimeFormat(numberLocale(lang), options).format(at);
  }
}

export const TIME: Intl.DateTimeFormatOptions = { hour: 'numeric', minute: '2-digit' };
export const DATE_TIME: Intl.DateTimeFormatOptions = { day: 'numeric', month: 'short', year: 'numeric', hour: 'numeric', minute: '2-digit' };

export function AnnouncementsView(props: AnnouncementsViewProps) {
  const { t, lang } = useI18n();
  const { reach, title, body, audience, notice, blockedUntil } = props;
  const cleanTitle = cleanAnnounce(title, true);
  const cleanBody = cleanAnnounce(body, false);
  const titleLen = codePoints(title);
  const bodyLen = codePoints(body);
  const titleBad = title.length > 0 && cleanTitle === null;
  const bodyBad = body.length > 0 && cleanBody === null;
  const count = reach[audience];
  const blocked = blockedUntil !== null;
  const canSend = props.online && !props.sending && cleanTitle !== null && cleanBody !== null && count > 0 && !blocked;
  const canTest = props.online && !props.sending && !props.testing && cleanTitle !== null && cleanBody !== null;
  const showPreview = cleanTitle !== null || cleanBody !== null;

  const push = (item: AnnouncementItem): string => {
    switch (item.push.state) {
      case 'sending':
        return t('ann.push.sending');
      case 'sent':
        return t('ann.push.sent', { n: item.push.sent ?? 0 });
      case 'failed':
        return t('ann.push.failed');
      case 'none':
        return t('ann.push.none');
    }
  };

  return (
    <>
      <section class="panel ann-form" data-guide-target="announce-form" data-testid="ann-form">
        <div class="field">
          <label for="ann-title">{t('ann.titleLabel')}</label>
          <input
            id="ann-title"
            class={`in plain-text${titleBad ? ' bad' : ''}`}
            type="text"
            autocomplete="off"
            value={title}
            aria-invalid={titleBad}
            aria-describedby="ann-title-hint"
            data-testid="ann-title"
            onInput={(event) => {
              props.onTitle(event.currentTarget.value);
            }}
          />
          <span id="ann-title-hint" class={titleBad ? 'errt' : 'hint'} data-testid="ann-title-count">
            {titleBad ? <Icon name="alert" /> : null}
            {titleBad && titleLen > TITLE_MAX ? t('ann.errTitle', { max: TITLE_MAX }) : t('ann.counter', { n: titleLen, max: TITLE_MAX })}
          </span>
        </div>
        <div class="field">
          <label for="ann-body">{t('ann.bodyLabel')}</label>
          <textarea
            id="ann-body"
            class={`in ann-text plain-text${bodyBad ? ' bad' : ''}`}
            rows={4}
            value={body}
            aria-invalid={bodyBad}
            aria-describedby="ann-body-hint"
            data-testid="ann-body"
            onInput={(event) => {
              props.onBody(event.currentTarget.value);
            }}
          />
          <span id="ann-body-hint" class={bodyBad ? 'errt' : 'hint'} data-testid="ann-body-count">
            {bodyBad ? <Icon name="alert" /> : null}
            {bodyBad && bodyLen > BODY_MAX ? t('ann.errBody', { max: BODY_MAX }) : t('ann.counter', { n: bodyLen, max: BODY_MAX })}
          </span>
        </div>
        <fieldset class="ann-aud" data-testid="ann-audience">
          <legend class="ann-legend">{t('ann.audienceLabel')}</legend>
          <div class="ann-opts">
            {AUDIENCES.map((a) => (
              <label key={a} class={`ann-opt${audience === a ? ' on' : ''}`}>
                <input
                  type="radio"
                  name="ann-audience"
                  value={a}
                  checked={audience === a}
                  data-testid={`ann-aud-${a}`}
                  onChange={() => {
                    props.onAudience(a);
                  }}
                />
                <span>{t('ann.aud.count', { label: t(AUDIENCE_KEY[a]), n: reach[a] })}</span>
              </label>
            ))}
          </div>
          <span class="hint">{t('ann.aud.hintLinked')}</span>
        </fieldset>
      </section>

      <section class="stack-sm" aria-labelledby="ann-prev-label">
        <h2 class="cap ann-label" id="ann-prev-label">{t('ann.previewLabel')}</h2>
        <div class="ann-prev" data-testid="ann-preview">
          <span class="lg ini small" data-initials={initials(props.gymName)} aria-hidden="true" />
          {showPreview ? (
            <div class="ann-prev-text">
              <b class="plain-text">
                <bdi>{props.gymName}</bdi>
              </b>
              {cleanTitle ? (
                <span class="ann-prev-title plain-text" data-testid="ann-preview-title">
                  <bdi>{cleanTitle}</bdi>
                </span>
              ) : null}
              {cleanBody ? (
                <span class="cap plain-text" data-testid="ann-preview-body">
                  <bdi>{previewBody(cleanBody)}</bdi>
                </span>
              ) : null}
            </div>
          ) : (
            <div class="ann-prev-text">
              <b class="plain-text">
                <bdi>{props.gymName}</bdi>
              </b>
              <span class="cap">{t('ann.previewEmpty')}</span>
            </div>
          )}
        </div>
        <p class="cap" data-testid="ann-reach">
          {t('ann.reachLine', { n: count })} {reach.withPush > 0 ? `${t('ann.pushLine', { n: reach.withPush })} ` : ''}
          {t('ann.limitLine')}
        </p>
        {count === 0 ? (
          <p class="cap warn" data-testid="ann-noone">
            {t('ann.noOne')}
          </p>
        ) : null}
      </section>

      <div class="live" role="status" data-testid="ann-live">
        {notice ? (
          <div class={`banner ${notice.tone}`} data-testid={notice.tone === 'ok' ? 'ann-sent' : 'ann-error'}>
            <Icon name={notice.tone === 'ok' ? 'check' : 'alert'} />
            {notice.text}
          </div>
        ) : null}
        {blocked && !notice ? (
          <div class="banner info" data-testid="ann-limit">
            <Icon name="clock" />
            {t('ann.tooMany', { time: whenIn(lang, blockedUntil, reach.timeZone, TIME) })}
          </div>
        ) : null}
      </div>

      <div class="acts-row">
        <button type="button" class="btn pri ann-send" data-testid="ann-send" disabled={!canSend} onClick={props.onAsk}>
          {props.sending ? t('ann.sending') : t('ann.send')}
        </button>
        <button type="button" class="btn ann-test" data-testid="ann-test" disabled={!canTest} onClick={props.onTest}>
          {props.testing ? t('ann.testing') : t('ann.test')}
        </button>
        {!props.online ? <span class="cap">{t('ann.offlineHint')}</span> : null}
      </div>
      <div class="live" role="status" data-testid="ann-test-live">
        {props.testNotice ? (
          <div class={`banner ${props.testNotice.tone}`} data-testid={props.testNotice.tone === 'ok' ? 'ann-test-ok' : 'ann-test-error'}>
            <Icon name={props.testNotice.tone === 'ok' ? 'check' : 'alert'} />
            {props.testNotice.text}
          </div>
        ) : null}
      </div>

      {props.confirming ? (
        <Dialog titleId="ann-confirm-title" onClose={props.onCancel}>
          <h2 class="h2 plain" id="ann-confirm-title">
            {t('ann.confirmTitle', { n: count })}
          </h2>
          <p class="sub">{t('ann.confirmBody')}</p>
          <div class="acts">
            <button type="button" class="btn" data-testid="ann-cancel" onClick={props.onCancel}>
              {t('ann.confirmCancel')}
            </button>
            <button type="button" class="btn pri" data-testid="ann-confirm" disabled={props.sending} onClick={props.onConfirm}>
              {t('ann.confirmSend')}
            </button>
          </div>
        </Dialog>
      ) : null}

      <section class="stack-sm" aria-labelledby="ann-list-title" data-testid="ann-list">
        <h2 class="h2" id="ann-list-title">
          {t('ann.listTitle')}
        </h2>
        {renderList(props.list, props, t, lang, push, reach.timeZone)}
      </section>
    </>
  );
}

function renderList(
  list: ListState,
  props: AnnouncementsViewProps,
  t: I18n['t'],
  lang: Lang,
  push: (item: AnnouncementItem) => string,
  zone: string,
): ComponentChildren {
  if (list.state === 'loading') return <LoadingView />;
  if (list.state === 'failed') {
    if (list.failure.reason === 'not_deployed') {
      return (
        <div class="panel" data-testid="ann-not-deployed">
          <StateBlock icon="alert" title={t('ann.notDeployedTitle')}>
            <p class="sub">{t('ann.notDeployedBody')}</p>
          </StateBlock>
        </div>
      );
    }
    return <ErrorView failure={list.failure} onRetry={props.onRetryList} />;
  }
  if (list.items.length === 0) {
    return (
      <div class="panel" data-testid="ann-empty">
        <StateBlock icon="megaphone" title={t('ann.empty.title')}>
          <p class="sub">{t('ann.empty.body')}</p>
        </StateBlock>
      </div>
    );
  }
  return (
    <>
      <ul class="rep-list ann-items" data-testid="ann-items" aria-label={t('ann.listLabel')}>
        {list.items.map((item) => (
          <li key={item.id} class="panel ann-item" data-testid={`ann-item-${item.id}`}>
            <b class="plain-text">
              <bdi>{item.title}</bdi>
            </b>
            <p class="ann-item-body plain-text">
              <bdi>{item.body}</bdi>
            </p>
            <p class="cap">
              {whenIn(lang, item.createdAt, zone, DATE_TIME)} · {t(AUDIENCE_KEY[item.audience])} · {t('ann.recipients', { n: item.recipients })} · {push(item)}
            </p>
          </li>
        ))}
      </ul>
      {list.moreState === 'failed' ? (
        <p class="errt" role="status">
          <Icon name="alert" />
          {t('ann.moreFailed')}
        </p>
      ) : null}
      {list.more ? (
        <div class="acts-row">
          <button type="button" class="btn" data-testid="ann-more" disabled={list.moreState === 'loading' || !props.online} onClick={props.onMore}>
            {list.moreState === 'loading' ? t('ann.loadingMore') : t('ann.more')}
          </button>
        </div>
      ) : null}
    </>
  );
}
