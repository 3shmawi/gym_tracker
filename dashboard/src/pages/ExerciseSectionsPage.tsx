import { useState } from 'preact/hooks';
import { linkHandler, pathOf, type Route } from '../app/router';
import type { Failure } from '../core/failure';
import { MAX_SECTIONS, nextPosition, subSections, topSections, type GymSection, type GymSectionsRepository } from '../exercises/gymSections';
import { gymSectionsFailureKey, useGymSections } from '../exercises/useGymSections';
import type { ManagedGym } from '../gyms/gyms';
import { can } from '../gyms/permissions';
import { useI18n, type MessageKey } from '../i18n';
import type { PlanName } from '../plans/model';
import { Icon } from '../ui/icons';
import { ConfirmDialog, NameDialog } from '../ui/PlanDialogs';
import { gymName } from '../ui/sectionTitle';
import { ErrorView, LoadingView, NotFoundView, StateBlock } from '../ui/states';
import { navigate } from '../app/router';

// Manage sections: the gym's own sections and sub-sections (migration 0032).
// Add, rename, move up / down among siblings, delete when empty. The built-in
// muscle sections are not here: they cannot change.

type Modal =
  | { readonly kind: 'add'; readonly parent: GymSection | null }
  | { readonly kind: 'rename'; readonly section: GymSection }
  | { readonly kind: 'delete'; readonly section: GymSection }
  | null;

type Note = { readonly tone: 'ok' | 'err'; readonly key: MessageKey } | null;

