import { useEffect, useLayoutEffect, useRef, useState } from 'preact/hooks';
import { useI18n, type MessageKey } from '../i18n';
import { num } from '../progress/weeks';
import { Dialog } from '../ui/Dialog';
import { Icon } from '../ui/icons';
import { ConfirmDialog } from '../ui/PlanDialogs';
import { FOODS_MAX, MACRO_MAX, MEALS_MAX, NAME_MAX, newId, optionKcal, OPTIONS_MAX, shownText, sumHint, textBad, type Meal, type MealOption } from './meals';
import { parseGrams, shownKcal } from './nutrition';
import { hintText } from './nutritionText';
import { FieldError } from './TargetsFields';

// The meals of a plan or a template: a table, and one dialog per meal. Everything changes a draft only; the page
// saves it. Plain text only; buttons, no drag and drop.

/** `list` with the items at `from` and `to` swapped. */
function swapped<T>(list: readonly T[], from: number, to: number): T[] {
  const out = [...list];
  const a = out[from];
  const b = out[to];
  if (a === undefined || b === undefined) return out;
  out[from] = b;
  out[to] = a;
  return out;
}

/** Focuses the first of `keys` (`data-focus`) that is there and enabled, after the next render. */
function useFocusAfter() {
  const box = useRef<HTMLDivElement>(null);
  const pending = useRef<readonly string[]>([]);
  useLayoutEffect(() => {
    for (const key of pending.current) {
      const el = box.current?.querySelector<HTMLButtonElement>(`[data-focus="${key}"]`);
      if (el && !el.disabled) {
        el.focus();
        break;
      }
    }
    pending.current = [];
  });
  return { box, focus: (...keys: string[]) => { pending.current = keys; } };
}

interface OptionDraft {
  /** As it was: keys this page doesn't know stay. */
  readonly base: MealOption | null;
  readonly id: string;
  readonly name: string;
  readonly foods: string;
  readonly protein: string;
  readonly carbs: string;
  readonly fat: string;
}

const MACROS = [
  ['protein', 'protein_g', 'nutrition.protein'],
  ['carbs', 'carbs_g', 'nutrition.carbs'],
  ['fat', 'fat_g', 'nutrition.fat'],
] as const;

const emptyOption = (taken: readonly string[]): OptionDraft => ({ base: null, id: newId(taken), name: '', foods: '', protein: '', carbs: '', fat: '' });

const draftOf = (o: MealOption): OptionDraft => ({
  base: o,
  id: o.id,
  name: shownText(o.name),
  foods: shownText(o.foods ?? ''),
  protein: o.protein_g === undefined ? '' : String(o.protein_g),
  carbs: o.carbs_g === undefined ? '' : String(o.carbs_g),
  fat: o.fat_g === undefined ? '' : String(o.fat_g),
});

function optionOf(d: OptionDraft): MealOption {
  const rest = Object.fromEntries(Object.entries(d.base ?? {}).filter(([key]) => !['id', 'name', 'foods', 'protein_g', 'carbs_g', 'fat_g'].includes(key)));
  const foods = d.foods.replace(/\r\n?/g, '\n').trim();
  const macros = d.protein.trim() === '' ? {} : { protein_g: parseGrams(d.protein) ?? 0, carbs_g: parseGrams(d.carbs) ?? 0, fat_g: parseGrams(d.fat) ?? 0 };
  return { ...rest, id: d.id, name: d.name.trim(), ...(foods === '' ? {} : { foods }), ...macros };
}

/** Field → message: "name" is the meal's; "<option id>.name|foods|macros" an option's. */
function problemsOf(name: string, options: readonly OptionDraft[]): ReadonlyMap<string, MessageKey> {
  const out = new Map<string, MessageKey>();
  if (textBad(name.trim(), NAME_MAX, false)) out.set('name', 'nutrition.meal.errName');
  for (const o of options) {
    if (textBad(o.name.trim(), NAME_MAX, false)) out.set(`${o.id}.name`, 'nutrition.meal.errName');
    const foods = o.foods.replace(/\r\n?/g, '\n').trim();
    if (foods !== '' && textBad(foods, FOODS_MAX, true)) out.set(`${o.id}.foods`, 'nutrition.meal.errFoods');
    const given = MACROS.filter(([key]) => o[key].trim() !== '');
    if (given.length === 0) continue;
    const bad = MACROS.some(([key, stored]) => {
      const value = parseGrams(o[key]);
      return value === null || value > MACRO_MAX[stored];
    });
    if (bad) out.set(`${o.id}.macros`, 'nutrition.meal.errMacros');
  }
  return out;
}

