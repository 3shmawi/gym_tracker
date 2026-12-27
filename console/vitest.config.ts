import preact from '@preact/preset-vite';
import { defineConfig } from 'vitest/config';

export default defineConfig({
  plugins: [preact()],
  test: {
    environment: 'jsdom',
    include: ['test/**/*.test.{ts,tsx}'],
    // Node 25+ has its own empty localStorage global, which hides jsdom's.
    execArgv: ['--no-experimental-webstorage'],
  },
});
