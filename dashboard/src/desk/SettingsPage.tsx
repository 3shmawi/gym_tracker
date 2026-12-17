import { useEffect, useState } from 'preact/hooks';
import { useI18n, type MessageKey } from '../i18n';
import { FOLLOWUP_LISTS, type FollowupList } from '../desksync/followup';
import { codePoints, DEFAULT_TEMPLATES, hasBadControl, MAX_TEMPLATE_CODEPOINTS, MAX_TEMPLATE_LINES, templateFor } from '../desksync/whatsapp';
import type { Actor } from '../desksync/ctx';
import { DeskError } from '../desksync/errors';
import { listPackages, savePackage } from '../desksync/packages';
import { addProduct, adjustStock, editProduct, listProducts } from '../desksync/products';
import { createDoorCode, loadDoorCode, saveDoorCode } from '../desksync/doorCode';
import { loadSettings, saveSettings } from '../desksync/settings';
import { normalizePin } from '../desksync/pin';
import { listAllStaff, saveStaff, setStaffPin } from '../desksync/staffAdmin';
import { toLatinDigits } from '../desksync/text';
import { useActionDialog } from './ActionDialog';
import { errorField, errorKey, pinErrorKey } from './errorText';
import { moneyText, parseMoney } from './format';
import { useLoad } from './hooks';
import { EMPTY_PACKAGE, PackageFormView, type PackageField, type PackageValues } from './PackageFormView';
import type { PageEnv } from './pageEnv';
import { EMPTY_PRODUCT, ProductFormView, type ProductField, type ProductValues } from './ProductFormView';
import { useUpdateSnapshot } from './updateUi';
import { setReduceEffects, useReduceEffects } from './prefs';
import { SettingsView, type DiscountField, type SettingsSection } from './SettingsView';
import { can } from '../desksync/staff';
import { EMPTY_STAFF, StaffFormView, StaffPinView, type StaffField, type StaffValues } from './StaffFormView';

type Dialog =
  | { kind: 'package'; id: string | null; initial: PackageValues }
  | { kind: 'product'; id: string | null; initial: ProductValues }
  | { kind: 'staff'; id: string | null; ownerRow: boolean; initial: StaffValues }
  | { kind: 'pin'; id: string; name: string; ownerRow: boolean; afterSave: boolean };

const PACKAGE_FIELD: Record<string, PackageField> = { name: 'name', days: 'days', sessions: 'sessions', max_freeze_days: 'freeze', list_price: 'price' };
const PRODUCT_FIELD: Record<string, ProductField> = { name: 'name', barcode: 'barcode', price: 'price', cost: 'cost', low_stock_level: 'low' };
const DISCOUNT_FIELD: Record<string, DiscountField> = { discount_limit_pct: 'limit', cash_diff_alert: 'cash', time_zone: 'tz' };

/** A whole number typed in the form: its value, `empty`, or `bad`. */
function whole(text: string): number | 'empty' | 'bad' {
  const typed = toLatinDigits(text.trim());
  if (typed === '') return 'empty';
  return /^\d{1,7}$/.test(typed) ? Number(typed) : 'bad';
}

/** Another dialog (the owner PIN) is on top of this one: Esc belongs to it. */
const covered = (): boolean => document.querySelectorAll('[role="dialog"]').length > 1;

