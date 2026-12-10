import { useEffect, useRef, useState } from 'preact/hooks';
import { useI18n } from '../i18n';
import { customerCheckIns } from '../desksync/checkin';
import type { Actor } from '../desksync/ctx';
import { anonymizeCustomer, archiveCustomer, customerOverview, listCustomers, unarchiveCustomer, type CustomerFilter } from '../desksync/customers';
import { businessDate } from '../desksync/days';
import { loadSettings } from '../desksync/settings';
import { useActionDialog } from './ActionDialog';
import { errorKey } from './errorText';
import { useLoad } from './hooks';
import type { PanelTab } from './MemberPanelView';
import { MembersView, type PanelState } from './MembersView';
import type { PageEnv } from './pageEnv';

/** Wires board 4: list + search + tabs, the member panel and its actions. */
export function MembersPage({ env, customerId, query: initialQuery }: { readonly env: PageEnv; readonly customerId: string | null; readonly query: string }) {
  const { t } = useI18n();
  const { ctx, staff, readOnly } = env;
  const [query, setQuery] = useState(initialQuery);
  const [filter, setFilter] = useState<CustomerFilter>('all');
  // undefined: like the board, the first row is open until someone picks another; null: nobody on purpose.
  const [picked, setSelected] = useState<string | null | undefined>(customerId ?? undefined);
  const [tab, setTab] = useState<PanelTab>('subs');
  const search = useRef<HTMLInputElement>(null);
  const { ask, dialog } = useActionDialog();

  const { state: list, retry: retryList } = useLoad(async () => {
    const result = await listCustomers(ctx, { query, filter });
    const total = query.trim() === '' ? result.counts.all : (await listCustomers(ctx, { limit: 0 })).counts.all;
    return { ...result, total };
  }, [ctx.store, env.refresh, query, filter]);

  const selected = picked === undefined ? (list.kind === 'ready' ? (list.data.rows[0]?.id ?? null) : null) : picked;

  const { state: panelLoad, retry: retryPanel } = useLoad(async () => {
    if (selected === null) return null;
    const overview = await customerOverview(ctx, selected);
    if (overview === null) return null;
    return { overview, visits: await customerCheckIns(ctx.store, selected), today: businessDate(ctx, await loadSettings(ctx.store)) };
  }, [ctx.store, env.refresh, selected]);

  const fail = (error: unknown): void => {
    env.notify(t(errorKey(error)), { error: true });
  };

  const archive = (id: string): void => {
    archiveCustomer(ctx, { staff }, id)
      .then(() => {
        env.changed();
        setSelected(null);
        env.notify(t('dk.mp.archivedNote'), {
          undo: {
            label: t('dk.undo'),
            run: () => {
              unarchiveCustomer(ctx, { staff }, id)
                .then(() => {
                  env.changed();
                  setSelected(id);
                })
                .catch(fail);
            },
          },
        });
      })
      .catch(fail);
  };

  const unarchive = (id: string): void => {
    unarchiveCustomer(ctx, { staff }, id)
      .then(() => {
        env.changed();
      })
      .catch(fail);
  };

  const remove = (id: string): void => {
    void (async () => {
      let actor: Actor = { staff };
      if (staff.role !== 'owner') {
        if (!(await env.requestOwner({ code: 'anonymize_customer', label: t('dk.owner.action.anonymize') }))) return;
        actor = { staff, ownerApproved: true };
      }
      const done = await ask({
        title: t('dk.mp.delete.title'),
        body: t('dk.mp.anonNote'),
        confirm: t('dk.mp.delete.confirm'),
        danger: true,
        run: async () => {
          await anonymizeCustomer(ctx, actor, id);
        },
      });
      if (done) {
        env.changed();
        setSelected(null);
        env.notify(t('dk.mp.deleted.note'));
      }
    })();
  };

  // F5 sells to the open member, also from the search field (a function key types nothing). Not behind a dialog.
  const keys = useRef<{ sell: (() => void) | null }>({ sell: null });
  const canSell = panelLoad.kind === 'ready' && panelLoad.data !== null && panelLoad.data.overview.customer.anonymized_at === null && panelLoad.data.overview.customer.archived_at === null && !readOnly;
  keys.current = { sell: canSell && selected !== null ? () => { env.sell(selected); } : null };
  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (event.key !== 'F5' || event.ctrlKey || event.metaKey || event.altKey) return;
      event.preventDefault();
      if (document.querySelector('[role="dialog"]') !== null) return;
      keys.current.sell?.();
    };
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('keydown', onKey);
    };
  }, []);

  let panel: PanelState = { kind: 'none' };
  if (selected !== null) {
    if (panelLoad.kind === 'loading') panel = { kind: 'loading' };
    else if (panelLoad.kind === 'error') panel = { kind: 'error' };
    else if (panelLoad.data !== null) {
      const id = selected;
      panel = { kind: 'ready', props: { data: panelLoad.data, tab, readOnly, onTab: setTab, onSell: () => { env.sell(id); }, onEdit: () => { env.editMember(id); }, onArchive: () => { archive(id); }, onUnarchive: () => { unarchive(id); }, onDelete: () => { remove(id); } } };
    }
  }

  return (
    <>
      <MembersView
        list={list}
        panel={panel}
        query={query}
        filter={filter}
        selectedId={selected}
        readOnly={readOnly}
        searchRef={search}
        onQuery={setQuery}
        onFilter={setFilter}
        onSelect={setSelected}
        onNew={env.newMember}
        onRetryList={retryList}
        onRetryPanel={retryPanel}
      />
      {dialog}
    </>
  );
}
