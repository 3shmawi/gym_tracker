import { beforeEach, expect, it } from 'vitest';
import { loadPrefs, savePrefs } from '../src/core/prefs';

beforeEach(() => window.localStorage.clear());

it('starts in Arabic with the system theme', () => {
  expect(loadPrefs()).toEqual({ lang: 'ar', theme: null });
});

it('keeps only language and theme, and survives junk', () => {
  savePrefs({ lang: 'en', theme: 'dark', token: 'x' } as never);
  expect(Object.values({ ...window.localStorage })).toEqual(['{"lang":"en","theme":"dark"}']);
  expect(loadPrefs()).toEqual({ lang: 'en', theme: 'dark' });
  window.localStorage.setItem('azm.console.prefs.v1', '{broken');
  expect(loadPrefs()).toEqual({ lang: 'ar', theme: null });
});
