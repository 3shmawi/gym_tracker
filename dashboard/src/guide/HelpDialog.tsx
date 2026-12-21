import { Dialog } from '../ui/Dialog';
import { useI18n } from '../i18n';
import { MAX_QUERY_LENGTH } from './search';

/** One action as the dialog shows it: its title and the steps (already in the person's language). */
export interface HelpItem {
  readonly id: string;
  readonly title: string;
  readonly steps: readonly string[];
}

export interface HelpDialogProps {
  readonly query: string;
  /** The results of the query, or (with no query) the suggestions for this page. */
  readonly items: readonly HelpItem[];
  readonly onQuery: (query: string) => void;
  readonly onOpen: (id: string) => void;
  readonly onClose: () => void;
}

/** The help: a search field, suggestions or results, each with its steps and an Open button. Data and callbacks only. */
export function HelpDialog({ query, items, onQuery, onOpen, onClose }: HelpDialogProps) {
  const { t, dir } = useI18n();
  const searching = query.trim() !== '';
  return (
    <Dialog titleId="guide-title" onClose={onClose} initialFocus="#guide-q" className="wide guide-dialog">
      <div class="stack" dir={dir} data-testid="guide-dialog">
        <h2 id="guide-title" class="h2">{t('guide.title')}</h2>
        <div class="field">
          <label for="guide-q">{t('guide.search.label')}</label>
          <input id="guide-q" class="in" type="search" dir="auto" autoComplete="off" maxLength={MAX_QUERY_LENGTH} placeholder={t('guide.search.placeholder')} value={query} onInput={(event) => { onQuery(event.currentTarget.value); }} />
        </div>
        <p class="cap" role="status" data-testid="guide-heading">
          {searching ? (items.length === 0 ? t('guide.none') : t('guide.results')) : t('guide.suggested')}
        </p>
        <ul class="stack-sm guide-list" aria-label={searching ? t('guide.results') : t('guide.suggested')} data-testid="guide-list">
          {items.map((item) => (
            <li key={item.id} class="panel guide-item" data-testid={`guide-item-${item.id}`}>
              <b>{item.title}</b>
              <ol class="guide-steps">
                {item.steps.map((step) => (
                  <li key={step}>{step}</li>
                ))}
              </ol>
              <div class="acts">
                <button type="button" class="btn pri sm" data-testid={`guide-open-${item.id}`} aria-label={`${t('guide.open')}: ${item.title}`} onClick={() => { onOpen(item.id); }}>
                  {t('guide.open')}
                </button>
              </div>
            </li>
          ))}
        </ul>
        <div class="acts">
          <button type="button" class="btn" onClick={onClose}>{t('guide.close')}</button>
        </div>
      </div>
    </Dialog>
  );
}
