import { GYM_A, expect, test } from './fixtures/supabase';
import { msg } from './fixtures/helpers';
import { isPhone, open } from './fixtures/members';

const en = (key: Parameters<typeof msg>[1], values?: Record<string, string | number>) => msg('en', key, values);

test.describe('help on the captain web dashboard', () => {
  test('? opens the help, "add member" finds it, Open goes to the add members page and points at the names box', async ({ page }) => {
    await open(page);
    await expect(page.getByRole('heading', { level: 1, name: en('members.title') })).toBeVisible();

    if (isPhone(page)) {
      // The top bar is the menu on a phone: the menu has a Help item.
      await page.getByRole('button', { name: en('app.openMenu') }).click();
      await page.locator('#menu-panel').getByRole('button', { name: en('guide.web.button') }).click();
    } else {
      await page.getByRole('button', { name: en('guide.web.button') }).click();
    }
    const dialog = page.getByRole('dialog', { name: en('guide.title') });
    await expect(dialog).toBeVisible();
    await expect(dialog.getByLabel(en('guide.search.label'), { exact: true })).toBeFocused();
    await expect(dialog.getByText(en('guide.suggested'))).toBeVisible();

    await page.keyboard.type('add member', { delay: 15 });
    const first = dialog.getByTestId('guide-list').getByRole('listitem').first();
    await expect(first).toContainText(en('guide.o.addMember.title'));
    await expect(first).toContainText(en('guide.o.addMember.s1'));
    await first.getByRole('button', { name: new RegExp(en('guide.open')) }).click();

    await expect(page).toHaveURL(new RegExp(`/g/${GYM_A.id}/members/add$`));
    await expect(dialog).toHaveCount(0);
    await expect(page.getByRole('heading', { level: 1, name: en('add.titleTrainees') })).toBeVisible();
    // The control the help points at is outlined for two seconds.
    const names = page.getByLabel(en('add.names'), { exact: true });
    await expect(names).toHaveClass(/guide-pulse/);
    await expect(names).not.toHaveClass(/guide-pulse/, { timeout: 5000 });
  });

  test('the ? key opens it only when no text field has the focus, Escape closes it', async ({ page }) => {
    await open(page);
    await expect(page.getByRole('heading', { level: 1, name: en('members.title') })).toBeVisible();
    const search = page.getByRole('searchbox').first();
    if (await search.isVisible()) {
      await search.focus();
      await page.keyboard.type('?');
      await expect(page.getByRole('dialog')).toHaveCount(0);
      await expect(search).toHaveValue('?');
      await search.blur();
    }
    await page.keyboard.press('Shift+?');
    await expect(page.getByRole('dialog', { name: en('guide.title') })).toBeVisible();
    await page.keyboard.press('Escape');
    await expect(page.getByRole('dialog')).toHaveCount(0);
  });

  test('an Arabic search finds the action and the dialog is right to left', async ({ page }) => {
    await open(page, { lang: 'ar' });
    await expect(page.getByRole('heading', { level: 1, name: msg('ar', 'members.title') })).toBeVisible();
    await page.keyboard.press('Shift+?');
    const dialog = page.getByRole('dialog', { name: msg('ar', 'guide.title') });
    await expect(dialog).toBeVisible();
    await expect(dialog.getByTestId('guide-dialog')).toHaveAttribute('dir', 'rtl');
    await page.keyboard.type('إعلان');
    await expect(dialog.getByTestId('guide-list').getByRole('listitem').first()).toContainText(msg('ar', 'guide.o.announce.title'));
  });

  test('a coach finds "Make a meal template" and Open points at the button', async ({ page }) => {
    await open(page, { gyms: [{ ...GYM_A, name: 'Coach Space', role: 'owner', kind: 'coach' }], path: `/g/${GYM_A.id}/members` });
    await expect(page.getByRole('heading', { level: 1, name: en('coach.clients.title') })).toBeVisible();
    await page.keyboard.press('Shift+?');
    const dialog = page.getByRole('dialog', { name: en('guide.title') });
    await expect(dialog.getByLabel(en('guide.search.label'), { exact: true })).toBeFocused();
    await page.keyboard.type('make meal template', { delay: 15 });
    const item = dialog.getByTestId('guide-list').getByRole('listitem').filter({ hasText: en('guide.o.mealTemplates.title') });
    await item.getByRole('button', { name: new RegExp(en('guide.open')) }).click();

    await expect(page).toHaveURL(new RegExp(`/g/${GYM_A.id}/meal-templates$`));
    await expect(page.getByTestId('template-new')).toHaveClass(/guide-pulse/);
  });

  test('a gym owner is not offered nutrition', async ({ page }) => {
    await open(page);
    await expect(page.getByRole('heading', { level: 1, name: en('members.title') })).toBeVisible();
    await page.keyboard.press('Shift+?');
    const dialog = page.getByRole('dialog', { name: en('guide.title') });
    await expect(dialog.getByLabel(en('guide.search.label'), { exact: true })).toBeFocused();
    await page.keyboard.type('protein', { delay: 15 });
    await expect(dialog.getByText(en('guide.none'))).toBeVisible();
  });
});
