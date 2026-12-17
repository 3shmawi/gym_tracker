// The desk against the REAL local Supabase stack (test-real/, docs/features/desk.md → Tests).
// Not part of `npm test`: `npm run test:real`, with the stack and `desk_api` running.
import { fileURLToPath } from 'node:url';
import { defineConfig } from 'vitest/config';

export default defineConfig({
  resolve: { alias: { '@desk-shared': fileURLToPath(new URL('../supabase/functions/_shared/desk', import.meta.url)) } },
  test: {
    // node:sqlite (the desk database in tests) and fetch need no browser.
    environment: 'node',
    include: ['test-real/**/*.test.ts'],
    // One file, sequential steps that share state.
    fileParallelism: false,
    testTimeout: 60_000,
    hookTimeout: 60_000,
  },
});
