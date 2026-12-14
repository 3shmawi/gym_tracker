import { join } from 'node:path';
import type { Page } from '@playwright/test';
import { ANA_PIN, dk, expect, openDesk, OWNER_PIN, signInReady, test, type DeskFake, type Lang } from './fixtures/desk';

const FIXTURES = join(process.cwd(), 'test', 'fixtures', 'import');

async function openImport(page: Page, desk: DeskFake, lang: Lang): Promise<void> {
  await desk.seed();
  await openDesk(page, desk, lang);
  await signInReady(page, 'Ana', ANA_PIN);
  await page.getByRole('button', { name: dk(lang, 'dk.nav.backup') }).click();
  await page.getByRole('button', { name: dk(lang, 'dk.imp.card.open') }).click();
  const dialog = page.getByRole('dialog', { name: dk(lang, 'dk.owner.title') });
  await dialog.getByLabel(dk(lang, 'dk.owner.label'), { exact: true }).fill(OWNER_PIN);
  await page.keyboard.press('Enter');
  await expect(page.getByTestId('imp-file')).toBeAttached();
}

for (const lang of ['ar', 'en'] as const) {
  test.describe(`desk import (${lang})`, () => {
    test('review, import, find the members, import again, Go live', async ({ page, desk }) => {
      await openImport(page, desk, lang);
      await page.getByTestId('imp-file').setInputFiles(join(FIXTURES, 'gym_small.accdb'));

      // Review: counts, the things that need a look, the debt check.
      await expect(page.getByTestId('imp-debt-ok')).toBeVisible();
      await expect(page.locator('[data-problem="member_no_phone"]')).toContainText('2');
      await expect(page.locator('[data-problem="member_duplicate_barcode"]')).toContainText('1');
      await expect(page.locator('[data-problem="sub_no_package"]')).toContainText('2');
      await expect(page.locator('.dk-imp-tiles, .dk-imp-tile').first()).toContainText('30');

      await page.getByRole('button', { name: dk(lang, 'dk.imp.go'), exact: true }).click();
      const report = page.getByTestId('imp-report');
      await expect(report).toBeVisible();
      await expect(report).toContainText(dk(lang, 'dk.imp.report.imported', { n: 30 }));

      // The imported members are on the desk: by name, and by their old card number.
      await page.getByRole('button', { name: dk(lang, 'dk.nav.members') }).click();
      await page.getByLabel(dk(lang, 'dk.members.search')).fill('700007');
      await expect(page.getByText('تجريبي 7', { exact: false }).first()).toBeVisible();
      await page.getByRole('button', { name: dk(lang, 'dk.nav.checkin') }).click();
      await page.getByLabel(dk(lang, 'dk.ci.scan.label')).fill('700007');
      await page.keyboard.press('Enter');
      await expect(page.locator('.dk-result-wrap')).toContainText('تجريبي 7');

      // Again: nothing changes.
      await page.getByRole('button', { name: dk(lang, 'dk.nav.backup') }).click();
      await page.getByRole('button', { name: dk(lang, 'dk.imp.card.open') }).click();
      const dialog = page.getByRole('dialog', { name: dk(lang, 'dk.owner.title') });
      await dialog.getByLabel(dk(lang, 'dk.owner.label'), { exact: true }).fill(OWNER_PIN);
      await page.keyboard.press('Enter');
      await page.getByTestId('imp-file').setInputFiles(join(FIXTURES, 'gym_small.accdb'));
      await page.getByRole('button', { name: dk(lang, 'dk.imp.go'), exact: true }).click();
      await expect(page.getByTestId('imp-report')).toContainText(dk(lang, 'dk.imp.report.nochange'));

      // Go live: owner PIN, a confirmation, then the picker is gone.
      await page.getByRole('button', { name: dk(lang, 'dk.imp.next') }).click();
      await page.getByRole('button', { name: dk(lang, 'dk.imp.live.button'), exact: true }).click();
      const pin = page.getByRole('dialog', { name: dk(lang, 'dk.owner.title') });
      await pin.getByLabel(dk(lang, 'dk.owner.label'), { exact: true }).fill(OWNER_PIN);
      await page.keyboard.press('Enter');
      const confirm = page.getByRole('dialog', { name: dk(lang, 'dk.imp.live.confirmTitle') });
      await confirm.locator('button[type=submit]').click();
      await expect(page.getByText(dk(lang, 'dk.imp.live.since', { date: '' }).trim()).first()).toBeVisible();
      await expect(page.getByTestId('imp-file')).toHaveCount(0);
      await expect(page.getByTestId('dk-parallel')).toHaveCount(0);
    });

    test('a file with a password is refused with a plain message', async ({ page, desk }) => {
      await openImport(page, desk, lang);
      await page.getByTestId('imp-file').setInputFiles(join(FIXTURES, 'gym_password.accdb'));
      await expect(page.getByRole('alert')).toContainText(dk(lang, 'dk.imp.err.password'));
      await page.getByTestId('imp-file').setInputFiles(join(FIXTURES, 'not_access.accdb'));
      await expect(page.getByRole('alert')).toContainText(dk(lang, 'dk.imp.err.not_access'));
    });
  });
}
