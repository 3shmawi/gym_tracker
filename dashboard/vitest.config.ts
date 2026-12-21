import preact from '@preact/preset-vite';
import { fileURLToPath } from 'node:url';
import { defineConfig } from 'vitest/config';

export default defineConfig({
  plugins: [preact()],
  resolve: { alias: { '@desk-shared': fileURLToPath(new URL('../supabase/functions/_shared/desk', import.meta.url)) } },
  test: {
    environment: 'jsdom',
    include: ['test/**/*.test.{ts,tsx}'],
    // Keeps Preact's after-paint effect timers from outliving jsdom (see the file).
    setupFiles: ['test/setup.ts'],
    // Node 25+ has its own experimental localStorage global, which is empty
    // without --localstorage-file and hides jsdom's (CI's Playwright image
    // runs Node 26). Turn it off so tests use the browser-like one.
    execArgv: ['--no-experimental-webstorage'],
  },
});
