import { useEffect, useRef, useState } from 'preact/hooks';
import { useI18n } from '../i18n';
import { customerCheckIns } from '../desksync/checkin';
import { activeLink, requestLinkCode } from '../desksync/links';
import type { Actor } from '../desksync/ctx';
import { archiveCustomer, customerOverview, listCustomers, unarchiveCustomer, type CustomerFilter } from '../desksync/customers';
import { businessDate } from '../desksync/days';
import { customerCreditSales } from '../desksync/sales';
import { collectPayment, customerPayments, refundPayment, type PaymentLine } from '../desksync/payments';
import { can } from '../desksync/staff';
import { anonymizeMember, removeMemberPhoto, setMemberPhoto } from '../desksync/photos';
import { loadSettings } from '../desksync/settings';
import { useActionDialog } from './ActionDialog';
import { useAmountDialog } from './AmountDialog';
import { blobToBase64, renderCardPng } from './cardImage';
import { waNumber } from '../desksync/whatsapp';
import { CardPrintDialog, currentCardSlot, rememberPrinted, useCardPrinter } from './CardPrintDialog';
import type { CardData } from './CardView';
import { errorKey } from './errorText';
import { formatMoney } from './format';
import { useLoad } from './hooks';
import type { PanelTab } from './MemberPanelView';
import { LinkCodeDialog } from './LinkCodeDialog';
import { PhotoDialog } from './PhotoDialog';
import { loadPhotoUrl } from './PhotoAvatar';
import { MembersView, type PanelState } from './MembersView';
import type { PageEnv } from './pageEnv';

