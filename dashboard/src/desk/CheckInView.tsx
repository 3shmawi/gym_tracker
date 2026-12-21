import type { Ref } from "preact";
import { StateBlock } from "../ui/states";
import { Icon } from "../ui/icons";
import { useI18n, type MessageKey } from "../i18n";
import type { TodayCheckIn } from "../desksync/checkin";
import {
  DELETED_CUSTOMER_NAME,
  type CustomerRow,
  type CustomerSummary,
} from "../desksync/customers";
import type { SubView } from "../desksync/derive";
import { formatMoney, shortDay, timeOf } from "./format";
import { resultChip, subLine } from "./memberText";
import { AppCheckInMark } from "./AppCheckInMark";
import { DoorButton, DoorQrView, type DoorPanelProps } from "./DoorQrView";
import { PhotoAvatar } from "./PhotoAvatar";
import { LoadingBlock, PageError } from "./StateViews";

export type RefusedKey =
  | "frozen"
  | "expired"
  | "no_sessions"
  | "none"
  | "not_started";

/** The customer block of a result card. */
export interface CardCustomer {
  customer: CustomerRow;
  /** The subscription the result is about (null: none). */
  sub: { name: string; view: SubView; pkgSessions: number | null } | null;
  debt: number;
  today: string;
}

export type ResultCard =
  | ({ kind: "ok" | "override" | "already"; at: number } & CardCustomer)
  | ({
      kind: "refused";
      at: number;
      result: RefusedKey;
      subscriptionId: string | null;
    } & CardCustomer)
  | { kind: "unknown"; barcode: string; at: number }
  | { kind: "failed"; message: string };

/** A refused card with no current subscription to use (none, ended, no sessions left) can be renewed. */
export const offersRenewal = (card: ResultCard): boolean =>
  card.kind === "refused" && (card.result === "none" || card.result === "expired" || card.result === "no_sessions");

export type CheckInTab = "all" | "override" | "refused";

export interface CheckInListData {
  rows: TodayCheckIn[];
  counts: { all: number; override: number; refused: number };
}

export type ListState =
  | { kind: "loading" }
  | { kind: "error" }
  | { kind: "ready"; data: CheckInListData };

export interface CheckInViewProps {
  scanRef: Ref<HTMLInputElement>;
  text: string;
  busy: boolean;
  readOnly: boolean;
  card: ResultCard | null;
  /** Name matches to pick from (null: none asked for); `query` is what was typed. */
  matches: { query: string; rows: CustomerSummary[] } | null;
  list: ListState;
  tab: CheckInTab;
  onText: (text: string) => void;
  onSubmit: () => void;
  onEscape: () => void;
  onPick: (customerId: string) => void;
  onTab: (tab: CheckInTab) => void;
  onOpenMember: (customerId: string) => void;
  onSell: (customerId: string) => void;
  onOverride: () => void;
  onNewMember: () => void;
  onVoid: (row: TodayCheckIn) => void;
  onRetryList: () => void;
  /** The door check-in QR panel (docs/designs/desk_door_code.md); left out where there is none. */
  door?: DoorPanelProps | undefined;
}

const REFUSED_TITLE: Record<RefusedKey, MessageKey> = {
  expired: "dk.ci.refused.expired",
  frozen: "dk.ci.refused.frozen",
  no_sessions: "dk.ci.refused.no_sessions",
  none: "dk.ci.refused.none",
  not_started: "dk.ci.refused.not_started",
};

const firstName = (name: string): string => name.trim().split(" ")[0] ?? name;

/** Board 3: the scan field, the result card for each outcome, today's check-ins. */
export function CheckInView(props: CheckInViewProps) {
  const { t } = useI18n();
  const { scanRef, text, busy, readOnly, matches, onText, onSubmit, onEscape } =
    props;
  return (
    <div class="dk-checkin">
      <div class="dk-scan-col">
        <div class="dk-pagehead">
          <h1 class="dk-title">{t("dk.ci.title")}</h1>
          <div role="status" class="dk-ready">
            <span class={`dot${readOnly ? " off" : ""}`} aria-hidden="true" />
            {t(
              readOnly ? "dk.ci.readOnly" : busy ? "dk.ci.busy" : "dk.ci.ready",
            )}
          </div>
          {props.door === undefined ? null : <DoorButton door={props.door} />}
        </div>

        <form
          class="dk-scan"
          onSubmit={(event) => {
            event.preventDefault();
            onSubmit();
          }}
        >
          <Icon name="scan" />
          <input
            ref={scanRef}
            data-scan="1"
            data-guide-target="scan"
            class="dk-scan-in"
            type="text"
            dir="auto"
            autoComplete="off"
            maxLength={100}
            aria-label={t("dk.ci.scan.label")}
            placeholder={t("dk.ci.scan.placeholder")}
            disabled={readOnly}
            aria-busy={busy}
            value={text}
            onInput={(event) => {
              onText(event.currentTarget.value);
            }}
            onKeyDown={(event) => {
              if (event.key === "Escape") {
                event.preventDefault();
                onEscape();
              }
            }}
          />
          <kbd>F2</kbd>
        </form>

        {matches === null ? null : (
          <Matches matches={matches} onPick={props.onPick} busy={busy} />
        )}

        <section
          class="dk-result-wrap"
          aria-live="polite"
          aria-label={t("dk.ci.result.label")}
        >
          <ResultView {...props} />
        </section>
      </div>

      <aside class="dk-card-s dk-today-list" aria-labelledby="dk-td-h">
        <div class="dk-card-head">
          <h2 id="dk-td-h" class="h2">
            {t("dk.ci.today")}
          </h2>
          {props.list.kind === "ready" ? (
            <b class="num h2">{props.list.data.counts.all}</b>
          ) : null}
        </div>
        <TodayList {...props} />
      </aside>
      {props.door?.open === true ? <DoorQrView door={props.door} /> : null}
    </div>
  );
}

