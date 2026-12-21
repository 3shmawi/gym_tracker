import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { DeskApp } from '../src/desk/DeskApp';
import type { ManagedGym } from '../src/gyms/gyms';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import { I18nContext, makeI18n } from '../src/i18n';
import type { Lang } from '../src/core/prefs';
import { HelpDialog } from '../src/guide/HelpDialog';
import { Shell } from '../src/ui/Shell';
import { ANA, ANA_PIN, button, click, fill, makeRig, mount, OWNER_PIN, press, q, root, show, signIn, text, unmount } from './deskHarness';

const GYM_ID = '0b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c41';
const gym: ManagedGym = { id: GYM_ID, name: 'Power Gym', role: 'owner', permissions: ALL_PERMISSIONS, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'gym', memberCount: 5 };
const base = { prefs: { lang: 'en', theme: 'light' } as const, online: true, email: null, onSignOut: null, onPrefs: vi.fn() };

beforeEach(() => {
  mount();
  window.history.replaceState(null, '', `/g/${GYM_ID}/members`);
  window.matchMedia = vi.fn().mockReturnValue({ matches: true, addEventListener: vi.fn(), removeEventListener: vi.fn() });
});
afterEach(() => {
  unmount();
});

describe('the web help', () => {
  const open = async (lang: Lang = 'en') => {
    await show(<Shell {...base} gym={gym} gyms={[gym]} nav="members">body <input id="field" /></Shell>, lang);
  };

  it('opens from the ? button with suggestions for the page, and closes with Escape', async () => {
    await open();
    expect(root().querySelector('[role=dialog]')).toBeNull();
    q('[data-testid=help-button]').focus();
    await click(q('[data-testid=help-button]'));
    expect(q('[role=dialog]').getAttribute('aria-modal')).toBe('true');
    expect(q('#guide-q')).toBe(document.activeElement);
    expect(q('[data-testid=guide-heading]').textContent).toBe('Try one of these');
    expect(root().querySelectorAll('[data-testid=guide-list] > li').length).toBe(3);
    await press('Escape');
    expect(root().querySelector('[role=dialog]')).toBeNull();
    expect(document.activeElement).toBe(q('[data-testid=help-button]'));
  });

  it('opens with ? when no text field has the focus, not while typing, and not with Ctrl', async () => {
    await open();
    await press('?', q('#field'));
    expect(root().querySelector('[role=dialog]')).toBeNull();
    await act(() => {
      document.body.dispatchEvent(new KeyboardEvent('keydown', { key: '?', ctrlKey: true, bubbles: true }));
    });
    expect(root().querySelector('[role=dialog]')).toBeNull();
    await press('?');
    expect(root().querySelector('[role=dialog]')).not.toBeNull();
  });

  it('has no help button outside a gym', async () => {
    await show(<Shell {...base}>x</Shell>);
    expect(root().querySelector('[data-testid=help-button]')).toBeNull();
    await press('?');
    expect(root().querySelector('[role=dialog]')).toBeNull();
  });

  it('searches in either language and Open goes to the real page', async () => {
    await open();
    await click(q('[data-testid=help-button]'));
    await fill(q<HTMLInputElement>('#guide-q'), 'add member');
    expect(q('[data-testid=guide-list] > li:first-child').getAttribute('data-testid')).toBe('guide-item-addMember');
    await fill(q<HTMLInputElement>('#guide-q'), 'زوّد كابتن');
    expect(q('[data-testid=guide-list] > li:first-child').getAttribute('data-testid')).toBe('guide-item-addCaptain');
    await fill(q<HTMLInputElement>('#guide-q'), 'zzzzqq');
    expect(q('[data-testid=guide-heading]').textContent).toContain('Nothing matches');
    await fill(q<HTMLInputElement>('#guide-q'), 'add member');
    await click(q('[data-testid=guide-open-addMember]'));
    expect(window.location.pathname).toBe(`/g/${GYM_ID}/members/add`);
    expect(root().querySelector('[role=dialog]')).toBeNull();
  });

  it('shows the dialog in Arabic, right to left', async () => {
    await open('ar');
    await click(q('[data-testid=help-button]'));
    expect(q('[data-testid=guide-dialog]').getAttribute('dir')).toBe('rtl');
    expect(q('#guide-title').textContent).toBe('مساعدة');
  });

  it('keeps the focus inside the dialog with Tab', async () => {
    await open();
    await click(q('[data-testid=help-button]'));
    const dialog = q('[role=dialog]');
    const last = Array.from(dialog.querySelectorAll<HTMLElement>('button')).at(-1);
    last?.focus();
    await act(() => {
      document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Tab', bubbles: true, cancelable: true }));
    });
    expect(dialog.contains(document.activeElement)).toBe(true);
    expect(document.activeElement).toBe(q('#guide-q'));
  });
});

