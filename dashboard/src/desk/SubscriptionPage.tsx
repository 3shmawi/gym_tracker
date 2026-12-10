import { useEffect, useRef, useState } from 'preact/hooks';
import { useI18n, type MessageKey } from '../i18n';
import type { Actor } from '../desksync/ctx';
import { customerOverview } from '../desksync/customers';
import { businessDate } from '../desksync/days';
import { pickForCheckIn } from '../desksync/derive';
import { getPackage, listPackages } from '../desksync/packages';
import { loadSettings } from '../desksync/settings';
import { can } from '../desksync/staff';
import { defaultStartDate, extend, freeze, sellSubscription, unfreeze, voidSubscription } from '../desksync/subscriptions';
import { toLatinDigits } from '../desksync/text';
import { useActionDialog } from './ActionDialog';
import { errorField, errorKey } from './errorText';
import { useLoad } from './hooks';
import type { PageEnv } from './pageEnv';
import { computeSale, defaultPaidText } from './sale';
import { SubscriptionView, type PayMethod, type SellFieldName, type SellFormProps, type SellState } from './SubscriptionView';

const DEFAULT_MAX_FREEZE = 30;

interface SubMeta {
  package_id: string;
  coach_name: string | null;
}

const FIELD_OF: Record<string, SellFieldName> = { startDate: 'start', coachName: 'coach', discount: 'discount', amount: 'paid' };