function Matches({
  matches,
  onPick,
  busy,
}: {
  readonly matches: { query: string; rows: CustomerSummary[] };
  readonly onPick: (id: string) => void;
  readonly busy: boolean;
}) {
  const { t } = useI18n();
  if (matches.rows.length === 0) {
    return (
      <p class="dk-note" role="status">
        {t("dk.ci.noMatch", { query: matches.query })}
      </p>
    );
  }
  return (
    <section class="dk-matches" aria-label={t("dk.ci.pick")}>
      <p class="cap">{t("dk.ci.pick")}</p>
      <ul>
        {matches.rows.map((row) => (
          <li key={row.id}>
            <button
              type="button"
              class="dk-row"
              disabled={busy}
              onClick={() => {
                onPick(row.id);
              }}
            >
              <PhotoAvatar photoId={row.photoId} name={row.name} className="dk-ini" />
              <span class="dk-row-main">
                <b class="dk-ell" title={row.name}>
                  <bdi>{row.name}</bdi>
                </b>
                <span class="dk-code-s">
                  <bdi dir="ltr">{row.barcode}</bdi>
                  {row.phone === null ? null : <> · <bdi dir="ltr">{row.phone}</bdi></>}
                </span>
              </span>
            </button>
          </li>
        ))}
      </ul>
    </section>
  );
}

function ResultView(props: CheckInViewProps) {
  const i18n = useI18n();
  const { t, lang } = i18n;
  const { card, readOnly } = props;
  if (card === null) {
    return (
      <div class="dk-result idle">
        <Icon name="scan" />
        <p class="sub">{t("dk.ci.idle")}</p>
      </div>
    );
  }
  if (card.kind === "failed") {
    return (
      <div class="dk-result tone-err" role="alert">
        <div class="dk-result-head">
          <Icon name="alert" />
          <h2 class="dk-result-title">{card.message}</h2>
        </div>
      </div>
    );
  }
  if (card.kind === "unknown") {
    return (
      <div class="dk-result tone-quiet">
        <div class="dk-result-head">
          <Icon name="alert" />
          <h2 class="dk-result-title">{t("dk.ci.unknown.title")}</h2>
          <span class="dk-result-time num">{timeOf(lang, card.at)}</span>
        </div>
        <div class="dk-result-body">
          <p class="sub">
            {t("dk.ci.unknown.body")} <bdi dir="ltr">{card.barcode}</bdi>
          </p>
        </div>
        <div class="dk-result-acts">
          <button
            type="button"
            class="btn dk-dark"
            disabled={readOnly}
            onClick={props.onNewMember}
          >
            {t("dk.ci.newMember")} <kbd>F3</kbd>
          </button>
        </div>
      </div>
    );
  }

  const name =
    card.customer.name === DELETED_CUSTOMER_NAME
      ? t("dk.deletedMember")
      : card.customer.name;
  let tone = "ok";
  let title: string;
  switch (card.kind) {
    case "ok":
      tone = "ok";
      title = t("dk.ci.ok", { name: firstName(name) });
      break;
    case "override":
      tone = "new";
      title = t("dk.ci.override", { name: firstName(name) });
      break;
    case "already":
      tone = "keep";
      title = t("dk.ci.already", { time: timeOf(lang, card.at) });
      break;
    case "refused":
      tone =
        card.result === "frozen"
          ? "keep"
          : card.result === "no_sessions"
            ? "warn"
            : card.result === "expired"
              ? "err"
              : "quiet";
      title = t(REFUSED_TITLE[card.result]);
      break;
  }
  const sub = card.sub;
  const endDay = sub?.view.endDate ?? null;
  return (
    <div class={`dk-result tone-${tone}`}>
      <div class="dk-result-head">
        <Icon name={card.kind === "refused" ? "alert" : "check"} />
        <h2 class="dk-result-title">
          <bdi>{title}</bdi>
        </h2>
        <span class="dk-result-time num">{timeOf(lang, card.at)}</span>
      </div>
      <div class="dk-result-body">
        <PhotoAvatar photoId={card.customer.anonymized_at === null ? card.customer.photo_id : null} name={name} className="dk-ini big" />
        <div class="dk-result-info">
          <div class="dk-cname" title={name}>
            <bdi>{name}</bdi>
          </div>
          <div class="dk-cmeta">
            <bdi dir="ltr">{card.customer.barcode}</bdi>
            {card.customer.phone === null ? null : (
              <> · <bdi dir="ltr">{card.customer.phone}</bdi></>
            )}
          </div>
          <dl class="dk-facts">
            <div>
              <dt>{t("dk.ci.fact.package")}</dt>
              <dd><bdi>{sub === null ? "—" : sub.name}</bdi></dd>
            </div>
            <div>
              <dt>
                {t(
                  sub?.view.status === "active"
                    ? "dk.ci.fact.ends"
                    : "dk.ci.fact.status",
                )}
              </dt>
              <dd>
                {sub?.view.status === "active" && endDay !== null
                  ? `${shortDay(lang, endDay)} · `
                  : ""}
                {subLine(
                  i18n,
                  lang,
                  sub?.view ?? null,
                  card.today,
                  sub?.pkgSessions ?? null,
                )}
              </dd>
            </div>
            {card.debt > 0 ? (
              <div class="debt">
                <dt>{t("dk.ci.fact.debt")}</dt>
                <dd>{formatMoney(lang, card.debt)}</dd>
              </div>
            ) : null}
          </dl>
        </div>
      </div>
      <div class="dk-result-acts">
        <button
          type="button"
          class="btn"
          onClick={() => {
            props.onOpenMember(card.customer.id);
          }}
        >
          {t("dk.ci.memberPage")} <kbd>F4</kbd>
        </button>
        {card.kind === "refused" ? (
          <button
            type="button"
            class="btn dk-dark"
            disabled={readOnly}
            onClick={props.onOverride}
          >
            {t("dk.ci.letIn")} <kbd>F8</kbd>
          </button>
        ) : null}
        {offersRenewal(card) ? (
          <button
            type="button"
            class="btn pri"
            disabled={readOnly}
            onClick={() => {
              props.onSell(card.customer.id);
            }}
          >
            {t("dk.ci.renew")} <kbd>F5</kbd>
          </button>
        ) : null}
      </div>
    </div>
  );
}

