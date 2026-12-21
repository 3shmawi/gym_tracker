import { useI18n, type MessageKey } from '../i18n';
import type { Package } from '../desksync/packages';
import type { ProductStock } from '../desksync/products';
import type { StaffRow } from '../desksync/staff';
import { PERMISSIONS } from '../desksync/staff';
import { FOLLOWUP_LISTS, type FollowupList } from '../desksync/followup';
import { budgetOf, codePoints, DEFAULT_TEMPLATES, PLACEHOLDERS, renderTemplate, waText } from '../desksync/whatsapp';
import { formatMoney, formatWhen, longDay } from './format';
import { insertRange } from './waInsert';
import { useRef, useState } from 'preact/hooks';
import { Money } from './Money';
import type { UpdateSnapshot } from '../desksync/updates';
import { PERM_TEXT } from './permText';
import { initialOf } from './memberText';
import { LoadingBlock, PageError } from './StateViews';

export type SettingsSection = 'packages' | 'products' | 'staff' | 'discount' | 'receipt' | 'appearance' | 'door' | 'updates';

const NAV: { section: SettingsSection; label: MessageKey }[] = [
  { section: 'packages', label: 'dk.set.nav.packages' },
  { section: 'products', label: 'dk.set.nav.products' },
  { section: 'staff', label: 'dk.set.nav.staff' },
  { section: 'discount', label: 'dk.set.nav.discount' },
  { section: 'receipt', label: 'dk.set.nav.receipt' },
  { section: 'appearance', label: 'dk.set.nav.appearance' },
  { section: 'door', label: 'dk.set.nav.door' },
  { section: 'updates', label: 'dk.update.set.title' },
];

export interface SettingsData {
  packages: Package[];
  products: ProductStock[];
  staff: StaffRow[];
}

export type DiscountField = 'limit' | 'cash' | 'tz';

/** The two text sections: what is typed, what is wrong, whether it differs from what is saved. */
export interface DiscountForm {
  limit: string;
  cash: string;
  tz: string;
  errors: Partial<Record<DiscountField, MessageKey>>;
  dirty: boolean;
  busy: boolean;
}

export interface ReceiptForm {
  header: string;
  error: MessageKey | null;
  dirty: boolean;
  busy: boolean;
}

/** The three WhatsApp templates as typed (what is shown), what is wrong with each, and whether they differ from what is saved. */
export interface WhatsappForm {
  values: Record<FollowupList, string>;
  errors: Partial<Record<FollowupList, MessageKey>>;
  dirty: boolean;
  busy: boolean;
}

/** The check-in QR section (docs/designs/desk_door_code.md): whether this desk has the code, and the "I have the printed code" form. */
export interface DoorForm {
  saved: boolean;
  /** The typed code form is open. */
  typing: boolean;
  text: string;
  error: MessageKey | null;
  busy: boolean;
}

export interface SettingsViewProps {
  state: { kind: 'loading' } | { kind: 'error' } | { kind: 'ready'; data: SettingsData };
  active: SettingsSection;
  readOnly: boolean;
  discount: DiscountForm;
  receipt: ReceiptForm;
  whatsapp: WhatsappForm;
  reduceEffects: boolean;
  /** The check-in QR section; left out where there is none. */
  door?: DoorForm | undefined;
  /** The Updates section (desk builds): the state, whether the signed-in person is the owner, "Check now". */
  updates?: { snapshot: UpdateSnapshot; isOwner: boolean; onCheck: () => void } | undefined;
  onNav: (section: SettingsSection) => void;
  onRetry: () => void;
  onAddPackage: () => void;
  onEditPackage: (id: string) => void;
  onAddProduct: () => void;
  onEditProduct: (id: string) => void;
  onCountProduct: (id: string) => void;
  onAddStaff: () => void;
  onEditStaff: (id: string) => void;
  onChangePin: (id: string) => void;
  onDiscount: (field: DiscountField, value: string) => void;
  onSaveDiscount: () => void;
  onReceipt: (value: string) => void;
  onSaveReceipt: () => void;
  onWhatsapp: (list: FollowupList, value: string) => void;
  onResetWhatsapp: (list: FollowupList) => void;
  onSaveWhatsapp: () => void;
  onReduce: (on: boolean) => void;
  onDoorHave?: (() => void) | undefined;
  onDoorText?: ((value: string) => void) | undefined;
  onDoorSave?: (() => void) | undefined;
  onDoorCancel?: (() => void) | undefined;
  onDoorMake?: (() => void) | undefined;
}