/** Wires board 5: reads the member, the packages and the settings; sells, freezes, extends and voids. */
export function SubscriptionPage({ env, customerId }: { readonly env: PageEnv; readonly customerId: string }) {
  const { t } = useI18n();
  const { ctx, staff, readOnly } = env;
  // null: the person has not typed in the field, so it shows its default.
  const [packageId, setPackageId] = useState<string | null>(null);
  const [startDate, setStartDate] = useState<string | null>(null);
  const [coach, setCoach] = useState<string | null>(null);
  const [paidText, setPaidText] = useState<string | null>(null);
  const [discountText, setDiscountText] = useState('');
  const [method, setMethod] = useState<PayMethod>('cash');
  const [approved, setApproved] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<MessageKey | null>(null);
  const [fieldErrors, setFieldErrors] = useState<Partial<Record<SellFieldName, MessageKey>>>({});
  const [voidReason, setVoidReason] = useState('');
  const [voidError, setVoidError] = useState<MessageKey | null>(null);
  const running = useRef(false);
  const { ask, dialog } = useActionDialog();

  const { state: loaded, retry } = useLoad(async () => {
    const overview = await customerOverview(ctx, customerId);
    if (overview === null || overview.customer.anonymized_at !== null || overview.customer.archived_at !== null) return null;
    const settings = await loadSettings(ctx.store);
    const today = businessDate(ctx, settings);
    const packages = await listPackages(ctx.store);
    const live = overview.subscriptions.filter((s) => s.view.status !== 'voided');
    const views = live.map((s) => s.view);
    const meta = async (id: string): Promise<SubMeta | undefined> => (await ctx.store.read<SubMeta>('SELECT package_id, coach_name FROM subscriptions WHERE id = ?', [id]))[0];
    const last = live[0];
    const lastMeta = last === undefined ? undefined : await meta(last.id);
    const picked = pickForCheckIn(views);
    const current = live.find((s) => s.view.status === 'frozen') ?? live.find((s) => s.id === picked?.id);
    const currentMeta = current === undefined ? undefined : await meta(current.id);
    const currentPackage = currentMeta === undefined ? null : await getPackage(ctx.store, currentMeta.package_id);
    return {
      overview,
      settings,
      packages,
      renew: live.length > 0,
      defaultPackageId: packages.find((p) => p.id === lastMeta?.package_id)?.id ?? packages[0]?.id ?? '',
      defaultStart: defaultStartDate(views, today),
      defaultCoach: lastMeta?.coach_name ?? '',
      current: current === undefined ? null : { id: current.id, frozen: current.view.status === 'frozen', used: current.view.frozenDaysUsed, max: currentPackage?.max_freeze_days ?? DEFAULT_MAX_FREEZE },
    };
  }, [ctx.store, customerId, env.refresh]);

  const data = loaded.kind === 'ready' ? loaded.data : null;
  const pkg = data === null ? undefined : (data.packages.find((p) => p.id === packageId) ?? data.packages.find((p) => p.id === data.defaultPackageId) ?? data.packages[0]);
  const start = startDate ?? data?.defaultStart ?? '';
  const sale = data === null || pkg === undefined ? null : computeSale(pkg, data.settings.discount_limit_pct, { discountText, paidText, startDate: start });

  const edited = (): void => {
    setError(null);
    setFieldErrors({});
  };

  const lacksDiscountPermission = !can(staff, 'discount_over_limit');

  /** The owner's PIN for a discount above the limit; remembered until the package or discount change. */
  const askDiscount = async (): Promise<boolean> => {
    if (!(await env.requestOwner({ code: 'discount_over_limit', label: t('dk.owner.action.discount'), warning: t('dk.sub.discount.alertNote') }))) return false;
    setApproved(true);
    return true;
  };

  const confirm = async (): Promise<void> => {
    if (data === null || pkg === undefined || sale === null || !sale.valid || sale.quote === null || sale.discount === null || sale.paid === null) return;
    if (running.current || readOnly) return;
    running.current = true;
    setBusy(true);
    edited();
    try {
      let ownerApproved = false;
      if (!can(staff, 'subscribe')) {
        if (!(await env.requestOwner({ code: 'subscribe', label: t('dk.owner.action.subscribe') }))) return;
        ownerApproved = true;
      }
      // One owner PIN covers the whole sale: the owner already approved it above.
      if (sale.quote.overLimit && lacksDiscountPermission && !ownerApproved) {
        if (!approved && !(await askDiscount())) return;
        ownerApproved = true;
      }
      const actor: Actor = ownerApproved ? { staff, ownerApproved } : { staff };
      await sellSubscription(ctx, actor, {
        customerId,
        packageId: pkg.id,
        startDate: start,
        discount: sale.discount,
        coachName: (coach ?? data.defaultCoach).trim() === '' ? null : (coach ?? data.defaultCoach),
        ...(sale.paid > 0 ? { payment: { amount: sale.paid, method } } : {}),
      });
      env.changed();
      env.notify(t('dk.sub.sold', { name: pkg.name }));
      env.openMember(customerId);
    } catch (failure: unknown) {
      const field = FIELD_OF[errorField(failure) ?? ''];
      if (field === undefined) setError(errorKey(failure));
      else setFieldErrors({ [field]: errorKey(failure) });
    } finally {
      running.current = false;
      setBusy(false);
    }
  };

  /** The permission itself, or the owner's PIN once for this action. */
  const actorFor = async (permission: 'subscribe' | 'void', code: string, label: string): Promise<Actor | null> => {
    if (can(staff, permission)) return { staff };
    return (await env.requestOwner({ code, label })) ? { staff, ownerApproved: true } : null;
  };

  const doFreeze = async (): Promise<void> => {
    const cur = data?.current;
    if (cur === null || cur === undefined || readOnly) return;
    let actor = await actorFor('subscribe', 'subscribe', t('dk.owner.action.subscribe'));
    if (actor === null) return;
    if (cur.used >= cur.max && staff.role !== 'owner') {
      if (!(await env.requestOwner({ code: 'freeze_over_limit', label: t('dk.owner.action.freezeOver') }))) return;
      actor = { staff, ownerApproved: true };
    }
    const who = actor;
    const done = await ask({
      title: t('dk.sub.freeze.confirmTitle'),
      body: t('dk.sub.freeze.confirmBody'),
      confirm: t('dk.sub.freeze.confirm'),
      run: async () => {
        await freeze(ctx, who, cur.id);
      },
    });
    if (done) {
      env.changed();
      env.notify(t('dk.sub.frozen'));
    }
  };

  const doUnfreeze = async (): Promise<void> => {
    const cur = data?.current;
    if (cur === null || cur === undefined || readOnly) return;
    const actor = await actorFor('subscribe', 'subscribe', t('dk.owner.action.subscribe'));
    if (actor === null) return;
    const done = await ask({
      title: t('dk.sub.unfreeze.confirmTitle'),
      body: t('dk.sub.unfreeze.confirmBody'),
      confirm: t('dk.sub.unfreeze.confirm'),
      run: async () => {
        await unfreeze(ctx, actor, cur.id);
      },
    });
    if (done) {
      env.changed();
      env.notify(t('dk.sub.unfrozen'));
    }
  };

  const doExtend = async (): Promise<void> => {
    const cur = data?.current;
    if (cur === null || cur === undefined || readOnly) return;
    let actor: Actor = { staff };
    if (staff.role !== 'owner') {
      if (!(await env.requestOwner({ code: 'extend_subscription', label: t('dk.owner.action.extend') }))) return;
      actor = { staff, ownerApproved: true };
    }
    const who = actor;
    let added = 0;
    const done = await ask({
      title: t('dk.sub.extend.title'),
      body: t('dk.sub.extend.body'),
      numberLabel: t('dk.sub.extend.days'),
      reasonLabel: t('dk.sub.extend.reason'),
      confirm: t('dk.sub.extend.confirm'),
      run: async (reason, number) => {
        const typed = toLatinDigits(number.trim());
        added = /^\d{1,6}$/.test(typed) ? Number(typed) : Number.NaN;
        await extend(ctx, who, cur.id, added, reason);
      },
    });
    if (done) {
      env.changed();
      env.notify(t('dk.sub.extended', { n: added }));
    }
  };

  const doVoid = async (): Promise<void> => {
    const cur = data?.current;
    if (cur === null || cur === undefined || readOnly) return;
    if (voidReason.trim() === '') {
      setVoidError('dk.sub.void.reasonRequired');
      return;
    }
    setVoidError(null);
    const actor = await actorFor('void', 'void_subscription', t('dk.owner.action.voidSub'));
    if (actor === null) return;
    const done = await ask({
      title: t('dk.sub.void.confirmTitle'),
      body: t('dk.sub.void.confirmBody'),
      confirm: t('dk.sub.void.confirm'),
      danger: true,
      run: async () => {
        await voidSubscription(ctx, actor, cur.id, voidReason);
      },
    });
    if (done) {
      setVoidReason('');
      env.changed();
      env.notify(t('dk.sub.voided'));
    }
  };

  // Ctrl+Enter confirms from anywhere on the page, Esc goes back; both are off behind a dialog.
  const keys = useRef<{ confirm: () => void; back: () => void }>({ confirm: () => undefined, back: () => undefined });
  keys.current = { confirm: () => { void confirm(); }, back: () => { env.openMember(customerId); } };
  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (document.querySelector('[role="dialog"]') !== null) return;
      if (event.key === 'Enter' && (event.ctrlKey || event.metaKey) && !event.altKey) {
        event.preventDefault();
        keys.current.confirm();
      } else if (event.key === 'Escape' && !event.ctrlKey && !event.metaKey && !event.altKey) {
        const target = event.target instanceof HTMLElement ? event.target : null;
        if (target !== null && /^(INPUT|TEXTAREA)$/.test(target.tagName) && (target as HTMLInputElement).value !== '') return;
        event.preventDefault();
        keys.current.back();
      }
    };
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('keydown', onKey);
    };
  }, []);

  let state: SellState;
  if (loaded.kind === 'loading') state = { kind: 'loading' };
  else if (loaded.kind === 'error') state = { kind: 'error' };
  else if (data === null) state = { kind: 'missing' };
  else if (pkg === undefined || sale === null) state = { kind: 'noPackages', owner: staff.role === 'owner' };
  else {
    const cur = data.current;
    const form: SellFormProps = {
      customer: { name: data.overview.customer.name, barcode: data.overview.customer.barcode },
      renew: data.renew,
      packages: data.packages,
      packageId: pkg.id,
      startDate: start,
      coach: coach ?? data.defaultCoach,
      discountText,
      method,
      paidText: paidText ?? defaultPaidText(sale.due),
      sale,
      pkg,
      limitPct: data.settings.discount_limit_pct,
      canApproveDiscount: !lacksDiscountPermission,
      approved,
      fieldErrors,
      error,
      busy,
      readOnly,
      current: cur === null ? null : { frozen: cur.frozen, used: cur.used, max: cur.max, freezeNeedsOwner: cur.used >= cur.max && staff.role !== 'owner' },
      voidReason,
      voidError,
      onPackage: (id) => {
        edited();
        setApproved(false);
        setPackageId(id);
      },
      onStart: (value) => {
        edited();
        setStartDate(value);
      },
      onCoach: (value) => {
        edited();
        setCoach(value);
      },
      onDiscount: (value) => {
        edited();
        setApproved(false);
        setDiscountText(value);
      },
      onMethod: setMethod,
      onPaid: (value) => {
        edited();
        setPaidText(value);
      },
      onConfirm: () => {
        void confirm();
      },
      onOwnerPin: () => {
        void askDiscount();
      },
      onFreeze: () => {
        void doFreeze();
      },
      onUnfreeze: () => {
        void doUnfreeze();
      },
      onExtend: () => {
        void doExtend();
      },
      onVoidReason: (value) => {
        setVoidError(null);
        setVoidReason(value);
      },
      onVoid: () => {
        void doVoid();
      },
    };
    state = { kind: 'ready', form };
  }

  return (
    <>
      <SubscriptionView
        state={state}
        onBack={() => {
          env.openMember(customerId);
        }}
        onRetry={retry}
        onAddPackage={() => {
          env.openSettings();
        }}
      />
      {dialog}
    </>
  );
}
