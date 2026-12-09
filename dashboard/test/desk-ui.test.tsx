import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { DeskApp } from '../src/desk/DeskApp';
import { I18nContext, makeI18n } from '../src/i18n';

let host: HTMLElement;
beforeEach(() => {
  host = document.createElement('div');
  document.body.appendChild(host);
});
afterEach(() => {
  render(null, host);
  host.remove();
});

describe('DeskApp (W0 placeholder)', () => {
  it('shows the Arabic title and line', async () => {
    await act(() => {
      render(<I18nContext.Provider value={makeI18n('ar')}><DeskApp /></I18nContext.Provider>, host);
    });
    expect(host.querySelector('h1')?.textContent).toBe('عزم — الريسبشن');
    expect(host.textContent).toContain('بنجهّز الريسبشن.');
    expect(host.querySelector('[style]')).toBeNull();
  });
  it('has English strings too', async () => {
    await act(() => {
      render(<I18nContext.Provider value={makeI18n('en')}><DeskApp /></I18nContext.Provider>, host);
    });
    expect(host.querySelector('h1')?.textContent).toBe('Azm Desk');
    expect(host.textContent).toContain('Getting the front desk ready.');
  });
});
