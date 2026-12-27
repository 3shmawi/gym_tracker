import AxeBuilder from '@axe-core/playwright';
import { expect, test, type Console } from './fixtures/console.ts';
import { COMBOS, preset, walk } from './fixtures/walk.ts';

async function check(owner: Console, screen: string): Promise<void> {
  const { page } = owner;
  await expect(page.locator('h1'), screen).toHaveCount(1);
  // The CSP blocks style attributes; none may be there.
  await expect(page.locator('[style]'), screen).toHaveCount(0);
  const axe = await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa', 'best-practice']).analyze();
  expect(axe.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(', ')}`), screen).toEqual([]);
  const size = page.viewportSize()!;
  await page.setViewportSize({ width: 320, height: size.height });
  expect(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth), `${screen} at 320px`).toBeLessThanOrEqual(0);
  const small = await page.evaluate(() =>
    [...document.querySelectorAll('button, input')]
      .map((el) => ({ el, box: el.getBoundingClientRect() }))
      .filter(({ box }) => box.width > 0 && (box.width < 44 || box.height < 44))
      .map(({ el, box }) => `${el.textContent} ${String(box.width)}x${String(box.height)}`),
  );
  expect(small, `${screen}: targets under 44px`).toEqual([]);
  await page.setViewportSize(size);
}

for (const combo of COMBOS) {
  test(`every screen passes axe and fits, ${combo.lang} ${combo.theme}`, async ({ owner }) => {
    test.setTimeout(120_000);
    await preset(owner, combo);
    await walk(owner, (screen) => check(owner, screen));
  });

  test(`wrong address and no passkeys pass axe, ${combo.lang} ${combo.theme}`, async ({ owner, page }) => {
    await preset(owner, combo);
    owner.sites.add('https://copy.example.com');
    await page.goto('https://copy.example.com/');
    await check(owner, 'WrongAddress');
    await page.addInitScript(() => Object.defineProperty(window, 'PublicKeyCredential', { value: undefined }));
    await owner.open();
    await check(owner, 'Unsupported');
  });
}
