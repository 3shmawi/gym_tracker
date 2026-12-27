import { readFileSync } from 'node:fs';
import { expect, it } from 'vitest';

/** The declarations of one theme's block. */
function tokens(css: string, selector: string): Record<string, string> {
  const block = css.split(`${selector}{`)[1]!.split('}')[0]!;
  return Object.fromEntries([...block.matchAll(/(--[\w-]+|color-scheme):\s*([^;]+);/g)].map((m) => [m[1]!, m[2]!.trim()]));
}

const ours = readFileSync('src/styles/tokens.css', 'utf8');
const theirs = readFileSync('../dashboard/src/styles/app.css', 'utf8');

it.each([':root', ':root[data-theme="dark"]'])('%s has the dashboard colours', (selector) => {
  const expected = tokens(theirs, `\n${selector}`);
  expect(Object.keys(expected).length).toBeGreaterThan(20);
  expect(tokens(ours, `\n${selector}`)).toEqual(expected);
});