export const TIME_ZONES = ['Africa/Cairo', 'Asia/Riyadh', 'Asia/Dubai', 'Asia/Kuwait', 'Asia/Qatar', 'Asia/Amman', 'Asia/Beirut', 'Africa/Tripoli', 'Africa/Tunis', 'Africa/Casablanca', 'Europe/London'];

/** Board 11: the sections of Settings in one scrolling page, the section list on the side. */
export function SettingsView(props: SettingsViewProps) {
  const { t } = useI18n();
  let body;
  if (props.state.kind === 'loading') body = <LoadingBlock />;
  else if (props.state.kind === 'error') body = <PageError onRetry={props.onRetry} />;
  else {
    body = (
      <>
        <PackagesSection {...props} packages={props.state.data.packages} />
        <ProductsSection {...props} products={props.state.data.products} />
        <StaffSection {...props} staff={props.state.data.staff} />
        <DiscountSection {...props} />
        <ReceiptSection {...props} />
        <WhatsappSection {...props} />
        <AppearanceSection {...props} />
        {props.door === undefined ? null : <DoorSection {...props} door={props.door} />}
        {props.updates === undefined ? null : <UpdatesSection {...props.updates} />}
      </>
    );
  }
  return (
    <div class="dk-settings">
      <aside class="dk-set-side">
        <h1 class="dk-title sm">{t('dk.settings.title')}</h1>
        <nav aria-label={t('dk.set.nav.label')}>
          <ul class="dk-set-nav">
            {NAV.map((item) => (
              <li key={item.section}>
                <button type="button" class={props.active === item.section ? 'on' : ''} aria-current={props.active === item.section ? 'page' : undefined} onClick={() => { props.onNav(item.section); }}>
                  {t(item.label)}
                </button>
              </li>
            ))}
          </ul>
        </nav>
        <p class="cap">{t('dk.set.nav.note')}</p>
      </aside>
      <div class="dk-set-body">{body}</div>
    </div>
  );
}

function SectionHead({ id, title, action }: { readonly id: string; readonly title: string; readonly action?: { label: string; onClick: () => void; disabled: boolean } }) {
  return (
    <div class="dk-card-head">
      <h2 id={`${id}-h`} class="dk-h3">
        {title}
      </h2>
      {action === undefined ? null : (
        <button type="button" class="btn pri sm" disabled={action.disabled} onClick={action.onClick}>
          {action.label}
        </button>
      )}
    </div>
  );
}

