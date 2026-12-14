import { useEffect, useRef, useState } from 'preact/hooks';
import { useI18n } from '../i18n';
import type { Actor } from '../desksync/ctx';
import type { FollowupList, FollowupRow } from '../desksync/followup';
import { loadFollowup, markContacted, type Channel } from '../desksync/reminders';
import { loadSettings } from '../desksync/settings';
import { can } from '../desksync/staff';
import { renderTemplate, templateFor, waNumber, waText } from '../desksync/whatsapp';
import { errorKey } from './errorText';
import { formatMoney, longDay } from './format';
import { FollowupView, visibleRows, type ShowState } from './FollowupView';
import { useLoad, useNow, useOnlineNow } from './hooks';
import type { PageEnv } from './pageEnv';

/**
 * Wires the Follow-up page: the three lists from the local database, the
 * WhatsApp button (opens the chat through `open_whatsapp`, and only when that
 * worked writes the "contacted" mark) and "Mark contacted" for a call or a
 * word at the counter. Never log a name, a phone or a message.
 */
export function FollowupPage({ env }: { readonly env: PageEnv }) {
  const { t, lang } = useI18n();
  const { ctx, staff, readOnly } = env;
  const now = useNow(60_000);
  const online = useOnlineNow();
  const [list, setList] = useState<FollowupList>('expiring');
  const [show, setShow] = useState<ShowState>('todo');
  const [pkg, setPkg] = useState<string | null>(null);
  const [picked, setPicked] = useState<string | null>(null);
  const busy = useRef(false);

  const { state, retry } = useLoad(async () => ({ followup: await loadFollowup(ctx), settings: await loadSettings(ctx.store) }), [ctx.store, env.refresh]);

  const rows = state.kind === 'ready' ? visibleRows(state.data.followup.lists[list], show, pkg) : [];
  const selected = rows.some((r) => r.customerId === picked) ? picked : (rows[0]?.customerId ?? null);

  /** `remind` itself, or the owner's PIN that opened this page, or the PIN once more (null: refused). */
  const actorFor = async (): Promise<Actor | null> => {
    if (can(staff, 'remind')) return { staff };
    if (env.remindUnlocked) return { staff, ownerApproved: true };
    return (await env.requestOwner({ code: 'remind', label: t('dk.owner.action.remind') })) ? { staff, ownerApproved: true } : null;
  };

  const mark = async (actor: Actor, row: FollowupRow, channel: Channel): Promise<boolean> => {
    try {
      await markContacted(ctx, actor, { customerId: row.customerId, list: row.list, subscriptionId: row.subscriptionId, channel });
      env.changed();
      return true;
    } catch (failure: unknown) {
      env.notify(t(errorKey(failure)), { error: true });
      return false;
    }
  };

  const markOnly = (row: FollowupRow): void => {
    if (busy.current || readOnly) return;
    busy.current = true;
    void (async () => {
      try {
        const actor = await actorFor();
        if (actor === null) return;
        if (await mark(actor, row, 'other')) env.notify(t('dk.fu.done.marked'));
      } finally {
        busy.current = false;
      }
    })();
  };

  const whatsapp = (row: FollowupRow): void => {
    if (busy.current || state.kind !== 'ready' || row.deleted) return;
    const digits = waNumber(row.phone);
    if (digits === null) {
      env.notify(t('dk.fu.err.noNumber'), { error: true });
      return;
    }
    busy.current = true;
    void (async () => {
      try {
        const actor = await actorFor();
        if (actor === null) return;
        const { template } = templateFor(lang, state.data.settings.wa_templates, row.list);
        const message = renderTemplate(template, {
          name: row.name,
          package: row.packageName ?? '',
          end_date: row.endDate === null ? '' : longDay(lang, row.endDate),
          amount: formatMoney(lang, row.debt),
        });
        const text = waText(message);
        try {
          await env.deps.openWhatsapp(digits, text.message);
        } catch {
          env.notify(t('dk.fu.err.open'), { error: true });
          return;
        }
        // A read-only desk can still open the chat; it cannot write the mark.
        if (readOnly) {
          env.notify(t('dk.fu.done.readOnly'));
          return;
        }
        if (await mark(actor, row, 'whatsapp')) env.notify(t(text.shortened ? 'dk.fu.shortened' : 'dk.fu.done.opened'));
      } finally {
        busy.current = false;
      }
    })();
  };

  // Arrows move the highlighted row, W opens WhatsApp, M marks (not behind a dialog, not while typing).
  const keys = useRef({ rows, selected, whatsapp, markOnly });
  keys.current = { rows, selected, whatsapp, markOnly };
  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (event.ctrlKey || event.metaKey || event.altKey) return;
      if (document.querySelector('[role="dialog"]') !== null) return;
      const target = event.target instanceof HTMLElement ? event.target : null;
      if (target !== null && ['INPUT', 'SELECT', 'TEXTAREA'].includes(target.tagName)) return;
      const { rows: current, selected: id } = keys.current;
      const index = current.findIndex((r) => r.customerId === id);
      const row = index < 0 ? undefined : current[index];
      if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
        event.preventDefault();
        const next = current[Math.max(0, Math.min(current.length - 1, index + (event.key === 'ArrowDown' ? 1 : -1)))];
        if (next !== undefined) setPicked(next.customerId);
      } else if ((event.key === 'w' || event.key === 'W') && row !== undefined) {
        event.preventDefault();
        keys.current.whatsapp(row);
      } else if ((event.key === 'm' || event.key === 'M') && row !== undefined) {
        event.preventDefault();
        keys.current.markOnly(row);
      }
    };
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('keydown', onKey);
    };
  }, []);

  return (
    <FollowupView
      state={state.kind === 'ready' ? { kind: 'ready', data: state.data.followup } : state}
      list={list}
      show={show}
      pkg={pkg}
      now={now}
      readOnly={readOnly}
      online={online}
      selectedId={selected}
      onList={(next) => {
        setList(next);
        setPkg(null);
        setPicked(null);
      }}
      onShow={setShow}
      onPkg={setPkg}
      onSelect={setPicked}
      onWhatsapp={whatsapp}
      onMark={markOnly}
      onOpen={env.openMember}
      onRetry={retry}
    />
  );
}