/** Wires board 11: reads packages, staff and settings; every save goes through the owner. */
export function SettingsPage({ env }: { readonly env: PageEnv }) {
  const { t, lang } = useI18n();
  const { ctx, staff, readOnly, deps } = env;
  const signedInOwner = staff.role === 'owner';
  const [active, setActive] = useState<SettingsSection>('packages');
  const [dialog, setDialog] = useState<Dialog | null>(null);
  const [busy, setBusy] = useState(false);
  const [pkgErrors, setPkgErrors] = useState<Partial<Record<PackageField, MessageKey>>>({});
  const [prodErrors, setProdErrors] = useState<Partial<Record<ProductField, MessageKey>>>({});
  const { ask: askCount, dialog: countDialog } = useActionDialog();
  const [staffErrors, setStaffErrors] = useState<Partial<Record<StaffField, MessageKey>>>({});
  const [general, setGeneral] = useState<MessageKey | null>(null);
  const [note, setNote] = useState<MessageKey | null>(null);
  // null: the person has not typed in the field, so it shows what is saved.
  const [limitText, setLimitText] = useState<string | null>(null);
  const [cashText, setCashText] = useState<string | null>(null);
  const [tzText, setTzText] = useState<string | null>(null);
  const [headerText, setHeaderText] = useState<string | null>(null);
  const [discErrors, setDiscErrors] = useState<Partial<Record<DiscountField, MessageKey>>>({});
  const [headerError, setHeaderError] = useState<MessageKey | null>(null);
  const [waDraft, setWaDraft] = useState<Partial<Record<FollowupList, string>>>({});
  const [saving, setSaving] = useState<'discount' | 'receipt' | 'whatsapp' | null>(null);
  const [doorTyping, setDoorTyping] = useState(false);
  const [doorText, setDoorText] = useState('');
  const [doorError, setDoorError] = useState<MessageKey | null>(null);
  const [doorBusy, setDoorBusy] = useState(false);
  const reduce = useReduceEffects();
  const updateSnap = useUpdateSnapshot(deps.updates);
  useEffect(() => {
    void deps.updates.refresh();
  }, [deps.updates]);

  const { state, retry } = useLoad(async () => ({
    packages: await listPackages(ctx.store, { includeInactive: true }),
    products: await listProducts(ctx.store),
    staff: await listAllStaff(ctx.store),
    settings: await loadSettings(ctx.store),
    doorSaved: (await loadDoorCode(ctx.store)) !== null,
  }), [ctx.store, env.refresh]);

  const open = (next: Dialog): void => {
    setPkgErrors({});
    setProdErrors({});
    setStaffErrors({});
    setGeneral(null);
    setNote(null);
    setBusy(false);
    setDialog(next);
  };
  const close = (): void => {
    setDialog(null);
  };
  const cancel = (): void => {
    if (!covered()) close();
  };

  /** The owner signed in saves directly; staff gets the owner's PIN once for this save. */
  const settingsActor = async (): Promise<Actor | null> => {
    if (signedInOwner) return { staff };
    return (await env.requestOwner({ code: 'settings', label: t('dk.owner.action.settings') })) ? { staff, ownerApproved: true } : null;
  };

  const data = state.kind === 'ready' ? state.data : null;
  const settings = data?.settings;

  // ---- packages ----
  const editPackage = (id: string): void => {
    const p = data?.packages.find((x) => x.id === id);
    if (p === undefined) return;
    open({ kind: 'package', id, initial: { name: p.name, days: String(p.days), sessions: p.sessions === null ? '' : String(p.sessions), freeze: String(p.max_freeze_days), price: moneyText(p.list_price), private: p.private, active: p.active } });
  };

  const submitPackage = (values: PackageValues): void => {
    if (dialog?.kind !== 'package') return;
    const id = dialog.id;
    const errors: Partial<Record<PackageField, MessageKey>> = {};
    const days = whole(values.days);
    const sessions = whole(values.sessions);
    const freeze = whole(values.freeze);
    const price = values.price.trim() === '' ? 'empty' : parseMoney(values.price);
    if (days === 'empty') errors.days = 'dk.err.required';
    else if (days === 'bad') errors.days = 'dk.err.invalid';
    if (sessions === 'bad') errors.sessions = 'dk.err.invalid';
    if (freeze === 'empty') errors.freeze = 'dk.err.required';
    else if (freeze === 'bad') errors.freeze = 'dk.err.invalid';
    if (price === 'empty') errors.price = 'dk.err.required';
    else if (price === null) errors.price = 'dk.sub.err.money';
    setPkgErrors(errors);
    setGeneral(null);
    if (Object.keys(errors).length > 0 || typeof days !== 'number' || typeof freeze !== 'number' || typeof price !== 'number' || sessions === 'bad') return;
    setBusy(true);
    void (async () => {
      try {
        const actor = await settingsActor();
        if (actor === null) return;
        await savePackage(ctx, actor, {
          ...(id === null ? {} : { id }),
          name: values.name,
          days,
          sessions: sessions === 'empty' ? null : sessions,
          list_price: price,
          max_freeze_days: freeze,
          private: values.private,
          ...(id === null ? {} : { active: values.active }),
        });
        close();
        env.changed();
        env.notify(t('dk.set.pkg.saved'));
      } catch (failure: unknown) {
        const field = PACKAGE_FIELD[errorField(failure) ?? ''];
        if (field === undefined) setGeneral(errorKey(failure));
        else setPkgErrors({ [field]: errorKey(failure) });
      } finally {
        setBusy(false);
      }
    })();
  };

  // ---- products ----
  const editProductRow = (id: string): void => {
    const p = data?.products.find((x) => x.id === id);
    if (p === undefined) return;
    open({ kind: 'product', id, initial: { name: p.name, barcode: p.barcode ?? '', price: moneyText(p.price), cost: p.cost === null ? '' : moneyText(p.cost), low: p.low_stock_level === null ? '' : String(p.low_stock_level), active: p.active } });
  };

  const submitProduct = (values: ProductValues): void => {
    if (dialog?.kind !== 'product') return;
    const id = dialog.id;
    const errors: Partial<Record<ProductField, MessageKey>> = {};
    const price = values.price.trim() === '' ? 'empty' : parseMoney(values.price);
    const cost = values.cost.trim() === '' ? 'empty' : parseMoney(values.cost);
    const low = whole(values.low);
    if (price === 'empty') errors.price = 'dk.err.required';
    else if (price === null) errors.price = 'dk.sub.err.money';
    if (cost === null) errors.cost = 'dk.sub.err.money';
    if (low === 'bad') errors.low = 'dk.err.invalid';
    setProdErrors(errors);
    setGeneral(null);
    if (Object.keys(errors).length > 0 || typeof price !== 'number' || cost === null || low === 'bad') return;
    setBusy(true);
    void (async () => {
      try {
        const actor = await settingsActor();
        if (actor === null) return;
        const input = { name: values.name, barcode: values.barcode, price, cost: cost === 'empty' ? null : cost, low_stock_level: low === 'empty' ? null : low, active: values.active };
        if (id === null) await addProduct(ctx, actor, input);
        else await editProduct(ctx, actor, id, input);
        close();
        env.changed();
        env.notify(t('dk.set.prod.saved'));
      } catch (failure: unknown) {
        const field = PRODUCT_FIELD[errorField(failure) ?? ''];
        if (field === undefined) setGeneral(errorKey(failure));
        else setProdErrors({ [field]: errorKey(failure) });
      } finally {
        setBusy(false);
      }
    })();
  };

  /** The stock count: the `stock` permission itself, or the owner's PIN once. */
  const countProduct = (id: string): void => {
    const p = data?.products.find((x) => x.id === id);
    if (p === undefined) return;
    void (async () => {
      let actor: Actor = { staff };
      if (!can(staff, 'stock')) {
        if (!(await env.requestOwner({ code: 'stock', label: t('dk.owner.action.stock') }))) return;
        actor = { staff, ownerApproved: true };
      }
      let diff = 0;
      const done = await askCount({
        title: t('dk.set.prod.count.title', { name: p.name }),
        body: t('dk.set.prod.count.body', { n: p.stock }),
        numberLabel: t('dk.set.prod.count.label'),
        confirm: t('dk.set.prod.count.confirm'),
        run: async (_reason, number) => {
          const counted = whole(number);
          if (counted === 'empty') throw new DeskError('required', 'counted');
          if (counted === 'bad') throw new DeskError('invalid', 'counted');
          diff = await adjustStock(ctx, actor, p.id, counted);
        },
      });
      if (done) {
        env.changed();
        env.notify(t(diff === 0 ? 'dk.set.prod.count.same' : 'dk.set.prod.count.done'));
      }
    })();
  };

  // ---- staff ----
  const editStaff = (id: string): void => {
    const s = data?.staff.find((x) => x.id === id);
    if (s === undefined) return;
    open({ kind: 'staff', id, ownerRow: s.role === 'owner', initial: { ...EMPTY_STAFF, name: s.name, permissions: s.permissions, active: s.active } });
  };

  const changePin = (id: string): void => {
    const s = data?.staff.find((x) => x.id === id);
    if (s === undefined) return;
    open({ kind: 'pin', id, name: s.name, ownerRow: s.role === 'owner', afterSave: false });
  };

  /** Checks the three PIN fields; the messages never hold a PIN. */
  const pinProblems = (pin: string, repeat: string, ownerPin: string): Partial<Record<'pin' | 'repeat' | 'ownerPin', MessageKey>> => {
    const problems: Partial<Record<'pin' | 'repeat' | 'ownerPin', MessageKey>> = {};
    if (!/^\d{6}$/.test(normalizePin(pin))) problems.pin = 'dk.set.pin.bad';
    else if (normalizePin(repeat) !== normalizePin(pin)) problems.repeat = 'dk.set.pin.mismatch';
    if (ownerPin === '') problems.ownerPin = 'dk.err.required';
    return problems;
  };

  /** The PIN step: Rust checks the owner PIN. A failure keeps the dialog open on its own "Set PIN" step. */
  const setPin = async (id: string, name: string, ownerRow: boolean, afterSave: boolean, pin: string, ownerPin: string): Promise<boolean> => {
    try {
      await setStaffPin(ctx.store, deps.pin, id, pin, ownerPin);
      return true;
    } catch (failure: unknown) {
      const { key, field } = pinErrorKey(failure);
      setDialog({ kind: 'pin', id, name, ownerRow, afterSave });
      setNote(afterSave ? 'dk.set.pin.savedNoPin' : null);
      if (field === null) {
        setGeneral(key);
        setStaffErrors({});
      } else {
        setGeneral(null);
        setStaffErrors({ [field]: key });
      }
      return false;
    }
  };

  const submitStaff = (values: StaffValues): void => {
    if (dialog?.kind !== 'staff') return;
    const { id, ownerRow } = dialog;
    setStaffErrors({});
    setGeneral(null);
    const fresh = id === null;
    if (fresh) {
      const problems = pinProblems(values.pin, values.repeat, values.ownerPin);
      if (Object.keys(problems).length > 0) {
        setStaffErrors(problems);
        return;
      }
    }
    setBusy(true);
    void (async () => {
      try {
        let actor: Actor | null;
        if (fresh) {
          // The owner PIN typed here is the approval: checked now, so staff cannot add a row without it.
          if (signedInOwner) actor = { staff };
          else if (await deps.staff.ownerApprove(values.ownerPin, 'settings')) actor = { staff, ownerApproved: true };
          else {
            setStaffErrors({ ownerPin: 'dk.set.pin.ownerWrong' });
            return;
          }
        } else actor = await settingsActor();
        if (actor === null) return;
        const savedId = await saveStaff(ctx, actor, {
          ...(id === null ? {} : { id }),
          name: values.name,
          ...(ownerRow ? {} : { permissions: values.permissions }),
          ...(id === null || ownerRow ? {} : { active: values.active }),
        });
        env.changed();
        if (fresh && !(await setPin(savedId, values.name.trim(), false, true, values.pin, values.ownerPin))) return;
        close();
        env.notify(t('dk.set.staff.saved'));
      } catch (failure: unknown) {
        const field = errorField(failure);
        if (field === 'name' || field === 'permissions') setStaffErrors({ [field]: errorKey(failure) });
        else setGeneral(errorKey(failure));
      } finally {
        setBusy(false);
      }
    })();
  };

  const submitPin = (values: { pin: string; repeat: string; ownerPin: string }): void => {
    if (dialog?.kind !== 'pin') return;
    const { id, name, ownerRow, afterSave } = dialog;
    const problems = pinProblems(values.pin, values.repeat, values.ownerPin);
    setStaffErrors(problems);
    setGeneral(null);
    if (Object.keys(problems).length > 0) return;
    setBusy(true);
    void (async () => {
      try {
        if (await setPin(id, name, ownerRow, afterSave, values.pin, values.ownerPin)) {
          close();
          env.notify(t('dk.set.pin.done'));
        }
      } finally {
        setBusy(false);
      }
    })();
  };

  // ---- discount, alerts, time zone ----
  const savedLimit = settings === undefined ? '' : String(settings.discount_limit_pct);
  const savedCash = settings === undefined ? '' : moneyText(settings.cash_diff_alert);
  const savedZone = settings?.time_zone ?? '';
  const limit = limitText ?? savedLimit;
  const cash = cashText ?? savedCash;
  const zone = tzText ?? savedZone;
  const discountDirty = toLatinDigits(limit.trim()) !== savedLimit || parseMoney(cash) !== (settings?.cash_diff_alert ?? null) || zone.trim() !== savedZone;

  const fieldFailure = (failure: unknown, map: Record<string, DiscountField>): void => {
    const field = map[errorField(failure) ?? ''];
    if (field === undefined) env.notify(t(errorKey(failure)), { error: true });
    else setDiscErrors({ [field]: errorKey(failure) });
  };

  const saveDiscount = (): void => {
    const errors: Partial<Record<DiscountField, MessageKey>> = {};
    const pct = whole(limit);
    const alert = parseMoney(cash);
    if (pct === 'empty') errors.limit = 'dk.err.required';
    else if (pct === 'bad') errors.limit = 'dk.err.invalid';
    if (cash.trim() === '') errors.cash = 'dk.err.required';
    else if (alert === null) errors.cash = 'dk.sub.err.money';
    if (zone.trim() === '') errors.tz = 'dk.err.required';
    setDiscErrors(errors);
    if (Object.keys(errors).length > 0 || typeof pct !== 'number' || alert === null) return;
    setSaving('discount');
    void (async () => {
      try {
        const actor = await settingsActor();
        if (actor === null) return;
        await saveSettings(ctx, actor, { discount_limit_pct: pct, cash_diff_alert: alert, time_zone: zone.trim() });
        setLimitText(null);
        setCashText(null);
        setTzText(null);
        env.changed();
        env.notify(t('dk.set.saved'));
      } catch (failure: unknown) {
        fieldFailure(failure, DISCOUNT_FIELD);
      } finally {
        setSaving(null);
      }
    })();
  };

  // ---- receipt ----
  const savedHeader = settings?.receipt_header ?? '';
  const header = headerText ?? savedHeader;

  const saveReceipt = (): void => {
    setHeaderError(null);
    setSaving('receipt');
    void (async () => {
      try {
        const actor = await settingsActor();
        if (actor === null) return;
        await saveSettings(ctx, actor, { receipt_header: header });
        setHeaderText(null);
        env.changed();
        env.notify(t('dk.set.saved'));
      } catch (failure: unknown) {
        if (errorField(failure) === 'receipt_header') setHeaderError(errorKey(failure));
        else env.notify(t(errorKey(failure)), { error: true });
      } finally {
        setSaving(null);
      }
    })();
  };

  // ---- WhatsApp messages ----
  const savedTemplates = settings?.wa_templates ?? {};
  const waValues = {} as Record<FollowupList, string>;
  const waErrors: Partial<Record<FollowupList, MessageKey>> = {};
  let waDirty = false;
  for (const list of FOLLOWUP_LISTS) {
    const saved = templateFor(lang, savedTemplates, list).template;
    const value = waDraft[list] ?? saved;
    waValues[list] = value;
    if (value !== saved) waDirty = true;
    if (hasBadControl(value)) waErrors[list] = 'dk.set.wa.err.control';
    else if (codePoints(value) > MAX_TEMPLATE_CODEPOINTS || value.split('\n').length > MAX_TEMPLATE_LINES) waErrors[list] = 'dk.set.wa.err.long';
  }

  const saveWhatsapp = (): void => {
    setSaving('whatsapp');
    void (async () => {
      try {
        const actor = await settingsActor();
        if (actor === null) return;
        const next: Record<string, string> = {};
        for (const [key, value] of Object.entries(savedTemplates)) {
          if (!(FOLLOWUP_LISTS as readonly string[]).includes(key)) next[key] = value;
        }
        for (const list of FOLLOWUP_LISTS) {
          const value = waValues[list];
          if (value.trim() !== '' && value !== DEFAULT_TEMPLATES[lang][list]) next[list] = value;
        }
        await saveSettings(ctx, actor, { wa_templates: next });
        setWaDraft({});
        env.changed();
        env.notify(t('dk.set.saved'));
      } catch (failure: unknown) {
        env.notify(t(errorKey(failure)), { error: true });
      } finally {
        setSaving(null);
      }
    })();
  };

  // ---- check-in QR ----
  const doorApi = { doorCodeCheck: deps.doorCodeCheck, doorCodeRotate: deps.doorCodeRotate };

  const saveDoor = (): void => {
    if (doorBusy) return;
    setDoorError(null);
    setDoorBusy(true);
    void (async () => {
      try {
        const actor = await settingsActor();
        if (actor === null) return;
        await saveDoorCode({ store: ctx.store, api: doorApi, clock: ctx.clock }, actor, doorText);
        setDoorTyping(false);
        setDoorText('');
        env.changed();
        env.notify(t('dk.set.door.saved'));
      } catch (failure: unknown) {
        setDoorError(errorKey(failure));
      } finally {
        setDoorBusy(false);
      }
    })();
  };

  const makeDoor = (): void => {
    if (doorBusy) return;
    setDoorError(null);
    void (async () => {
      const actor = await settingsActor();
      if (actor === null) return;
      const done = await askCount({
        title: t('dk.set.door.confirm.title'),
        body: t('dk.set.door.confirm.body'),
        confirm: t('dk.set.door.confirm.ok'),
        danger: true,
        run: async () => {
          await createDoorCode({ store: ctx.store, api: doorApi, clock: ctx.clock }, actor);
        },
      });
      if (done) {
        setDoorTyping(false);
        setDoorText('');
        env.changed();
        env.notify(t('dk.set.door.made'));
      }
    })();
  };

  const nav = (section: SettingsSection): void => {
    setActive(section);
    const target = document.getElementById(`dk-set-${section}`);
    // (jsdom, used by the unit tests, has no scrollIntoView.)
    if (target !== null && typeof target.scrollIntoView === 'function') target.scrollIntoView({ block: 'start' });
  };

  return (
    <>
      <SettingsView
        state={state.kind === 'ready' ? { kind: 'ready', data: { packages: state.data.packages, products: state.data.products, staff: state.data.staff } } : state}
        active={active}
        readOnly={readOnly}
        discount={{ limit, cash, tz: zone, errors: discErrors, dirty: discountDirty, busy: saving === 'discount' }}
        receipt={{ header, error: headerError, dirty: header !== savedHeader, busy: saving === 'receipt' }}
        whatsapp={{ values: waValues, errors: waErrors, dirty: waDirty, busy: saving === 'whatsapp' }}
        reduceEffects={reduce}
        door={{ saved: data?.doorSaved ?? false, typing: doorTyping, text: doorText, error: doorError, busy: doorBusy }}
        onDoorHave={() => { setDoorError(null); setDoorTyping(true); }}
        onDoorText={(value) => { setDoorError(null); setDoorText(value); }}
        onDoorSave={saveDoor}
        onDoorCancel={() => { setDoorError(null); setDoorText(''); setDoorTyping(false); }}
        onDoorMake={makeDoor}
        updates={{ snapshot: updateSnap, isOwner: signedInOwner, onCheck: () => { void deps.updates.checkAndDownload(); } }}
        onNav={nav}
        onRetry={retry}
        onAddPackage={() => { open({ kind: 'package', id: null, initial: EMPTY_PACKAGE }); }}
        onEditPackage={editPackage}
        onAddProduct={() => { open({ kind: 'product', id: null, initial: EMPTY_PRODUCT }); }}
        onEditProduct={editProductRow}
        onCountProduct={countProduct}
        onAddStaff={() => { open({ kind: 'staff', id: null, ownerRow: false, initial: EMPTY_STAFF }); }}
        onEditStaff={editStaff}
        onChangePin={changePin}
        onDiscount={(field, value) => {
          setDiscErrors({});
          if (field === 'limit') setLimitText(value);
          else if (field === 'cash') setCashText(value);
          else setTzText(value);
        }}
        onSaveDiscount={saveDiscount}
        onReceipt={(value) => {
          setHeaderError(null);
          setHeaderText(value);
        }}
        onSaveReceipt={saveReceipt}
        onWhatsapp={(list, value) => { setWaDraft((old) => ({ ...old, [list]: value })); }}
        onResetWhatsapp={(list) => { setWaDraft((old) => ({ ...old, [list]: DEFAULT_TEMPLATES[lang][list] })); }}
        onSaveWhatsapp={saveWhatsapp}
        onReduce={setReduceEffects}
      />
      {dialog?.kind === 'package' ? <PackageFormView mode={dialog.id === null ? 'new' : 'edit'} initial={dialog.initial} errors={pkgErrors} general={general} busy={busy} onSubmit={submitPackage} onCancel={cancel} /> : null}
      {dialog?.kind === 'product' ? <ProductFormView mode={dialog.id === null ? 'new' : 'edit'} initial={dialog.initial} errors={prodErrors} general={general} busy={busy} onSubmit={submitProduct} onCancel={cancel} /> : null}
      {dialog?.kind === 'staff' ? <StaffFormView mode={dialog.id === null ? 'new' : 'edit'} ownerRow={dialog.ownerRow} signedInOwner={signedInOwner} initial={dialog.initial} errors={staffErrors} general={general} busy={busy} onSubmit={submitStaff} onCancel={cancel} /> : null}
      {dialog?.kind === 'pin' ? <StaffPinView key={`${dialog.id}:${dialog.afterSave ? 'set' : 'change'}`} name={dialog.name} ownerRow={dialog.ownerRow} signedInOwner={signedInOwner} note={note} errors={staffErrors} general={general} busy={busy} onSubmit={submitPin} onCancel={cancel} /> : null}
      {countDialog}
    </>
  );
}
