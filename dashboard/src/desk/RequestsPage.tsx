import { useRef, useState } from 'preact/hooks';
import { useI18n } from '../i18n';
import type { Actor } from '../desksync/ctx';
import { decideRequest, listRequests, openRequestCount, type RequestFilter, type RequestItem } from '../desksync/requests';
import { can } from '../desksync/staff';
import { waNumber, waText } from '../desksync/whatsapp';
import { useActionDialog } from './ActionDialog';
import { errorKey } from './errorText';
import { formatMoney } from './format';
import { useLoad, useOnlineNow } from './hooks';
import type { PageEnv } from './pageEnv';
import { RequestsView } from './RequestsView';

/**
 * Wires the Requests page: the open and closed lists from the local database, and the answers
 * (accept, decline, checking), which are online calls to the server (it decides under its own lock).
 * The member's payer name and transfer reference are shown here and nowhere else: never log them.
 */
export function RequestsPage({ env }: { readonly env: PageEnv }) {
  const { t, lang } = useI18n();
  const { ctx, staff, readOnly } = env;
  const online = useOnlineNow();
  const [filter, setFilter] = useState<RequestFilter>('open');
  const [picked, setPicked] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const working = useRef(false);
  const { ask, dialog } = useActionDialog();

  const { state, retry } = useLoad(
    async () => ({ items: await listRequests(ctx.store, filter, Date.now()), openCount: await openRequestCount(ctx.store) }),
    [ctx.store, env.refresh, filter],
  );
  const items = state.kind === 'ready' ? state.data.items : [];
  const selected = items.some((r) => r.id === picked) ? picked : (items[0]?.id ?? null);

  /** `requests` itself, or the owner PIN that opened this page, or the PIN once more (null: refused). */
  const actorFor = async (): Promise<Actor | null> => {
    if (can(staff, 'requests')) return { staff };
    if (env.requestsUnlocked === true) return { staff, ownerApproved: true };
    return (await env.requestOwner({ code: 'requests', label: t('dk.owner.action.requests') })) ? { staff, ownerApproved: true } : null;
  };

  const answer = (item: RequestItem, decision: 'accept' | 'decline' | 'checking'): void => {
    if (working.current || readOnly) return;
    working.current = true;
    setBusy(true);
    void (async () => {
      try {
        const actor = await actorFor();
        if (actor === null) return;
        const run = async (text: string): Promise<void> => {
          await decideRequest({ store: ctx.store, api: { requestDecide: env.deps.requestDecide } }, actor, item.id, decision, text);
        };
        const done =
          decision === 'accept'
            ? await ask({
                title: t('dk.req.accept.title'),
                body: item.kind === 'renew' ? t('dk.req.accept.renew', { price: item.price === null ? '' : formatMoney(lang, item.price) }) : t('dk.req.accept.freeze'),
                confirm: t('dk.req.accept.confirm'),
                run: () => run(''),
              })
            : await ask({
                title: t(decision === 'decline' ? 'dk.req.decline.title' : 'dk.req.checking.title'),
                reasonLabel: t(decision === 'decline' ? 'dk.req.decline.label' : 'dk.req.checking.label'),
                confirm: t(decision === 'decline' ? 'dk.req.decline.confirm' : 'dk.req.checking.confirm'),
                danger: decision === 'decline',
                run: (text) => run(text),
              });
        if (!done) return;
        env.notify(t(`dk.req.done.${decision}`));
        // Pull the new state now (the next sync would also bring it).
        void env.deps.syncer.syncNow();
        env.changed();
      } catch (failure: unknown) {
        env.notify(t(errorKey(failure)), { error: true });
      } finally {
        working.current = false;
        setBusy(false);
      }
    })();
  };

  const whatsapp = (item: RequestItem): void => {
    const digits = item.anonymized ? null : waNumber(item.phone);
    if (digits === null) {
      env.notify(t('dk.req.wa.noNumber'), { error: true });
      return;
    }
    const text = waText(t('dk.req.wa.text', { name: item.name, gym: env.gymName }));
    env.deps.openWhatsapp(digits, text.message).catch(() => {
      env.notify(t('dk.req.wa.fail'), { error: true });
    });
  };

  return (
    <>
      <RequestsView
        state={state.kind === 'ready' ? { kind: 'ready', items: state.data.items, openCount: state.data.openCount } : state}
        filter={filter}
        selectedId={selected}
        now={Date.now()}
        online={online}
        readOnly={readOnly}
        busy={busy}
        onFilter={(next) => {
          setFilter(next);
          setPicked(null);
        }}
        onSelect={setPicked}
        onAccept={(item) => { answer(item, 'accept'); }}
        onDecline={(item) => { answer(item, 'decline'); }}
        onChecking={(item) => { answer(item, 'checking'); }}
        onWhatsapp={whatsapp}
        onOpenMember={env.openMember}
        onRetry={retry}
      />
      {dialog}
    </>
  );
}