function MealDialog({ meal, takenIds, focusOption, onDone, onClose }: {
  /** null: a new meal. */
  readonly meal: Meal | null;
  readonly takenIds: readonly string[];
  readonly focusOption: string | undefined;
  readonly onDone: (meal: Meal) => void;
  readonly onClose: () => void;
}) {
  const { t } = useI18n();
  const [name, setName] = useState(() => shownText(meal?.name ?? ''));
  const [options, setOptions] = useState<readonly OptionDraft[]>(() => meal?.options.map(draftOf) ?? [emptyOption([])]);
  const [problems, setProblems] = useState<ReadonlyMap<string, MessageKey>>(new Map());
  const { box, focus } = useFocusAfter();
  const form = useRef<HTMLFormElement>(null);
  const invalid = useRef(false);
  useLayoutEffect(() => {
    if (!invalid.current) return;
    invalid.current = false;
    form.current?.querySelector<HTMLElement>('[aria-invalid="true"]')?.focus();
  });

  const change = (id: string, over: Partial<OptionDraft>) => {
    setOptions((list) => list.map((o) => (o.id === id ? { ...o, ...over } : o)));
    setProblems(new Map());
  };
  const move = (from: number, to: number, ...keys: string[]) => {
    setOptions((list) => swapped(list, from, to));
    focus(...keys);
  };
  const makeFirst = (index: number) => {
    setOptions((list) => [...list.filter((_, i) => i === index), ...list.filter((_, i) => i !== index)]);
    focus(`${options[index]?.id ?? ''}:down`);
  };
  const add = () => {
    const next = emptyOption(options.map((o) => o.id));
    setOptions((list) => [...list, next]);
    focus(`${next.id}:name`);
  };
  const submit = () => {
    const found = problemsOf(name, options);
    setProblems(found);
    if (found.size > 0) {
      invalid.current = true;
      return;
    }
    onDone({ ...(meal ?? {}), id: meal?.id ?? newId(takenIds), name: name.trim(), options: options.map(optionOf) });
  };
  const described = (key: string) => (problems.has(key) ? { 'aria-invalid': true, 'aria-describedby': `meal-err-${key}` } : { 'aria-invalid': false });
  const error = (key: string) => {
    const message = problems.get(key);
    return message ? <span id={`meal-err-${key}`}><FieldError text={t(message)} testId="meal-problem" /></span> : null;
  };

  return (
    <Dialog titleId="meal-title" onClose={onClose} className="wide" initialFocus={focusOption ? `#meal-o-${focusOption}` : '#meal-name'}>
      <h2 class="h2" id="meal-title">{meal ? t('nutrition.meal.editTitle') : t('nutrition.meal.addTitle')}</h2>
      <p class="cap">{t('nutrition.meal.firstHint')}</p>
      <form ref={form} noValidate onSubmit={(event) => { event.preventDefault(); submit(); }}>
        <div class="stack-sm" ref={box}>
          <div class="field">
            <label for="meal-name">{t('nutrition.meal.name')}</label>
            <input id="meal-name" class={`in${problems.has('name') ? ' bad' : ''}`} dir="auto" autocomplete="off" maxLength={NAME_MAX * 2} value={name} {...described('name')} data-testid="meal-name" onInput={(event) => { setName(event.currentTarget.value); setProblems(new Map()); }} />
            {error('name')}
          </div>
          {options.map((o, i) => {
            const n = i + 1;
            return (
              <fieldset key={o.id} class="nut-option stack-sm" data-testid="meal-option">
                <legend class="h3">{i === 0 ? t('nutrition.meal.optionFirst', { n }) : t('nutrition.meal.option', { n })}</legend>
                <div class="field">
                  <label for={`meal-o-${o.id}`}>{t('nutrition.meal.optionName')}</label>
                  <input id={`meal-o-${o.id}`} class={`in${problems.has(`${o.id}.name`) ? ' bad' : ''}`} dir="auto" autocomplete="off" maxLength={NAME_MAX * 2} value={o.name} {...described(`${o.id}.name`)} data-focus={`${o.id}:name`} data-testid="meal-option-name" onInput={(event) => { change(o.id, { name: event.currentTarget.value }); }} />
                  {error(`${o.id}.name`)}
                </div>
                <div class="field">
                  <label for={`meal-f-${o.id}`}>{t('nutrition.meal.foods')}</label>
                  <textarea id={`meal-f-${o.id}`} class={`in coach-text${problems.has(`${o.id}.foods`) ? ' bad' : ''}`} rows={2} dir="auto" value={o.foods} {...described(`${o.id}.foods`)} data-testid="meal-option-foods" onInput={(event) => { change(o.id, { foods: event.currentTarget.value }); }} />
                  {error(`${o.id}.foods`)}
                </div>
                <div class="nut-fields">
                  {MACROS.map(([key, , label]) => (
                    <div key={key} class="field">
                      <label for={`meal-${key}-${o.id}`}>{t(label)}</label>
                      <input id={`meal-${key}-${o.id}`} class={`in${problems.has(`${o.id}.macros`) ? ' bad' : ''}`} inputMode="numeric" autocomplete="off" dir="ltr" maxLength={8} value={o[key]} {...described(`${o.id}.macros`)} data-testid={`meal-option-${key}`} onInput={(event) => { change(o.id, { [key]: event.currentTarget.value }); }} />
                    </div>
                  ))}
                </div>
                {error(`${o.id}.macros`)}
                {options.length > 1 ? (
                  <div class="acts-row">
                    <button type="button" class="btn sm" disabled={i === 0} data-testid="meal-option-first" aria-label={t('nutrition.meal.makeFirstN', { n })} onClick={() => { makeFirst(i); }}>{t('nutrition.meal.makeFirst')}</button>
                    <button type="button" class="ib" disabled={i === 0} data-focus={`${o.id}:up`} aria-label={t('nutrition.meal.optionUp', { n })} title={t('nutrition.meal.optionUp', { n })} onClick={() => { move(i, i - 1, `${o.id}:up`, `${o.id}:down`); }}><Icon name="chevronUp" /></button>
                    <button type="button" class="ib" disabled={i === options.length - 1} data-focus={`${o.id}:down`} aria-label={t('nutrition.meal.optionDown', { n })} title={t('nutrition.meal.optionDown', { n })} onClick={() => { move(i, i + 1, `${o.id}:down`, `${o.id}:up`); }}><Icon name="chevronDown" /></button>
                    <button type="button" class="btn sm danger" data-testid="meal-option-remove" aria-label={t('nutrition.meal.removeN', { n })} onClick={() => { setOptions((list) => list.filter((x) => x.id !== o.id)); setProblems(new Map()); focus('add-option'); }}>{t('nutrition.meal.remove')}</button>
                  </div>
                ) : null}
              </fieldset>
            );
          })}
          <span>
            <button type="button" class="btn sm" data-focus="add-option" data-testid="meal-add-option" disabled={options.length >= OPTIONS_MAX} onClick={add}><Icon name="plus" />{t('nutrition.meal.addOption')}</button>
          </span>
        </div>
        <div class="acts">
          <button type="button" class="btn" onClick={onClose}>{t('name.cancel')}</button>
          <button type="submit" class="btn pri" data-testid="meal-done">{t('nutrition.meal.done')}</button>
        </div>
      </form>
    </Dialog>
  );
}

