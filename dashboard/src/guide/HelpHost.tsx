import { useMemo, useState } from 'preact/hooks';
import { useI18n, messageTables, type MessageKey } from '../i18n';
import { DESK_ACTIONS, OWNER_ACTIONS, deskKey, ownerKey, type DeskGuideAction, type GuidePart, type OwnerGuideAction } from './actions';
import { HelpDialog, type HelpItem } from './HelpDialog';
import { searchGuide, type GuideEntry } from './search';

/** One entry per action and language: the search reads both at once, whatever language the screen is in. */
function entriesOf<A extends string>(actions: readonly A[], keyOf: (a: A, part: GuidePart) => MessageKey): GuideEntry<A>[] {
  return (['en', 'ar'] as const).flatMap((lang) => actions.map((action) => ({ action, title: messageTables[lang][keyOf(action, 'title')], keywords: messageTables[lang][keyOf(action, 'kw')] })));
}

interface HostProps<A extends string> {
  /** Every action, in the list's order (the tie-break). */
  readonly order: readonly A[];
  /** The ones this person may see. */
  readonly offered: readonly A[];
  readonly suggested: readonly A[];
  readonly keyOf: (a: A, part: GuidePart) => MessageKey;
  readonly onOpen: (action: A) => void;
  readonly onClose: () => void;
}

function Host<A extends string>({ order, offered, suggested, keyOf, onOpen, onClose }: HostProps<A>) {
  const { t } = useI18n();
  const [query, setQuery] = useState('');
  const entries = useMemo(() => entriesOf(order, keyOf), [order, keyOf]);
  const available = useMemo(() => new Set(offered), [offered]);
  const shown = query.trim() === '' ? suggested : searchGuide(query, entries, available, order);
  const items: HelpItem[] = shown.map((action) => ({ id: action, title: t(keyOf(action, 'title')), steps: [t(keyOf(action, 's1')), t(keyOf(action, 's2')), t(keyOf(action, 's3'))] }));
  return <HelpDialog query={query} items={items} onQuery={setQuery} onOpen={(id) => { onOpen(id as A); }} onClose={onClose} />;
}

const OWNER_ORDER: readonly OwnerGuideAction[] = OWNER_ACTIONS.map((def) => def.id);
const DESK_ORDER: readonly DeskGuideAction[] = DESK_ACTIONS.map((def) => def.id);

/** The captain web dashboard's help. */
export function OwnerHelp(props: Omit<HostProps<OwnerGuideAction>, 'order' | 'keyOf'>) {
  return <Host {...props} order={OWNER_ORDER} keyOf={ownerKey} />;
}

/** Azm Desk's help. */
export function DeskHelp(props: Omit<HostProps<DeskGuideAction>, 'order' | 'keyOf'>) {
  return <Host {...props} order={DESK_ORDER} keyOf={deskKey} />;
}
