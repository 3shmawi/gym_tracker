import type { ErrorEvent } from '@sentry/browser';
import * as Sentry from '@sentry/browser';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { captureException, initMonitoring, scrubEvent } from '../src/desk/monitoring';

vi.mock('@sentry/browser', () => ({
  init: vi.fn(),
  captureException: vi.fn(),
  eventFiltersIntegration: vi.fn(() => ({ name: 'EventFilters' })),
  functionToStringIntegration: vi.fn(() => ({ name: 'FunctionToString' })),
  browserApiErrorsIntegration: vi.fn(() => ({ name: 'BrowserApiErrors' })),
  globalHandlersIntegration: vi.fn(() => ({ name: 'GlobalHandlers' })),
  linkedErrorsIntegration: vi.fn(() => ({ name: 'LinkedErrors' })),
  dedupeIntegration: vi.fn(() => ({ name: 'Dedupe' })),
}));

const DSN = 'https://0123456789abcdef0123456789abcdef@o1.ingest.de.sentry.io/42';
const KEY = 'sb_publishable_' + 'a'.repeat(28);

function event(): ErrorEvent {
  return {
    type: undefined,
    message: 'Call 01012345678 or ٠١٠١٢٣٤٥٦٧٨ or a@b.com',
    request: { url: 'tauri://localhost/?code=ABCD1234', headers: { a: 'b' } },
    user: { id: '1', ip_address: '1.2.3.4' },
    extra: { pin: '1234' },
    breadcrumbs: [{ message: 'click' }],
    server_name: 'pc-1',
    contexts: { custom: { secret: 1 }, os: { name: 'Windows' }, browser: { name: 'WebView2' }, runtime: {}, app: {}, device: {}, culture: { locale: 'ar' } },
    exception: {
      values: [
        {
          type: 'Error',
          value: `bad ${KEY} for 01012345678 mail me@x.org`,
          stacktrace: { frames: [{ filename: 'tauri://localhost/assets/a.js?code=ABCD1234#top', abs_path: 'tauri://localhost/assets/a.js?code=ABCD1234' }] },
        },
      ],
    },
  };
}

describe('scrubEvent', () => {
  it('removes request, user, extra, breadcrumbs and server name', () => {
    const out = scrubEvent(event());
    expect(out).not.toBeNull();
    for (const key of ['request', 'user', 'extra', 'breadcrumbs', 'server_name']) expect(out).not.toHaveProperty(key);
  });
  it('keeps only the allowed contexts', () => {
    expect(Object.keys(scrubEvent(event())?.contexts ?? {}).sort()).toEqual(['app', 'browser', 'device', 'os', 'runtime']);
  });
  it('scrubs phones, Arabic digits, emails and keys in message and exception values', () => {
    const out = scrubEvent(event());
    expect(out?.message).toBe('Call <n> or <n> or <email>');
    const value = out?.exception?.values?.[0]?.value ?? '';
    expect(value).toBe('bad <token> for <n> mail <email>');
    expect(JSON.stringify(out)).not.toMatch(/0101234|a@b\.com|me@x\.org|aaaaaaaa/);
  });
  it('removes a door check-in code (azm-checkin:...) from every message, whatever its length', () => {
    const code = 'K7QX2MK7QX2MK7QX';
    const out = scrubEvent({ ...event(), message: `scan azm-checkin:${code} failed`, exception: { values: [{ type: 'Error', value: `bad AZM-CHECKIN:${code.toLowerCase()}!` }] } });
    expect(out?.message).toBe('scan <code> failed');
    expect(out?.exception?.values?.[0]?.value).toBe('bad <code>!');
    expect(JSON.stringify(out)).not.toMatch(/K7QX2M/i);
  });
  it('strips query strings and fragments from frame file names', () => {
    const frame = scrubEvent(event())?.exception?.values?.[0]?.stacktrace?.frames?.[0];
    expect(frame?.filename).toBe('tauri://localhost/assets/a.js');
    expect(frame?.abs_path).toBe('tauri://localhost/assets/a.js');
  });
  it('does not mutate its input', () => {
    const input = event();
    scrubEvent(input);
    expect(input.user).toBeDefined();
    expect(input.exception?.values?.[0]?.value).toContain(KEY);
  });
  it('returns null instead of throwing on a hostile event', () => {
    const bad = event();
    Object.defineProperty(bad, 'contexts', {
      get() {
        throw new Error('nope');
      },
      enumerable: true,
    });
    expect(scrubEvent(bad)).toBeNull();
    const notArray = { ...event(), exception: { values: 5 } } as unknown as ErrorEvent;
    expect(() => scrubEvent(notArray)).not.toThrow();
  });
});

describe('initMonitoring', () => {
  beforeEach(() => {
    vi.mocked(Sentry.init).mockClear();
    vi.mocked(Sentry.captureException).mockClear();
  });
  it('does nothing without a DSN, and captureException stays silent', () => {
    initMonitoring({ dsn: null, release: 'azm-desk@1.0.0' });
    captureException(new Error('x'), 'pairing');
    expect(Sentry.init).not.toHaveBeenCalled();
    expect(Sentry.captureException).not.toHaveBeenCalled();
  });
  it('does nothing in dev even with a DSN', () => {
    initMonitoring({ dsn: DSN, release: 'azm-desk@1.0.0' });
    expect(Sentry.init).not.toHaveBeenCalled();
  });
  it('starts with every data category off (production)', () => {
    vi.stubEnv('DEV', false);
    try {
      initMonitoring({ dsn: DSN, release: 'azm-desk@1.0.0' });
      expect(Sentry.init).toHaveBeenCalledTimes(1);
      const options = vi.mocked(Sentry.init).mock.calls[0]?.[0];
      expect(options?.dsn).toBe(DSN);
      expect(options?.release).toBe('azm-desk@1.0.0');
      expect(options?.defaultIntegrations).toBe(false);
      expect(options?.tracesSampleRate).toBe(0);
      expect(options?.beforeBreadcrumb?.({ message: 'x' }, undefined)).toBeNull();
      expect(options?.beforeSend).toBe(scrubEvent);
      expect(options?.dataCollection).toEqual({
        userInfo: false,
        cookies: false,
        httpHeaders: false,
        httpBodies: [],
        urlQueryParams: false,
        graphQL: { document: false, variables: false },
        genAI: { inputs: false, outputs: false },
        mcp: { inputs: false, outputs: false },
        databaseQueryData: false,
        queues: false,
        stackFrameVariables: false,
        frameContextLines: 0,
      });
      const error = new Error('x');
      captureException(error, 'pairing');
      expect(Sentry.captureException).toHaveBeenCalledWith(error, { tags: { where: 'pairing' } });
    } finally {
      vi.unstubAllEnvs();
    }
  });
});