/** Wires board 4: list + search + tabs, the member panel and its actions. */
export function MembersPage({ env, customerId, query: initialQuery }: { readonly env: PageEnv; readonly customerId: string | null; readonly query: string }) {
  const { t, lang, dir } = useI18n();
  const { ctx, staff, readOnly } = env;
  const [query, setQueryState] = useState(initialQuery);
  const [filter, setFilterState] = useState<CustomerFilter>('all');
  // Ticked for batch card printing; a new search or tab starts over.
  const [checked, setChecked] = useState<string[]>([]);
  const [cardFor, setCardFor] = useState<{ card: CardData; slot: number; phone: string | null } | null>(null);
  const [cardBusy, setCardBusy] = useState(false);
  const printCards = useCardPrinter(env.deps.print, env.gymName);
  const [linkFor, setLinkFor] = useState<{ id: string; name: string } | null>(null);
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
  const { ask: askAmount, dialog: amountDialog } = useAmountDialog();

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
    return { overview, visits: await customerCheckIns(ctx.store, selected), payments: await customerPayments(ctx.store, selected), creditSales: await customerCreditSales(ctx.store, selected), today: businessDate(ctx, await loadSettings(ctx.store)), linkedAt: (await activeLink(ctx.store, selected))?.linkedAt ?? null };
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

  /** The permission itself (or the owner's PIN once) for a payment action; null when the PIN was refused. */
  const actorFor = async (allowedBy: boolean, code: string, label: string): Promise<Actor | null> => {
    if (allowedBy) return { staff };
    return (await env.requestOwner({ code, label })) ? { staff, ownerApproved: true } : null;
  };

  const collect = (id: string, debt: number): void => {
    void (async () => {
      const actor = await actorFor(can(staff, 'subscribe') || can(staff, 'sell'), 'collect_payment', t('dk.owner.action.collect'));
      if (actor === null) return;
      let collected = 0;
      const done = await askAmount({
        title: t('dk.collect.title'),
        body: t('dk.collect.body', { amount: formatMoney(lang, debt) }),
        amountLabel: t('dk.collect.amount'),
        amount: debt,
        methods: true,
        confirm: t('dk.collect.confirm'),
        run: async ({ amount, method }) => {
          await collectPayment(ctx, actor, id, amount, method);
          collected = amount;
        },
      });
      if (done) {
        env.changed();
        env.notify(t('dk.collect.done', { amount: formatMoney(lang, collected) }));
      }
    })();
  };

  const refund = (payment: PaymentLine): void => {
    void (async () => {
      const actor = await actorFor(can(staff, 'void'), 'refund_payment', t('dk.owner.action.refund'));
      if (actor === null) return;
      let refunded = 0;
      const done = await askAmount({
        title: t('dk.refund.title'),
        body: t('dk.refund.body', { amount: formatMoney(lang, payment.refundable) }),
        amountLabel: t('dk.refund.amount'),
        amount: payment.refundable,
        textLabel: t('dk.refund.reason'),
        confirm: t('dk.refund.confirm'),
        danger: true,
        run: async ({ amount, text }) => {
          await refundPayment(ctx, actor, payment.id, amount, text);
          refunded = amount;
        },
      });
      if (done) {
        env.changed();
        env.notify(t('dk.refund.done', { amount: formatMoney(lang, refunded) }));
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

  const cardPng = (card: CardData): Promise<Blob> => renderCardPng(card, { gymName: env.gymName, t, dir });
  const cardWhatsapp = (): void => {
    if (cardFor === null || cardBusy) return;
    const digits = waNumber(cardFor.phone);
    if (digits === null) return;
    const { card } = cardFor;
    setCardBusy(true);
    void (async () => {
      try {
        try {
          const blob = await cardPng(card);
          await navigator.clipboard.write([new ClipboardItem({ 'image/png': blob })]);
        } catch {
          env.notify(t('dk.card.copyFailed'), { error: true });
          return;
        }
        try {
          await env.deps.openWhatsapp(digits, t('dk.card.waText', { gym: env.gymName }));
        } catch {
          env.notify(t('dk.card.openFailed'), { error: true });
          return;
        }
        env.notify(t('dk.card.waPaste'));
      } finally {
        setCardBusy(false);
      }
    })();
  };
  const cardSave = (): void => {
    if (cardFor === null || cardBusy) return;
    const { card } = cardFor;
    setCardBusy(true);
    void (async () => {
      try {
        const file = await env.deps.saveCardImage(card.barcode, await blobToBase64(await cardPng(card)));
        env.notify(t('dk.card.saved', { file }));
      } catch {
        env.notify(t('dk.card.saveFailed'), { error: true });
      } finally {
        setCardBusy(false);
      }
    })();
  };

  let panel: PanelState = { kind: 'none' };
  if (selected !== null) {
    if (panelLoad.kind === 'loading') panel = { kind: 'loading' };
    else if (panelLoad.kind === 'error') panel = { kind: 'error' };
    else if (panelLoad.data !== null) {
      const id = selected;
      const { customer } = panelLoad.data.overview;
      panel = { kind: 'ready', props: { data: panelLoad.data, tab, readOnly, onTab: setTab, onSell: () => { env.sell(id); }, onCollect: () => { collect(id, panelLoad.data?.overview.debt ?? 0); }, onRefund: refund, onEdit: () => { env.editMember(id); }, onPrintCard: () => { void loadPhotoUrl(env.deps.photos, customer.photo_id).then((photoUrl) => { setCardFor({ card: { name: customer.name, barcode: customer.barcode, photoUrl }, slot: currentCardSlot(), phone: customer.phone }); }); }, onLink: () => { setLinkFor({ id, name: customer.name }); }, onPhoto: () => { setPhotoFor({ id, name: customer.name, barcode: customer.barcode }); }, onRemovePhoto: () => { removePhoto(id); }, onArchive: () => { archive(id); }, onUnarchive: () => { unarchive(id); }, onDelete: () => { remove(id); } } };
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
      {amountDialog}
      {linkFor === null ? null : <LinkCodeDialog name={linkFor.name} request={() => requestLinkCode({ store: ctx.store, api: { linkCode: env.deps.linkCode } }, { staff }, linkFor.id)} onClose={() => { setLinkFor(null); }} />}
      {photoFor === null ? null : <PhotoDialog camera={env.deps.camera} name={photoFor.name} barcode={photoFor.barcode} onUse={savePhoto} onCancel={() => { setPhotoFor(null); }} />}
      {cardFor === null ? null : <CardPrintDialog gymName={env.gymName} card={cardFor.card} initialSlot={cardFor.slot} onPrint={printOne} onCancel={() => { setCardFor(null); }} onWhatsapp={cardWhatsapp} onSaveImage={cardSave} busy={cardBusy} waDisabledReason={waNumber(cardFor.phone) === null ? t('dk.card.noNumber') : null} />}
    </>
  );
}
