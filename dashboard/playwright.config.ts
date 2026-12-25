import { defineConfig, devices } from '@playwright/test';

// End-to-end tests run the built dashboard (vite preview) against a mocked
// Supabase (e2e/fixtures/supabase.ts): no network, no real project, no keys.
// The VITE_ values are placeholders that only satisfy the config check.
const env = {
  VITE_SUPABASE_URL: 'https://abcdefghijklmnopqrst.supabase.co',
  VITE_SUPABASE_PUBLISHABLE_KEY: 'sb_publishable_e2e_placeholder_key',
  // Exercise pictures (D2): a placeholder cloud; e2e/fixtures/supabase.ts answers it.
  VITE_CLOUDINARY_CLOUD_NAME: 'azm-e2e',
  // Owner alerts (W7, Web Push): a placeholder public key so the panel shows. Public by design; not a real key.
  VITE_VAPID_PUBLIC_KEY: `B${'A'.repeat(86)}`,
};

// Locally, a preinstalled Chromium can be used: PW_CHROMIUM=/path/to/chrome.
const executablePath = process.env.PW_CHROMIUM;
const launchOptions = executablePath ? { executablePath } : {};

const DESK_SPECS = /desk-.*\.spec\.ts$/;

export default defineConfig({
  testDir: 'e2e',
  fullyParallel: true,
  forbidOnly: Boolean(process.env.CI),
  retries: process.env.CI ? 1 : 0,
  reporter: process.env.CI ? [['list'], ['html', { open: 'never' }]] : 'list',
  use: {
    baseURL: 'http://localhost:4173',
    trace: 'retain-on-failure',
    screenshot: 'only-on-failure',
    launchOptions,
  },
  projects: [
    { name: 'desktop', testIgnore: DESK_SPECS, use: { ...devices['Desktop Chrome'], viewport: { width: 1280, height: 860 }, launchOptions } },
    { name: 'phone', testIgnore: DESK_SPECS, use: { ...devices['Desktop Chrome'], viewport: { width: 375, height: 812 }, hasTouch: true, launchOptions } },
    // Azm Desk (the Tauri window's front end): its own build, served on 4174, with a fake Tauri bridge (e2e/fixtures/desk.ts).
    {
      name: 'desk',
      testMatch: DESK_SPECS,
      use: { ...devices['Desktop Chrome'], baseURL: 'http://localhost:4174', viewport: { width: 1366, height: 768 }, permissions: ['clipboard-read', 'clipboard-write'], launchOptions },
    },
  ],
  webServer: [
    {
      command: 'npm run build && npm run preview',
      url: 'http://localhost:4173',
      reuseExistingServer: !process.env.CI,
      timeout: 120_000,
      // The coach's Nutrition tab is behind a build switch; only this test build turns it on.
      env: { ...env, VITE_NUTRITION: 'on' },
    },
    {
      command: 'npm run build:desk && npx vite preview --mode desk --outDir dist-desk --port 4174 --strictPort',
      url: 'http://localhost:4174',
      reuseExistingServer: !process.env.CI,
      timeout: 120_000,
      env,
    },
  ],
});