function PackagesSection({ packages, readOnly, onAddPackage, onEditPackage }: SettingsViewProps & { packages: Package[] }) {
  const { t, lang } = useI18n();
  return (
    <section id="dk-set-packages" class="dk-set-card" aria-labelledby="dk-set-packages-h">
      <SectionHead id="dk-set-packages" title={t('dk.set.pkg.title')} action={{ label: t('dk.set.pkg.add'), onClick: onAddPackage, disabled: readOnly }} />
      {packages.length === 0 ? (
        <p class="sub dk-empty-line">{t('dk.set.pkg.empty')}</p>
      ) : (
        <div class="dk-tablebox">
          <table class="dk-table pk" aria-labelledby="dk-set-packages-h">
            <thead>
              <tr>
                <th scope="col">{t('dk.set.pkg.name')}</th>
                <th scope="col">{t('dk.set.pkg.days')}</th>
                <th scope="col">{t('dk.set.pkg.sessions')}</th>
                <th scope="col">{t('dk.set.pkg.freeze')}</th>
                <th scope="col">{t('dk.set.pkg.price')}</th>
                <th scope="col">{t('dk.set.pkg.active')}</th>
              </tr>
            </thead>
            <tbody>
              {packages.map((p) => (
                <tr key={p.id} class={p.active ? '' : 'dk-quiet'}>
                  <th scope="row">
                    <button type="button" class="dk-name-btn" disabled={readOnly} onClick={() => { onEditPackage(p.id); }}>
                      <b class="dk-ell">
                        <bdi>{p.name}</bdi>
                      </b>
                    </button>
                  </th>
                  <td class="num">{p.days}</td>
                  <td class={p.sessions === null ? '' : 'num'}>{p.sessions === null ? t('dk.set.open') : p.sessions}</td>
                  <td class="num">{p.max_freeze_days}</td>
                  <td>
                    <Money lang={lang} piastres={p.list_price} />
                  </td>
                  <td>{t(p.active ? 'dk.set.yes' : 'dk.set.no')}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}

function ProductsSection({ products, readOnly, onAddProduct, onEditProduct, onCountProduct }: SettingsViewProps & { products: ProductStock[] }) {
  const { t, lang } = useI18n();
  return (
    <section id="dk-set-products" class="dk-set-card" aria-labelledby="dk-set-products-h">
      <SectionHead id="dk-set-products" title={t('dk.set.prod.title')} action={{ label: t('dk.set.prod.add'), onClick: onAddProduct, disabled: readOnly }} />
      {products.length === 0 ? (
        <p class="sub dk-empty-line">{t('dk.set.prod.empty')}</p>
      ) : (
        <div class="dk-tablebox">
          <table class="dk-table prod" aria-labelledby="dk-set-products-h">
            <thead>
              <tr>
                <th scope="col">{t('dk.set.prod.name')}</th>
                <th scope="col">{t('dk.set.prod.barcode')}</th>
                <th scope="col">{t('dk.set.prod.price')}</th>
                <th scope="col">{t('dk.set.prod.stock')}</th>
                <th scope="col">{t('dk.set.prod.status')}</th>
                <th scope="col" class="act">
                  <span class="sr-only">{t('dk.set.prod.actions')}</span>
                </th>
              </tr>
            </thead>
            <tbody>
              {products.map((p) => (
                <tr key={p.id} class={p.active ? '' : 'dk-quiet'}>
                  <th scope="row">
                    <b class="dk-ell"><bdi>{p.name}</bdi></b>
                  </th>
                  <td>
                    <span class="num" dir="ltr">
                      {p.barcode ?? '—'}
                    </span>
                  </td>
                  <td>
                    <Money lang={lang} piastres={p.price} />
                  </td>
                  <td class={p.low || p.stock < 0 ? 'dk-d-short' : ''}>
                    {p.stock < 0 ? <span>{t('dk.sale.stock.short', { n: -p.stock })}</span> : <span class="num">{p.stock}</span>}
                    {p.low && p.stock >= 0 ? <span class="sr-only"> {t('dk.set.prod.low')}</span> : null}
                  </td>
                  <td>{t(p.active ? 'dk.set.prod.on' : 'dk.set.prod.off')}</td>
                  <td class="act">
                    <span class="dk-row-btns">
                      <button type="button" class="btn sm" disabled={readOnly} aria-label={t('dk.set.prod.editFor', { name: p.name })} onClick={() => { onEditProduct(p.id); }}>
                        {t('dk.set.prod.editRow')}
                      </button>
                      <button type="button" class="btn sm" disabled={readOnly} aria-label={t('dk.set.prod.countFor', { name: p.name })} onClick={() => { onCountProduct(p.id); }}>
                        {t('dk.set.prod.count')}
                      </button>
                    </span>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}

function StaffSection({ staff, readOnly, onAddStaff, onEditStaff, onChangePin }: SettingsViewProps & { staff: StaffRow[] }) {
  const { t } = useI18n();
  return (
    <section id="dk-set-staff" class="dk-set-card" data-guide-target="staff" aria-labelledby="dk-set-staff-h">
      <SectionHead id="dk-set-staff" title={t('dk.set.staff.title')} action={{ label: t('dk.set.staff.add'), onClick: onAddStaff, disabled: readOnly }} />
      <ul class="dk-staff-grid">
        {staff.map((s) => {
          const owner = s.role === 'owner';
          return (
            <li key={s.id} class={`dk-staff-card${s.active ? '' : ' off'}`}>
              <div class="dk-staff-head">
                <span class="dk-av" aria-hidden="true">
                  {initialOf(s.name)}
                </span>
                <div class="dk-staff-who">
                  <button type="button" class="dk-name-btn" disabled={readOnly} onClick={() => { onEditStaff(s.id); }}>
                    <b class="dk-ell">
                      <bdi>{s.name}</bdi>
                    </b>
                  </button>
                  <span class="cap">
                    {t(owner ? 'dk.set.role.owner' : 'dk.set.role.staff')}
                    {s.active ? '' : ` · ${t('dk.set.staff.inactive')}`}
                  </span>
                </div>
                <button type="button" class="btn sm" disabled={readOnly} aria-label={t('dk.set.staff.changePinFor', { name: s.name })} onClick={() => { onChangePin(s.id); }}>
                  {t('dk.set.staff.changePin')}
                </button>
              </div>
              <ul class="dk-perms">
                {owner ? (
                  <li class="dk-perm ok">{t('dk.set.staff.allPerms')}</li>
                ) : (
                  PERMISSIONS.map((p) => {
                    const granted = s.permissions.includes(p);
                    return (
                      <li key={p} class={`dk-perm ${granted ? 'ok' : 'off'}`}>
                        <span class="sr-only">{t(granted ? 'dk.set.perm.yes' : 'dk.set.perm.no')}: </span>
                        {t(PERM_TEXT[p].label)}
                      </li>
                    );
                  })
                )}
              </ul>
            </li>
          );
        })}
      </ul>
    </section>
  );
}

function DiscountSection({ discount, readOnly, onDiscount, onSaveDiscount }: SettingsViewProps) {
  const { t } = useI18n();
  const field = (id: DiscountField, label: MessageKey, hint: MessageKey, extra: { inputMode?: 'numeric' | 'decimal'; list?: string; dir: 'ltr' }) => {
    const err = discount.errors[id];
    const hintId = `dk-set-${id}-hint`;
    return (
      <div class="dk-set-field">
        <label for={`dk-set-${id}`}>{t(label)}</label>
        <input
          id={`dk-set-${id}`}
          type="text"
          class={`in${err === undefined ? '' : ' bad'}`}
          dir={extra.dir}
          {...(extra.inputMode === undefined ? {} : { inputMode: extra.inputMode })}
          {...(extra.list === undefined ? {} : { list: extra.list })}
          autoComplete="off"
          disabled={readOnly}
          value={discount[id]}
          aria-invalid={err !== undefined}
          aria-describedby={err === undefined ? hintId : `${hintId} dk-set-${id}-err`}
          onInput={(e) => { onDiscount(id, e.currentTarget.value); }}
        />
        <span id={hintId} class="cap">
          {t(hint)}
        </span>
        {err === undefined ? null : (
          <p id={`dk-set-${id}-err`} class="errt">
            {t(err)}
          </p>
        )}
      </div>
    );
  };
  return (
    <section id="dk-set-discount" class="dk-set-card" aria-labelledby="dk-set-discount-h">
      <SectionHead id="dk-set-discount" title={t('dk.set.disc.title')} />
      <form
        class="dk-set-grid"
        noValidate
        onSubmit={(event) => {
          event.preventDefault();
          onSaveDiscount();
        }}
      >
        {field('limit', 'dk.set.disc.max', 'dk.set.disc.maxHint', { inputMode: 'numeric', dir: 'ltr' })}
        {field('cash', 'dk.set.disc.cash', 'dk.set.disc.cashHint', { inputMode: 'decimal', dir: 'ltr' })}
        {field('tz', 'dk.set.disc.tz', 'dk.set.disc.tzHint', { list: 'dk-set-zones', dir: 'ltr' })}
        <datalist id="dk-set-zones">
          {TIME_ZONES.map((zone) => (
            <option key={zone} value={zone} />
          ))}
        </datalist>
        <div class="dk-set-save">
          <button type="submit" class="btn pri" disabled={readOnly || !discount.dirty || discount.busy}>
            {t('dk.set.save')}
          </button>
        </div>
      </form>
    </section>
  );
}

function ReceiptSection({ receipt, readOnly, onReceipt, onSaveReceipt }: SettingsViewProps) {
  const { t } = useI18n();
  return (
    <section id="dk-set-receipt" class="dk-set-card" aria-labelledby="dk-set-receipt-h">
      <SectionHead id="dk-set-receipt" title={t('dk.set.rcp.title')} />
      <form
        class="stack-sm"
        noValidate
        onSubmit={(event) => {
          event.preventDefault();
          onSaveReceipt();
        }}
      >
        <div class="dk-set-field">
          <label for="dk-set-header">{t('dk.set.rcp.header')}</label>
          <textarea id="dk-set-header" class={`in names${receipt.error === null ? '' : ' bad'}`} dir="auto" disabled={readOnly} value={receipt.header} aria-invalid={receipt.error !== null} aria-describedby={receipt.error === null ? 'dk-set-header-hint' : 'dk-set-header-hint dk-set-header-err'} onInput={(e) => { onReceipt(e.currentTarget.value); }} />
          <span id="dk-set-header-hint" class="cap">
            {t('dk.set.rcp.hint')}
          </span>
          {receipt.error === null ? null : (
            <p id="dk-set-header-err" class="errt">
              {t(receipt.error)}
            </p>
          )}
        </div>
        <div class="dk-set-save">
          <button type="submit" class="btn pri" disabled={readOnly || !receipt.dirty || receipt.busy}>
            {t('dk.set.save')}
          </button>
        </div>
      </form>
    </section>
  );
}

/** An 80-character member name: the longest a name can be inside a message (only the length counter uses it). */
const SAMPLE_NAME = { en: 'Mohamed Abdelrahman '.repeat(4).trim(), ar: 'محمد عبد الرحمن '.repeat(5).trim() } as const;
/** The one realistic name the preview shows. */
export const PREVIEW_NAME = { en: 'Mohamed Abdelrahman', ar: 'محمد عبد الرحمن' } as const;
const LIST_LABEL: Record<FollowupList, MessageKey> = { expiring: 'dk.fu.list.expiring', expired: 'dk.fu.list.expired', debt: 'dk.fu.list.debt', inactive: 'dk.fu.list.inactive' };

function without(map: Partial<Record<FollowupList, string>>, key: FollowupList): Partial<Record<FollowupList, string>> {
  return Object.fromEntries(Object.entries(map).filter(([k]) => k !== key));
}

function WhatsappSection({ whatsapp, readOnly, onWhatsapp, onResetWhatsapp, onSaveWhatsapp }: SettingsViewProps) {
  const { t, lang } = useI18n();
  const sample = { name: PREVIEW_NAME[lang], package: t('dk.set.wa.pkg'), end_date: longDay(lang, '2026-12-20'), amount: formatMoney(lang, 35_000) };
  const worst = { ...sample, name: SAMPLE_NAME[lang] };
  // The caret of each template as the person left it, and the text from just before the last chip.
  const carets = useRef<Partial<Record<FollowupList, { start: number; end: number }>>>({});
  const chipping = useRef(false);
  const [undo, setUndo] = useState<Partial<Record<FollowupList, string>>>({});
  const boxOf = (list: FollowupList): HTMLTextAreaElement | null => {
    const el = document.getElementById(`dk-set-wa-${list}`);
    return el instanceof HTMLTextAreaElement ? el : null;
  };
  const remember = (list: FollowupList, box: HTMLTextAreaElement): void => {
    carets.current[list] = { start: box.selectionStart, end: box.selectionEnd };
  };
  const insert = (list: FollowupList, token: string): void => {
    const box = boxOf(list);
    const value = whatsapp.values[list];
    const { start, end } = insertRange(value, carets.current[list] ?? null);
    let native = false;
    if (box !== null) {
      // execCommand keeps the browser's own undo (Ctrl+Z) working; it fires `input`, which updates the state.
      chipping.current = true;
      try {
        box.focus();
        box.setSelectionRange(start, end);
        // eslint-disable-next-line @typescript-eslint/no-deprecated -- the only way to insert text that keeps the browser's undo
        native = typeof document.execCommand === 'function' && document.execCommand('insertText', false, token);
      } catch {
        native = false;
      } finally {
        chipping.current = false;
      }
    }
    if (!native) {
      onWhatsapp(list, `${value.slice(0, start)}${token}${value.slice(end)}`);
      setTimeout(() => {
        box?.focus();
        box?.setSelectionRange(start + token.length, start + token.length);
        if (box !== null) remember(list, box);
      }, 0);
    } else if (box !== null) {
      remember(list, box);
    }
    setUndo((old) => ({ ...old, [list]: value }));
  };
  const undoChip = (list: FollowupList): void => {
    const before = undo[list];
    if (before === undefined) return;
    onWhatsapp(list, before);
    setUndo((old) => without(old, list));
    const box = boxOf(list);
    setTimeout(() => {
      box?.focus();
      box?.setSelectionRange(before.length, before.length);
      if (box !== null) remember(list, box);
    }, 0);
  };
  return (
    <section id="dk-set-whatsapp" class="dk-set-card" aria-labelledby="dk-set-whatsapp-h">
      <SectionHead id="dk-set-whatsapp" title={t('dk.set.wa.title')} />
      <p class="cap">{t('dk.set.wa.hint')}</p>
      <form
        class="stack-sm"
        noValidate
        onSubmit={(event) => {
          event.preventDefault();
          onSaveWhatsapp();
        }}
      >
        {FOLLOWUP_LISTS.map((list) => {
          const value = whatsapp.values[list];
          const err = whatsapp.errors[list];
          const cut = waText(renderTemplate(value, sample));
          const longest = waText(renderTemplate(value, worst));
          const budget = budgetOf(longest.message);
          return (
            <div key={list} class="dk-set-field dk-wa">
              <label for={`dk-set-wa-${list}`}>{t(LIST_LABEL[list])}</label>
              <div class="dk-wa-chips" role="group" aria-label={t('dk.set.wa.title')}>
                {PLACEHOLDERS.map((name) => (
                  <button key={name} type="button" class="btn sm" disabled={readOnly} aria-label={t('dk.set.wa.insert', { field: `{${name}}` })} onClick={() => { insert(list, `{${name}}`); }}>
                    <bdi dir="ltr">{`{${name}}`}</bdi>
                  </button>
                ))}
                <button type="button" class="btn sm" disabled={readOnly || undo[list] === undefined} onClick={() => { undoChip(list); }}>
                  {t('dk.set.wa.undo')}
                </button>
              </div>
              <textarea
                id={`dk-set-wa-${list}`}
                class={`in names${err === undefined ? '' : ' bad'}`}
                dir="auto"
                rows={3}
                disabled={readOnly}
                value={value}
                aria-invalid={err !== undefined}
                aria-describedby={`dk-set-wa-${list}-count${err === undefined ? '' : ` dk-set-wa-${list}-err`}`}
                onInput={(e) => {
                  remember(list, e.currentTarget);
                  if (!chipping.current) {
                    setUndo((old) => (old[list] === undefined ? old : without(old, list)));
                  }
                  onWhatsapp(list, e.currentTarget.value);
                }}
                onSelect={(e) => { remember(list, e.currentTarget); }}
                onKeyUp={(e) => { remember(list, e.currentTarget); }}
                onClick={(e) => { remember(list, e.currentTarget); }}
              />
              <span id={`dk-set-wa-${list}-count`} class="cap">
                {t('dk.set.wa.count', { n: codePoints(value) })} · {t('dk.set.wa.budget', { used: budget.used, max: budget.max })}
              </span>
              {err === undefined ? null : (
                <p id={`dk-set-wa-${list}-err`} class="errt" role="alert">
                  {t(err)}
                </p>
              )}
              <div class="dk-wa-preview">
                <span class="cap">{t('dk.set.wa.preview')}</span>
                <p class="dk-wa-bubble" dir="auto" data-testid={`dk-wa-preview-${list}`}>
                  {cut.message}
                </p>
                {longest.shortened ? (
                  <p class="cap" role="status">
                    {t('dk.set.wa.shortened')}
                  </p>
                ) : null}
              </div>
              <div>
                <button type="button" class="btn sm" disabled={readOnly || value === DEFAULT_TEMPLATES[lang][list]} onClick={() => { onResetWhatsapp(list); }}>
                  {t('dk.set.wa.reset')}
                </button>
              </div>
            </div>
          );
        })}
        <div class="dk-set-save">
          <button type="submit" class="btn pri" disabled={readOnly || !whatsapp.dirty || whatsapp.busy || Object.keys(whatsapp.errors).length > 0}>
            {t('dk.set.save')}
          </button>
        </div>
      </form>
    </section>
  );
}

function AppearanceSection({ reduceEffects, onReduce }: SettingsViewProps) {
  const { t } = useI18n();
  return (
    <section id="dk-set-appearance" class="dk-set-card" aria-labelledby="dk-set-appearance-h">
      <SectionHead id="dk-set-appearance" title={t('dk.set.app.title')} />
      <label class="chk">
        <input type="checkbox" checked={reduceEffects} onChange={(e) => { onReduce(e.currentTarget.checked); }} />
        <span>
          <b>{t('dk.set.app.reduce')}</b>
          <span class="cap">{t('dk.set.app.reduceHint')}</span>
        </span>
      </label>
    </section>
  );
}

/** Settings, Check-in QR: gives the desk the gym's door code (typed, or made new) so the check-in screen can show the QR. */
function DoorSection({ door, readOnly, onDoorHave, onDoorText, onDoorSave, onDoorCancel, onDoorMake }: SettingsViewProps & { door: DoorForm }) {
  const { t } = useI18n();
  return (
    <section id="dk-set-door" class="dk-set-card" aria-labelledby="dk-set-door-h">
      <SectionHead id="dk-set-door" title={t('dk.set.door.title')} />
      <p class="sub">{t('dk.set.door.intro')}</p>
      <p class="dk-door-state" role="status">
        <b>{t(door.saved ? 'dk.set.door.has' : 'dk.set.door.hasNot')}</b>
      </p>
      {door.typing ? (
        <form
          class="dk-set-grid"
          noValidate
          onSubmit={(event) => {
            event.preventDefault();
            onDoorSave?.();
          }}
        >
          <div class="dk-set-field">
            <label for="dk-set-door-code">{t('dk.set.door.code.label')}</label>
            <input
              id="dk-set-door-code"
              class={`in${door.error === null ? '' : ' bad'}`}
              dir="ltr"
              autoComplete="off"
              spellcheck={false}
              maxLength={64}
              disabled={readOnly}
              value={door.text}
              aria-invalid={door.error !== null}
              aria-describedby={door.error === null ? 'dk-set-door-code-hint' : 'dk-set-door-code-hint dk-set-door-code-err'}
              onInput={(e) => { onDoorText?.(e.currentTarget.value); }}
            />
            <span id="dk-set-door-code-hint" class="cap">
              {t('dk.set.door.code.hint')}
            </span>
            {door.error === null ? null : (
              <p id="dk-set-door-code-err" class="errt" role="alert">
                {t(door.error)}
              </p>
            )}
          </div>
          <div class="dk-set-save">
            <button type="button" class="btn" onClick={() => { onDoorCancel?.(); }}>
              {t('dk.cancel')}
            </button>
            <button type="submit" class="btn pri" disabled={readOnly || door.busy || door.text.trim() === ''}>
              {t('dk.set.door.code.save')}
            </button>
          </div>
        </form>
      ) : (
        <div class="dk-set-save">
          <button type="button" class="btn" disabled={readOnly || door.busy} onClick={() => { onDoorHave?.(); }}>
            {t('dk.set.door.have')}
          </button>
          <button type="button" class="btn pri" disabled={readOnly || door.busy} onClick={() => { onDoorMake?.(); }}>
            {t('dk.set.door.make')}
          </button>
        </div>
      )}
      {door.typing || door.error === null ? null : (
        <p class="errt" role="alert">
          {t(door.error)}
        </p>
      )}
    </section>
  );
}

function updateStateText(snapshot: UpdateSnapshot, t: ReturnType<typeof useI18n>['t']): { text: string; bad: boolean } {
  const status = snapshot.status;
  if (status === null) return { text: t('dk.update.state.checking'), bad: false };
  if (!status.set_up) return { text: t('dk.update.state.notSetUp'), bad: false };
  if (snapshot.checking || status.phase === 'checking') return { text: t('dk.update.state.checking'), bad: false };
  if (status.phase === 'downloading') return { text: t('dk.update.state.downloading', { version: status.available?.version ?? '', percent: String(status.percent) }), bad: false };
  if (snapshot.ready !== null) return { text: t('dk.update.state.ready', { version: snapshot.ready.version }), bad: false };
  if (status.paused) return { text: t('dk.update.state.paused'), bad: false };
  if (snapshot.checkError !== null || status.error === 'check') return { text: t('dk.update.state.checkFailed'), bad: true };
  if (status.error === 'signature') return { text: t('dk.update.state.signature'), bad: true };
  if (status.error === 'download') return { text: t('dk.update.state.downloadFailed'), bad: true };
  if (status.available !== null) return { text: t('dk.update.state.available', { version: status.available.version }), bad: false };
  return { text: t('dk.update.state.none'), bad: false };
}

/** Settings, Updates: this desk's version, the last check, what the update is doing, "Check now" (owner), "paused by Azm". */
function UpdatesSection({ snapshot, isOwner, onCheck }: { readonly snapshot: UpdateSnapshot; readonly isOwner: boolean; readonly onCheck: () => void }) {
  const i18n = useI18n();
  const { t, lang } = i18n;
  const status = snapshot.status;
  const state = updateStateText(snapshot, t);
  const working = snapshot.checking || status?.phase === 'checking' || status?.phase === 'downloading';
  return (
    <section id="dk-set-updates" class="dk-set-card" aria-labelledby="dk-set-updates-h">
      <SectionHead id="dk-set-updates" title={t('dk.update.set.title')} />
      <dl class="dk-update-facts">
        <div>
          <dt>{t('dk.update.set.version')}</dt>
          <dd class="num" dir="ltr" data-testid="dk-update-version">
            {status?.version ?? '-'}
          </dd>
        </div>
        <div>
          <dt>{t('dk.update.set.last')}</dt>
          <dd data-testid="dk-update-last">{status?.last_check_at === null || status === null ? t('dk.update.set.never') : formatWhen(lang, status.last_check_at)}</dd>
        </div>
        <div>
          <dt>{t('dk.update.set.state')}</dt>
          <dd>
            <span class={state.bad ? 'errt' : ''} role="status" data-testid="dk-update-state">
              {state.text}
            </span>
          </dd>
        </div>
      </dl>
      <button type="button" class="btn sm self-start" disabled={!isOwner || working || status?.set_up === false} aria-describedby={isOwner ? undefined : 'dk-update-owner'} data-testid="dk-update-check" onClick={onCheck}>
        {t('dk.update.set.check')}
      </button>
      {isOwner ? null : (
        <p id="dk-update-owner" class="cap">
          {t('dk.update.set.ownerOnly')}
        </p>
      )}
    </section>
  );
}
