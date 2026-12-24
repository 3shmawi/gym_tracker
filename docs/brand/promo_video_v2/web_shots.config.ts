import { defineConfig } from '@playwright/test';
import base from '../../../../../dashboard/playwright.config';

// Real screens of the dashboard and Azm Desk for the promo (build.sh web). Same servers and fake backend as
// dashboard/e2e: no network, no real project, made-up people.
const cwd = `${import.meta.dirname}/../../../../../dashboard`;
const servers = (Array.isArray(base.webServer) ? base.webServer : []).map((s) => ({ ...s, cwd }));
export default defineConfig({ testDir: '.', testMatch: /web_shots\.spec\.ts$/, fullyParallel: true, workers: 3, timeout: 40_000, reporter: 'list', webServer: servers, use: { baseURL: 'http://localhost:4173', trace: 'off', launchOptions: { executablePath: '/opt/pw-browsers/chromium' }, deviceScaleFactor: 2 } });