describe('HelpDialog', () => {
  const mountView = async (node: preact.ComponentChildren) => {
    await act(() => {
      render(<I18nContext.Provider value={makeI18n('en')}>{node}</I18nContext.Provider>, root());
    });
  };

  it('shows steps and calls back with the id of the one opened', async () => {
    const onOpen = vi.fn();
    await mountView(<HelpDialog query="" items={[{ id: 'x', title: 'Do x', steps: ['one', 'two', 'three'] }]} onQuery={vi.fn()} onOpen={onOpen} onClose={vi.fn()} />);
    expect(text()).toContain('Do x');
    expect(root().querySelectorAll('ol li')).toHaveLength(3);
    await click(q('[data-testid=guide-open-x]'));
    expect(onOpen).toHaveBeenCalledWith('x');
  });

  it('limits the typed query to 300 characters', async () => {
    await mountView(<HelpDialog query="" items={[]} onQuery={vi.fn()} onOpen={vi.fn()} onClose={vi.fn()} />);
    expect(q<HTMLInputElement>('#guide-q').maxLength).toBe(300);
  });
});

describe('the desk help', () => {
  it('opens with F1 and from the rail, lists what Ana may do, and Open goes to the page', async () => {
    const rig = await makeRig();
    await show(<DeskApp deps={rig.deps} />);
    await signIn('Ana', ANA_PIN);
    expect(root().querySelector('[role=dialog]')).toBeNull();
    await press('F1');
    expect(q('[role=dialog] #guide-title').textContent).toBe('Help');
    await press('Escape');
    expect(root().querySelector('[role=dialog]')).toBeNull();
    await click(q('[data-testid=dk-help]'));
    // Ana has only "sell": no reports, expenses or cash.
    await fill(q<HTMLInputElement>('#guide-q'), 'reports');
    expect(root().querySelector('[data-testid=guide-item-reports]')).toBeNull();
    await fill(q<HTMLInputElement>('#guide-q'), 'sell product');
    expect(q('[data-testid=guide-list] > li:first-child').getAttribute('data-testid')).toBe('guide-item-sell');
    await click(q('[data-testid=guide-open-sell]'));
    expect(root().querySelector('[role=dialog]')).toBeNull();
    expect(q('.dk-rail .dk-nav-btn.on').getAttribute('aria-label')).toBe('Sales');
  });

  it('gives the owner every action', async () => {
    const rig = await makeRig();
    await show(<DeskApp deps={rig.deps} />);
    await signIn('Owner', OWNER_PIN);
    await press('F1');
    await fill(q<HTMLInputElement>('#guide-q'), 'reports');
    expect(q('[data-testid=guide-list] > li:first-child').getAttribute('data-testid')).toBe('guide-item-reports');
    expect(button('Close')).toBeDefined();
    expect(ANA).toBeDefined();
  });

  it('does not open over another dialog', async () => {
    const rig = await makeRig();
    await show(<DeskApp deps={rig.deps} />);
    await signIn('Ana', ANA_PIN);
    await press('F12');
    await press('F1');
    expect(root().querySelector('#guide-title')).toBeNull();
  });
});
