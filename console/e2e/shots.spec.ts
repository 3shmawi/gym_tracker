// `npm run shots`: every screen as a picture, to compare with the design.
import { fileURLToPath } from 'node:url';
import { test } from './fixtures/console.ts';
import { COMBOS, preset, walk } from './fixtures/walk.ts';

const out = process.env.SHOTS;

for (const combo of COMBOS) {
  test(`shots ${combo.lang} ${combo.theme}`, async ({ owner, page }, info) => {
    test.skip(!out, 'on demand: npm run shots');
    test.setTimeout(120_000);
    const size = info.project.name === 'phone' ? 'phone' : 'desk';
    await page.setViewportSize(size === 'phone' ? { width: 390, height: 844 } : { width: 1280, height: 800 });
    await preset(owner, combo);
    const folder = fileURLToPath(new URL(`../${out ?? 'shots'}/`, import.meta.url));
    await walk(owner, async (screen) => {
      await page.screenshot({ path: `${folder}${screen}-${combo.lang}-${combo.theme}-${size}.png`, fullPage: true, scale: 'css', animations: 'disabled' });
    });
  });
}
