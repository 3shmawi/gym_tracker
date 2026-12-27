import { defineConfig, devices } from '@playwright/test';

// The built site is served at its real address from dist/ by the tests
// themselves (e2e/fixtures/console.ts): no web server, no network.
const executablePath = process.env.PW_CHROMIUM;
// A dead proxy: a request the tests do not answer (a favicon, say) goes
// nowhere, not to the real address.
const launchOptions = { proxy: { server: 'http://127.0.0.1:9' }, ...(executablePath ? { executablePath } : {}) };

export default defineConfig({
  testDir: 'e2e',
  globalSetup: './e2e/global-setup.ts',
  fullyParallel: true,
  forbidOnly: Boolean(process.env.CI),
  retries: process.env.CI ? 1 : 0,
  reporter: process.env.CI ? [['list'], ['html', { open: 'never' }]] : 'list',
  use: { trace: 'retain-on-failure', screenshot: 'only-on-failure', serviceWorkers: 'block', launchOptions },
  projects: [
    { name: 'desktop', use: { ...devices['Desktop Chrome'], viewport: { width: 1280, height: 860 }, launchOptions } },
    { name: 'phone', use: { ...devices['Desktop Chrome'], viewport: { width: 375, height: 812 }, hasTouch: true, launchOptions } },
  ],
});
