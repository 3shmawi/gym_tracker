// The console as the owner meets it: the built files with their real headers at
// the real address, the real server handler behind the real API address, and
// Chromium's virtual passkeys. Anything else asked for fails the test.
import { test as base, expect, type CDPSession, type Page, type Route } from '@playwright/test';
import { existsSync, readFileSync } from 'node:fs';
import { extname, join } from 'node:path';
import { randomBytes } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { API, SITE } from './env.ts';
import { FakeDb } from './fakeDb.ts';
import { loadHandler } from './handler.ts';

const DIST = fileURLToPath(new URL('../../dist/', import.meta.url));
const TYPES: Record<string, string> = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript', '.css': 'text/css', '.png': 'image/png', '.woff2': 'font/woff2' };

/** The `_headers` rules that match a path, as Cloudflare Pages applies them. */
function headersFor(path: string): Record<string, string> {
  const out: Record<string, string> = {};
  let applies = false;
  for (const line of readFileSync(join(DIST, '_headers'), 'utf8').split('\n')) {
    if (!line || line.startsWith('#')) continue;
    if (!line.startsWith(' ')) {
      applies = line.endsWith('*') ? path.startsWith(line.slice(0, -1)) : path === line;
    } else if (applies && !line.trim().startsWith('!')) {
      const colon = line.indexOf(':');
      out[line.slice(0, colon).trim()] = line.slice(colon + 1).trim();
    }
  }
  return out;
}

export interface Passkeys {
  cdp: CDPSession;
  /** A virtual authenticator that verifies the user. */
  add(transport: 'internal' | 'usb'): Promise<string>;
  remove(id: string): Promise<void>;
  /** Only the named authenticator answers the next prompts. */
  only(id: string): Promise<void>;
  /** The person cancels, or never touches it: the prompt fails. */
  refuse(id: string, refuse: boolean): Promise<void>;
}

export class Console {
  readonly db = new FakeDb();
  enabled = true;
  /** Answers instead of the handler, once per call until cleared. */
  override: ((route: Route, name: string) => Promise<void> | null) | null = null;
  readonly calls: string[] = [];
  readonly unexpected: string[] = [];
  readonly problems: string[] = [];
  keys!: Passkeys;

  constructor(readonly page: Page) {}

  /** Addresses the built site is served at. */
  readonly sites = new Set([SITE]);

  async serve(): Promise<void> {
    const handler = await loadHandler();
    await this.page.context().route('**/*', async (route) => {
      const request = route.request();
      const url = request.url();
      if (url.startsWith(API)) {
        const name = url.slice(API.length);
        this.calls.push(name);
        const other = this.override?.(route, name);
        if (other) return other;
        const headers = await request.allHeaders();
        const response = await handler.handleOwner(
          new Request(url, { method: request.method(), headers: Object.fromEntries(Object.entries(headers).filter(([k]) => !k.startsWith(':'))), body: request.postData() }),
          {
            enabled: () => this.enabled,
            adminToken: () => undefined,
            rpc: this.db.rpc,
            sendMail: () => Promise.resolve(null),
            mailReady: () => false,
            now: () => Date.now(),
            randomBytes: (n) => new Uint8Array(randomBytes(n)),
          },
        );
        // Without this header the browser hides the answer: CORS stays real.
        return route.fulfill({ status: response.status, headers: Object.fromEntries(response.headers), body: await response.text() });
      }
      if (this.sites.has(new URL(url).origin)) {
        const path = new URL(url).pathname;
        const file = join(DIST, path === '/' ? 'index.html' : path);
        if (!path.includes('..') && existsSync(file)) {
          return route.fulfill({ body: readFileSync(file), contentType: TYPES[extname(file)] ?? 'application/octet-stream', headers: headersFor(path) });
        }
      }
      this.unexpected.push(url);
      return route.abort();
    });
    this.page.on('console', (message) => {
      const text = message.text();
      if (/Content Security Policy|Content-Security-Policy|TrustedHTML|TrustedScript|Permissions.Policy/i.test(text)) this.problems.push(text);
    });
    this.page.on('pageerror', (error) => this.problems.push(error.message));
    await this.page.addInitScript(() => {
      document.addEventListener('securitypolicyviolation', (event) => console.log(`Content Security Policy violation: ${event.violatedDirective} ${event.blockedURI}`));
    });
  }

  async passkeys(): Promise<Passkeys> {
    const cdp = await this.page.context().newCDPSession(this.page);
    await cdp.send('WebAuthn.enable', { enableUI: false });
    const ids: string[] = [];
    const presence = (authenticatorId: string, enabled: boolean) => cdp.send('WebAuthn.setAutomaticPresenceSimulation', { authenticatorId, enabled });
    this.keys = {
      cdp,
      add: async (transport) => {
        const { authenticatorId } = await cdp.send('WebAuthn.addVirtualAuthenticator', {
          options: { protocol: 'ctap2', transport, hasResidentKey: true, hasUserVerification: true, isUserVerified: true, automaticPresenceSimulation: true },
        });
        ids.push(authenticatorId);
        return authenticatorId;
      },
      remove: async (authenticatorId) => {
        await cdp.send('WebAuthn.removeVirtualAuthenticator', { authenticatorId });
        ids.splice(ids.indexOf(authenticatorId), 1);
      },
      only: async (id) => {
        for (const other of ids) await presence(other, other === id);
      },
      refuse: async (id, refuse) => {
        await cdp.send('WebAuthn.setUserVerified', { authenticatorId: id, isUserVerified: !refuse });
      },
    };
    return this.keys;
  }

  async open(path = '/'): Promise<void> {
    await this.page.goto(SITE + path);
  }

  english = () => this.page.getByTestId('lang').click();
  h1 = () => this.page.locator('h1');
}

export const test = base.extend<{ owner: Console }>({
  owner: async ({ page }, use) => {
    const owner = new Console(page);
    await owner.serve();
    await use(owner);
    expect(owner.unexpected, 'requests to anywhere else').toEqual([]);
    expect(owner.problems, 'CSP violations and page errors').toEqual([]);
  },
});

export { expect };