type Open = { readonly kind: 'edit'; readonly mealId: string | null; readonly option?: string } | { readonly kind: 'delete'; readonly mealId: string } | null;

export function MealsPanel({ meals, target, onChange, onDialog }: {
  /** undefined: what is stored can't be read; it is kept as it is. */
  readonly meals: readonly Meal[] | undefined;
  /** The targets' calories, when they parse. */
  readonly target: number | null;
  readonly onChange: (meals: readonly Meal[]) => void;
  /** A meal's dialog opened or closed. */
  readonly onDialog?: (open: boolean) => void;
}) {
  const { t, lang } = useI18n();
  const [open, setOpen] = useState<Open>(null);
  const { box, focus } = useFocusAfter();
  useEffect(() => {
    onDialog?.(open !== null);
  }, [open]);
  const list = meals ?? [];
  const hint = sumHint(list, target);
  const editing = open?.kind === 'edit' ? (list.find((m) => m.id === open.mealId) ?? null) : null;
  const deleting = open?.kind === 'delete' ? list.find((m) => m.id === open.mealId) : undefined;

  const move = (from: number, to: number, ...keys: string[]) => {
    onChange(swapped(list, from, to));
    focus(...keys);
  };
  const done = (meal: Meal) => {
    const exists = list.some((m) => m.id === meal.id);
    onChange(exists ? list.map((m) => (m.id === meal.id ? meal : m)) : [...list, meal]);
    // The option that opened the dialog may be gone.
    const opened = open?.kind === 'edit' ? open.option : undefined;
    if (opened && !meal.options.some((o) => o.id === opened)) focus(`m:${meal.id}:o:${meal.options[0]?.id ?? ''}`);
    setOpen(null);
  };
  const grams = (value: number | undefined) => (value === undefined ? '—' : num(lang, value));

  return (
    <section class="panel" aria-labelledby="nut-meals" data-testid="nutrition-meals">
      <div ref={box} class="stack-sm">
        <div class="row-between">
          <div class="nut-intro">
            <h2 class="h2" id="nut-meals">{t('nutrition.meals')}</h2>
            <p class="sub">{t('nutrition.mealsIntro')}</p>
            {hint ? <p class="sub" data-testid="nutrition-sum">{hintText(t, hint)}</p> : null}
          </div>
          {meals !== undefined ? (
            <button type="button" class="btn" data-focus="add" data-testid="nutrition-add-meal" disabled={list.length >= MEALS_MAX} onClick={() => { setOpen({ kind: 'edit', mealId: null }); }}>
              <Icon name="plus" />{t('nutrition.meal.addTitle')}
            </button>
          ) : null}
        </div>
        {meals === undefined ? (
          <div class="banner err" role="alert" data-testid="nutrition-meals-unreadable"><Icon name="alert" /><span>{t('nutrition.mealsUnreadable')}</span></div>
        ) : null}
        {list.length > 0 ? (
          <div class="nut-scroll">
            <table class="t nut-table" aria-label={t('nutrition.mealsTable')}>
              <thead>
                <tr>
                  <th scope="col">{t('nutrition.col.meal')}</th>
                  <th scope="col">{t('nutrition.col.option')}</th>
                  <th scope="col">{t('nutrition.col.foods')}</th>
                  <th scope="col" class="n">{t('nutrition.col.kcal')}</th>
                  <th scope="col" class="n">{t('nutrition.col.protein')}</th>
                  <th scope="col" class="n">{t('nutrition.col.carbs')}</th>
                  <th scope="col" class="n">{t('nutrition.col.fat')}</th>
                  <th scope="col"><span class="sr-only">{t('nutrition.col.edit')}</span></th>
                </tr>
              </thead>
              {list.map((meal, index) => {
                const name = shownText(meal.name);
                return (
                  <tbody key={meal.id} data-testid="nutrition-meal">
                    {meal.options.map((o, i) => {
                      const energy = optionKcal(o);
                      const option = shownText(o.name);
                      return (
                        <tr key={o.id} data-testid="nutrition-option">
                          {i === 0 ? (
                            <th scope="rowgroup" rowSpan={meal.options.length} class="nut-meal">
                              <bdi>{name}</bdi>
                              <span class="nut-tools">
                                <button type="button" class="ib" data-focus={`m:${meal.id}:up`} data-testid="nutrition-meal-up" disabled={index === 0} aria-label={t('nutrition.meal.up', { name })} title={t('nutrition.meal.up', { name })} onClick={() => { move(index, index - 1, `m:${meal.id}:up`, `m:${meal.id}:down`); }}><Icon name="chevronUp" /></button>
                                <button type="button" class="ib" data-focus={`m:${meal.id}:down`} data-testid="nutrition-meal-down" disabled={index === list.length - 1} aria-label={t('nutrition.meal.down', { name })} title={t('nutrition.meal.down', { name })} onClick={() => { move(index, index + 1, `m:${meal.id}:down`, `m:${meal.id}:up`); }}><Icon name="chevronDown" /></button>
                                <button type="button" class="ib" data-testid="nutrition-meal-delete" aria-label={t('nutrition.meal.delete', { name })} title={t('nutrition.meal.delete', { name })} onClick={() => { setOpen({ kind: 'delete', mealId: meal.id }); }}><Icon name="trash" /></button>
                              </span>
                            </th>
                          ) : null}
                          <td>
                            <bdi>{option}</bdi>
                            {i === 0 && meal.options.length > 1 ? <span class="cap nut-first">{t('nutrition.meal.shownFirst')}</span> : null}
                          </td>
                          <td class="nut-foods" dir="auto">{o.foods === undefined ? '—' : shownText(o.foods)}</td>
                          <td class="n">{energy === null ? '—' : num(lang, shownKcal(energy))}</td>
                          <td class="n">{grams(o.protein_g)}</td>
                          <td class="n">{grams(o.carbs_g)}</td>
                          <td class="n">{grams(o.fat_g)}</td>
                          <td>
                            <button type="button" class="btn sm ghost" data-focus={`m:${meal.id}:o:${o.id}`} data-testid="nutrition-option-edit" aria-label={t('nutrition.meal.editName', { name: option })} onClick={() => { setOpen({ kind: 'edit', mealId: meal.id, option: o.id }); }}>{t('nutrition.col.edit')}</button>
                          </td>
                        </tr>
                      );
                    })}
                  </tbody>
                );
              })}
            </table>
          </div>
        ) : null}
      </div>
      {open?.kind === 'edit' ? (
        <MealDialog meal={editing} takenIds={list.map((m) => m.id)} focusOption={open.option} onDone={done} onClose={() => { setOpen(null); }} />
      ) : null}
      {deleting ? (
        <ConfirmDialog
          title={t('nutrition.meal.deleteTitle', { name: shownText(deleting.name) })}
          body={t('nutrition.meal.deleteBody')}
          action={t('nutrition.meal.deleteGo')}
          onClose={() => { setOpen(null); }}
          onConfirm={() => {
            onChange(list.filter((m) => m.id !== deleting.id));
            setOpen(null);
            focus('add');
          }}
        />
      ) : null}
    </section>
  );
}