export function ExerciseSectionsPage({ gym, sections: repo, online }: { readonly gym: ManagedGym; readonly sections: GymSectionsRepository; readonly online: boolean }) {
  const { t, lang } = useI18n();
  const { state, reload, refresh } = useGymSections(repo, gym.id);
  const [modal, setModal] = useState<Modal>(null);
  const [note, setNote] = useState<Note>(null);
  const [busy, setBusy] = useState(false);
  const back: Route = { name: 'exercises', gymId: gym.id };

  // The route is only reachable with the permission; check anyway (the database decides every write).
  if (!can(gym, 'templates_exercises')) return <NotFoundView onHome={() => { navigate(back); }} />;

  const head = (
    <>
      <a class="btn ghost sm back" href={pathOf(back)} onClick={linkHandler(back)}>
        <span class="flip" aria-hidden="true"><Icon name="chevronLeft" /></span>
        {t('ex.back')}
      </a>
      <div class="stack-sm">
        <h1 class="h1">{t('gs.title')}</h1>
        <p class="sub">{t('gs.subtitle')}</p>
      </div>
    </>
  );
  if (state.state === 'loading') return <section class="stack" data-gym={gym.id}>{head}<LoadingView /></section>;
  if (state.state === 'failed') return <section class="stack" data-gym={gym.id}>{head}<ErrorView failure={state.failure} onRetry={() => void reload()} /></section>;

  const all = state.data.sections;
  const tops = topSections(all);
  const atLimit = all.length >= MAX_SECTIONS;

  const run = async (action: () => Promise<{ readonly ok: true } | { readonly ok: false; readonly failure: Failure }>) => {
    setBusy(true);
    setNote(null);
    const result = await action();
    setBusy(false);
    setModal(null);
    if (result.ok) {
      setNote({ tone: 'ok', key: 'gs.saved' });
      await refresh();
    } else {
      setNote({ tone: 'err', key: gymSectionsFailureKey(result.failure) });
    }
  };

  const add = (parent: GymSection | null, name: PlanName) => {
    const siblings = parent ? subSections(all, parent.id) : tops;
    void run(() => repo.addSection(gym.id, parent?.id ?? null, name, nextPosition(siblings, 1000)));
  };

  const row = (section: GymSection, siblings: readonly GymSection[], index: number) => {
    const name = gymName(lang, section.name);
    const other = lang === 'ar' ? section.name.en : section.name.ar;
    return (
      <li key={section.id} class="sec-row">
        <span class="meta grow">
          <b class="plain">{name}</b>
          {other !== name ? <span class="cap plain" lang={lang === 'ar' ? 'en' : 'ar'}>{other}</span> : null}
        </span>
        <div class="acts-row">
          <button type="button" class="btn sm" aria-label={t('gs.moveUp', { name })} disabled={busy || !online || index === 0} onClick={() => void run(() => repo.moveSection(gym.id, section.id, 'up', siblings))}>
            <Icon name="chevronUp" />
          </button>
          <button type="button" class="btn sm" aria-label={t('gs.moveDown', { name })} disabled={busy || !online || index === siblings.length - 1} onClick={() => void run(() => repo.moveSection(gym.id, section.id, 'down', siblings))}>
            <Icon name="chevronDown" />
          </button>
          <button type="button" class="btn sm" aria-label={t('gs.renameName', { name })} disabled={busy || !online} onClick={() => { setModal({ kind: 'rename', section }); }}>
            <Icon name="pencil" />
            {t('gs.rename')}
          </button>
          <button type="button" class="btn sm danger" aria-label={t('gs.deleteName', { name })} disabled={busy || !online} onClick={() => { setModal({ kind: 'delete', section }); }}>
            {t('gs.delete')}
          </button>
        </div>
      </li>
    );
  };

  return (
    <section class="stack" data-gym={gym.id}>
      {head}
      <div class="toolbar">
        <button type="button" class="btn pri" data-guide-target="add-section" disabled={busy || !online || atLimit} onClick={() => { setModal({ kind: 'add', parent: null }); }}>
          <Icon name="plus" />
          {t('gs.add')}
        </button>
        <span class="cap">{t('gs.count', { count: all.length, max: MAX_SECTIONS })}</span>
      </div>
      <div class="live-slot" role={note?.tone === 'err' ? 'alert' : 'status'}>
        {note ? <div class={`banner ${note.tone === 'ok' ? 'ok' : 'err'}`}><Icon name={note.tone === 'ok' ? 'check' : 'alert'} /><span>{t(note.key)}</span></div> : null}
      </div>
      {atLimit ? <p class="cap">{t('gs.limitSections')}</p> : null}
      {tops.length === 0 ? (
        <div class="panel">
          <StateBlock icon="dumbbell" title={t('gs.emptyTitle')}>
            <p class="sub">{t('gs.emptyBody')}</p>
          </StateBlock>
        </div>
      ) : (
        <ul class="stack sec-list" aria-label={t('gs.list')}>
          {tops.map((top, i) => {
            const subs = subSections(all, top.id);
            const topName = gymName(lang, top.name);
            return (
              <li key={top.id} class="panel">
                <ul class="sec-tree">
                  {row(top, tops, i)}
                  <li>
                    <ul class="sec-subs">{subs.map((sub, j) => row(sub, subs, j))}</ul>
                  </li>
                </ul>
                <button type="button" class="btn sm self-start" aria-label={t('gs.addSubTo', { name: topName })} disabled={busy || !online || atLimit} onClick={() => { setModal({ kind: 'add', parent: top }); }}>
                  <Icon name="plus" />
                  {t('gs.addSub')}
                </button>
              </li>
            );
          })}
        </ul>
      )}
      {!online ? <p class="cap">{t('plan.offlineHint')}</p> : null}
      {modal?.kind === 'add' ? (
        <NameDialog
          title={modal.parent ? t('gs.addSubTo', { name: gymName(lang, modal.parent.name) }) : t('gs.add')}
          initial={null}
          onClose={() => { setModal(null); }}
          onSave={(name) => { add(modal.parent, name); }}
        />
      ) : null}
      {modal?.kind === 'rename' ? (
        <NameDialog title={t('gs.renameTitle')} initial={modal.section.name} onClose={() => { setModal(null); }} onSave={(name) => void run(() => repo.renameSection(gym.id, modal.section.id, name))} />
      ) : null}
      {modal?.kind === 'delete' ? (
        <ConfirmDialog
          title={t('gs.deleteTitle', { name: gymName(lang, modal.section.name) })}
          body={t('gs.deleteBody')}
          action={t('gs.delete')}
          onClose={() => { setModal(null); }}
          onConfirm={() => void run(() => repo.deleteSection(gym.id, modal.section.id))}
        />
      ) : null}
    </section>
  );
}
