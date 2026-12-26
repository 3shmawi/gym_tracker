import { useEffect, useState } from 'preact/hooks';
import { useI18n } from '../i18n';
import { Dialog } from '../ui/Dialog';
import { NAME_MAX } from './meals';
import { templateNameBad, type MealTemplate } from './nutrition';
import { FieldError } from './TargetsFields';
import { templateSummary } from './templateText';

/** Pick a template for this client; the button replaces their targets and meals (the page then saves). */
export function UseTemplateDialog({ clientName, unsaved, online, load, onUse, onClose }: {
  readonly clientName: string;
  /** There is an unsaved draft: say it goes. */
  readonly unsaved: boolean;
  readonly online: boolean;
  /** The templates, or the message to show. */
  readonly load: () => Promise<readonly MealTemplate[] | string>;
  readonly onUse: (template: MealTemplate) => void;
  readonly onClose: () => void;
}) {
  const { t } = useI18n();
  const [list, setList] = useState<readonly MealTemplate[] | string | null>(null);
  const [picked, setPicked] = useState('');
  useEffect(() => {
    let live = true;
    void load().then((answer) => {
      if (!live) return;
      setList(answer);
      if (typeof answer !== 'string') setPicked(answer.find((x) => x.body !== null)?.id ?? '');
    });
    return () => {
      live = false;
    };
  }, []);
  const usable = typeof list === 'object' && list !== null ? list.filter((x) => x.body !== null) : [];
  const chosen = usable.find((x) => x.id === picked);
  return (
    <Dialog titleId="use-title" onClose={onClose}>
      <h2 class="h2 plain" id="use-title">{chosen ? t('nutrition.use.title', { template: chosen.name, name: clientName }) : t('nutrition.use.button')}</h2>
      {list === null ? (
        <p class="cap" role="status" aria-busy="true">{t('nutrition.use.loading')}</p>
      ) : typeof list === 'string' ? (
        <div class="banner err" role="alert">{list}</div>
      ) : usable.length === 0 ? (
        <p class="sub" data-testid="use-none">{t('nutrition.use.none')}</p>
      ) : (
        <>
          <fieldset class="perms bare copy-list">
            <legend class="sr-only">{t('nutrition.use.pick')}</legend>
            {usable.map((x) => (
              <label key={x.id} class="chk copy-row">
                <input type="radio" name="meal-template" checked={picked === x.id} onChange={() => { setPicked(x.id); }} />
                <span class="grow">
                  <b class="plain">{x.name}</b>
                  <span class="cap">{templateSummary(t, x)}</span>
                </span>
              </label>
            ))}
          </fieldset>
          <p class="sub">{t('nutrition.use.body', { name: clientName })}</p>
          <p class="cap">{t('nutrition.use.later', { name: clientName })}</p>
          {unsaved ? <p class="warn-text" data-testid="use-unsaved">{t('nutrition.use.unsaved')}</p> : null}
        </>
      )}
      <div class="acts">
        <button type="button" class="btn" onClick={onClose}>{t('name.cancel')}</button>
        {chosen ? (
          <button type="button" class="btn pri" data-testid="use-go" disabled={!online} onClick={() => { onUse(chosen); }}>{t('nutrition.use.go', { name: clientName })}</button>
        ) : null}
      </div>
    </Dialog>
  );
}

/** The name of a new template made from this plan. */
export function SaveTemplateDialog({ online, onSave, onClose }: {
  readonly online: boolean;
  /** Resolves with the message to show, or null when saved. */
  readonly onSave: (name: string) => Promise<string | null>;
  readonly onClose: () => void;
}) {
  const { t } = useI18n();
  const [name, setName] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const submit = () => {
    if (busy || !online) return;
    if (templateNameBad(name)) {
      setError(t('nutrition.tpl.errName'));
      return;
    }
    setBusy(true);
    setError('');
    void onSave(name.trim()).then((message) => {
      setBusy(false);
      if (message !== null) setError(message);
    });
  };
  return (
    <Dialog titleId="save-template-title" onClose={onClose} initialFocus="#template-name">
      <h2 class="h2" id="save-template-title">{t('nutrition.tpl.saveAs')}</h2>
      <p class="cap">{t('nutrition.tpl.saveAsHint')}</p>
      <form class="stack-sm" noValidate onSubmit={(event) => { event.preventDefault(); submit(); }}>
        <div class="field">
          <label for="template-name">{t('nutrition.tpl.name')}</label>
          <input id="template-name" class={`in${error !== '' ? ' bad' : ''}`} dir="auto" autocomplete="off" maxLength={NAME_MAX * 2} value={name} aria-invalid={error !== ''} data-testid="save-template-name" onInput={(event) => { setName(event.currentTarget.value); setError(''); }} />
        </div>
        <div class="live" role="alert">{error !== '' ? <FieldError text={error} testId="save-template-error" /> : null}</div>
        <div class="acts">
          <button type="button" class="btn" onClick={onClose}>{t('name.cancel')}</button>
          <button type="submit" class="btn pri" data-testid="save-template-go" disabled={busy || !online}>{t('nutrition.tpl.save')}</button>
        </div>
      </form>
    </Dialog>
  );
}
