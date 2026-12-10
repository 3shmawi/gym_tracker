import { useEffect, useRef, useState } from 'preact/hooks';
import { useI18n } from '../i18n';
import { customerCheckIns } from '../desksync/checkin';
import type { Actor } from '../desksync/ctx';
import { archiveCustomer, customerOverview, listCustomers, unarchiveCustomer, type CustomerFilter } from '../desksync/customers';
import { businessDate } from '../desksync/days';
import { anonymizeMember, removeMemberPhoto, setMemberPhoto } from '../desksync/photos';
import { loadSettings } from '../desksync/settings';
import { useActionDialog } from './ActionDialog';
import { CardPrintDialog, currentCardSlot, rememberPrinted, useCardPrinter } from './CardPrintDialog';
import type { CardData } from './CardView';
import { errorKey } from './errorText';
import { useLoad } from './hooks';
import type { PanelTab } from './MemberPanelView';
import { PhotoDialog } from './PhotoDialog';
import { loadPhotoUrl } from './PhotoAvatar';
import { MembersView, type PanelState } from './MembersView';
import type { PageEnv } from './pageEnv';

/** Wires board 4: list + search + tabs, the member panel and its actions. */
export function MembersPage({ env, customerId, query: initialQuery }: { readonly env: PageEnv; readonly customerId: string | null; readonly query: string }) {
  const { t } = useI18n();
  const { ctx, staff, readOnly } = env;
  const [query, setQueryState] = useState(initialQuery);
  const [filter, setFilterState] = useState<CustomerFilter>('all');
  // Ticked for batch card printing; a new search or tab starts over.
  const [checked, setChecked] = useState<string[]>([]);
  const [cardFor, setCardFor] = useState<{ card: CardData; slot: number } | null>(null);
  const printCards = useCardPrinter(env.deps.print, env.gymName);
  const [photoFor, setPhotoFor] = useState<{ id: string; name: string; barcode: string } | null>(null);
  const setQuery = (next: string): void => {
    setQueryState(next);
    setChecked([]);
  };
  const setFilter = (next: CustomerFilter): void => {
    setFilterState(next);
    setChecked([]);
  };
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
          await anonymizeMember(ctx, env.deps.photos, actor, id);
        },
      });
      if (done) {
        env.changed();
        setSelected(null);
        env.notify(t('dk.mp.deleted.note'));
      }
    })();
  };

  const savePhoto = async (bytes: Uint8Array): Promise<void> => {
    if (photoFor === null) return;
    await setMemberPhoto(ctx, env.deps.photos, { staff }, photoFor.id, bytes);
    setPhotoFor(null);
    env.changed();
    env.notify(t('dk.ph.saved'));
    void env.deps.syncer.refresh();
  };

  const removePhoto = (id: string): void => {
    void (async () => {
      const done = await ask({
        title: t('dk.ph.remove.title'),
        body: t('dk.ph.remove.body'),
        confirm: t('dk.ph.remove'),
        danger: true,
        run: async () => {
          await removeMemberPhoto(ctx, env.deps.photos, { staff }, id);
        },
      });
      if (done) {
        env.changed();
        env.notify(t('dk.ph.removed'));
        void env.deps.syncer.refresh();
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

  const rows = list.kind === 'ready' ? list.data.rows : [];
  const toggle = (id: string): void => {
    setChecked((now) => (now.includes(id) ? now.filter((x) => x !== id) : [...now, id]));
  };
  const toggleAll = (): void => {
    setChecked((now) => (rows.length > 0 && rows.every((row) => now.includes(row.id)) ? [] : rows.map((row) => row.id)));
  };
  // List order, only what is still in the list.
  const printChecked = (): void => {
    const picked = rows.filter((row) => checked.includes(row.id));
    if (picked.length === 0) return;
    rememberPrinted(1, picked.length);
    void (async () => {
      const cards = await Promise.all(picked.map(async (row) => ({ name: row.name, barcode: row.barcode, photoUrl: await loadPhotoUrl(env.deps.photos, row.photoId) })));
      await printCards(cards);
      env.notify(t('dk.card.printed', { n: cards.length }));
    })();
  };
  const printOne = (slot: number): void => {
    if (cardFor === null) return;
    const { card } = cardFor;
    setCardFor(null);
    rememberPrinted(slot, 1);
    void printCards([...Array.from({ length: slot - 1 }, () => null), card]).then(() => {
      env.notify(t('dk.card.printed', { n: 1 }));
    });
  };

  let panel: PanelState = { kind: 'none' };
  if (selected !== null) {
    if (panelLoad.kind === 'loading') panel = { kind: 'loading' };
    else if (panelLoad.kind === 'error') panel = { kind: 'error' };
    else if (panelLoad.data !== null) {
      const id = selected;
      const { customer } = panelLoad.data.overview;
      panel = { kind: 'ready', props: { data: panelLoad.data, tab, readOnly, onTab: setTab, onSell: () => { env.sell(id); }, onEdit: () => { env.editMember(id); }, onPrintCard: () => { void loadPhotoUrl(env.deps.photos, customer.photo_id).then((photoUrl) => { setCardFor({ card: { name: customer.name, barcode: customer.barcode, photoUrl }, slot: currentCardSlot() }); }); }, onPhoto: () => { setPhotoFor({ id, name: customer.name, barcode: customer.barcode }); }, onRemovePhoto: () => { removePhoto(id); }, onArchive: () => { archive(id); }, onUnarchive: () => { unarchive(id); }, onDelete: () => { remove(id); } } };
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
        checked={checked}
        searchRef={search}
        onQuery={setQuery}
        onFilter={setFilter}
        onSelect={setSelected}
        onNew={env.newMember}
        onToggle={toggle}
        onToggleAll={toggleAll}
        onClearChecked={() => { setChecked([]); }}
        onPrintChecked={printChecked}
        onRetryList={retryList}
        onRetryPanel={retryPanel}
      />
      {dialog}
      {photoFor === null ? null : <PhotoDialog camera={env.deps.camera} name={photoFor.name} barcode={photoFor.barcode} onUse={savePhoto} onCancel={() => { setPhotoFor(null); }} />}
      {cardFor === null ? null : <CardPrintDialog gymName={env.gymName} card={cardFor.card} initialSlot={cardFor.slot} onPrint={printOne} onCancel={() => { setCardFor(null); }} />}
    </>
  );
}
