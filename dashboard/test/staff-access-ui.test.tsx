import { render } from 'preact';
import { useState } from 'preact/hooks';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import type { Lang } from '../src/core/prefs';
import { ALL_PERMISSIONS, PLANS_AND_EXERCISES, sorted, type Permission } from '../src/gyms/permissions';
import { I18nContext, makeI18n, messageTables } from '../src/i18n';
import { StaffAccessFields } from '../src/ui/StaffAccess';

let host: HTMLElement;
let latest: ReadonlySet<Permission> = new Set();
beforeEach(() => {
  host = document.createElement('div');
  document.body.appendChild(host);
});
afterEach(async () => {
  await act(() => { render(null, host); });
  host.remove();
});

function Harness({ start }: { readonly start: ReadonlySet<Permission> }) {
  const [perms, setPerms] = useState(start);
  latest = perms;
  return <StaffAccessFields perms={perms} onPerms={setPerms} all onAll={() => undefined} picked={new Set()} onPicked={() => undefined} trainees={[]} listReady busy={false} />;
}
async function mount(start: ReadonlySet<Permission>, lang: Lang = 'en') {
  await act(() => { render(<I18nContext.Provider value={makeI18n(lang)}><Harness start={start} /></I18nContext.Provider>, host); });
}
const reports = () => host.querySelector<HTMLInputElement>('[data-testid=perm-desk-reports]');
const button = (label: string) => [...host.querySelectorAll('button')].find((b) => b.textContent === label) as HTMLButtonElement;
async function click(el: Element) {
  await act(() => { (el as HTMLElement).click(); });
}

describe('the "Money and reports" switch (migration 0036)', () => {
  it('is its own switch with a hint, apart from the four training permissions', async () => {
    await mount(new Set());
    const box = reports();
    expect(box).not.toBeNull();
    expect(box?.checked).toBe(false);
    const label = box?.closest('label');
    expect(label?.textContent).toContain(messageTables.en['staff.permReports']);
    expect(label?.textContent).toContain(messageTables.en['staff.permReportsHint']);
    expect(box?.closest('fieldset')?.querySelectorAll('input[type=checkbox]')).toHaveLength(1);
    expect(host.querySelectorAll('fieldset')[0]?.querySelectorAll('input[type=checkbox]')).toHaveLength(4);
  });
  it('turns on and off without touching the other four', async () => {
    await mount(new Set<Permission>(['members_view']));
    await click(reports() as HTMLElement);
    expect(sorted(latest)).toEqual(['members_view', 'desk_reports']);
    expect(reports()?.checked).toBe(true);
    await click(reports() as HTMLElement);
    expect(sorted(latest)).toEqual(['members_view']);
  });
  it('the Full captain preset stays the four training permissions, and keeps the money choice as it was', async () => {
    await mount(new Set());
    await click(button(messageTables.en['staff.presetFull']));
    expect(sorted(latest)).toEqual(sorted(ALL_PERMISSIONS));
    expect(latest.has('desk_reports')).toBe(false);
    await click(reports() as HTMLElement);
    await click(button(messageTables.en['staff.presetPlans']));
    expect(sorted(latest)).toEqual(sorted(new Set<Permission>([...PLANS_AND_EXERCISES, 'desk_reports'])));
    await click(button(messageTables.en['staff.presetFull']));
    expect(latest.has('desk_reports')).toBe(true);
  });
  it('a captain with all four plus money still reads as the Full preset, not Custom', async () => {
    await mount(new Set<Permission>([...ALL_PERMISSIONS, 'desk_reports']));
    expect(button(messageTables.en['staff.presetFull']).getAttribute('aria-pressed')).toBe('true');
    expect(host.textContent).not.toContain(messageTables.en['staff.presetCustom']);
  });
  it('reads in Arabic', async () => {
    await mount(new Set(), 'ar');
    expect(host.textContent).toContain('الفلوس والتقارير');
    expect(host.textContent).toContain(messageTables.ar['staff.permReportsHint']);
  });
});