const TABS: { tab: CheckInTab; label: MessageKey }[] = [
  { tab: "all", label: "dk.ci.tab.all" },
  { tab: "override", label: "dk.ci.tab.override" },
  { tab: "refused", label: "dk.ci.tab.refused" },
];

function TodayList({
  list,
  tab,
  readOnly,
  onTab,
  onVoid,
  onRetryList,
}: CheckInViewProps) {
  const { t, lang } = useI18n();
  if (list.kind === "loading") return <LoadingBlock />;
  if (list.kind === "error") return <PageError onRetry={onRetryList} />;
  const { rows, counts } = list.data;
  const shown = rows.filter((row) =>
    tab === "all"
      ? true
      : tab === "override"
        ? row.result === "override"
        : row.result !== "ok" && row.result !== "override",
  );
  return (
    <>
      <div class="dk-tabs-s" role="tablist" aria-label={t("dk.ci.today")}>
        {TABS.map((item) => (
          <button
            key={item.tab}
            type="button"
            role="tab"
            aria-selected={tab === item.tab}
            class={tab === item.tab ? "on" : ""}
            onClick={() => {
              onTab(item.tab);
            }}
          >
            {t(item.label)} <span class="num">{counts[item.tab]}</span>
          </button>
        ))}
      </div>
      {shown.length === 0 ? (
        <StateBlock icon="clock" title={t("dk.ci.empty")}>
          <p class="sub">{t("dk.ci.emptyBody")}</p>
        </StateBlock>
      ) : (
        <div role="tabpanel">
          <ul class="dk-list">
            {shown.map((row) => {
              const chip = resultChip(row.result, row.voided);
              const name = row.anonymized ? t("dk.deletedMember") : row.name;
              const voidable =
                !row.voided &&
                (row.result === "ok" || row.result === "override");
              return (
                <li
                  key={row.id}
                  class={`dk-item${row.voided ? " voided" : ""}`}
                >
                  {row.source === "app" ? (
                    <PhotoAvatar photoId={row.photoId} name={name} className="dk-ini sm" />
                  ) : (
                    <span class={`dot ${chip.tone}`} aria-hidden="true" />
                  )}
                  <div class="dk-item-main">
                    <b class="dk-ell" title={name}>
                      <bdi>{name}</bdi>
                    </b>
                    <span class="dk-note-s">
                      <bdi>{t(chip.key)}
                      {row.overrideReason === null
                        ? ""
                        : ` · «${row.overrideReason}»`}</bdi>
                    </span>
                    <AppCheckInMark row={row} />
                  </div>
                  <span class="dk-time num">{timeOf(lang, row.at)}</span>
                  {voidable ? (
                    <button
                      type="button"
                      class="btn sm ghost"
                      disabled={readOnly}
                      aria-label={t("dk.ci.void.row", { name })}
                      onClick={() => {
                        onVoid(row);
                      }}
                    >
                      {t("dk.ci.void")}
                    </button>
                  ) : null}
                </li>
              );
            })}
          </ul>
        </div>
      )}
    </>
  );
}
