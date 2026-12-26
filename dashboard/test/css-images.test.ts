import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { expect, it } from 'vitest';

// The site's CSP allows images from its own origin only (build/headers.ts), so a data: image in the
// styles shows in `vite preview` and is blank on the real site.
it('the styles use no data: images', () => {
  const dir = join(import.meta.dirname, '../src/styles');
  const files = readdirSync(dir).filter((f) => f.endsWith('.css'));
  expect(files).toContain('app.css');
  for (const file of files) expect(readFileSync(join(dir, file), 'utf8'), file).not.toMatch(/url\(\s*["']?data:/i);
});
