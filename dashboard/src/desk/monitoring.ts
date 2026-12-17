// Error reporting of Azm Desk (Sentry, errors only). Nothing but an error's type, its
// scrubbed message and its stack goes out: no breadcrumbs, no request data, no user,
// no input values. Off in dev and when no DSN was built in.
// docs/features/desk.md → "Monitoring (Sentry)", docs/designs/gym_desk.md §6.13.
import * as Sentry from '@sentry/browser';
import type { ErrorEvent, ExhaustiveDataCollection } from '@sentry/browser';

let active = false;

const KEEP_CONTEXTS: ReadonlySet<string> = new Set(['os', 'browser', 'runtime', 'app', 'device']);
const EMAIL = /[^\s@]+@[^\s@]+\.[^\s@]+/g;
/** The door check-in QR's payload (`azm-checkin:<code>`): the code is what lets someone check in, so it never leaves the PC. */
const CHECKIN_CODE = /azm-checkin:[A-Za-z0-9]*/gi;
const DIGITS = /[0-9٠-٩]{5,}/g;
const TOKEN = /[A-Za-z0-9_-]{20,}/g;

/** Phones, emails and keys never leave the PC: replaced in every message. */
function scrubText(text: string): string {
  return text.replace(CHECKIN_CODE, '<code>').replace(EMAIL, '<email>').replace(DIGITS, '<n>').replace(TOKEN, '<token>');
}

const noQuery = (url: string): string => url.replace(/[?#].*$/s, '');

/**
 * Removes request, user, extra, breadcrumbs and server name, keeps only the
 * device-ish contexts, and scrubs messages and file names. Pure; returns null (the
 * event is dropped) rather than throw.
 */
export function scrubEvent(event: ErrorEvent): ErrorEvent | null {
  try {
    const out: ErrorEvent = { ...event };
    delete out.request;
    delete out.user;
    delete out.extra;
    delete out.breadcrumbs;
    delete out.server_name;
    if (event.contexts !== undefined) {
      out.contexts = Object.fromEntries(Object.entries(event.contexts).filter(([name]) => KEEP_CONTEXTS.has(name)));
    }
    if (typeof event.message === 'string') out.message = scrubText(event.message);
    if (event.exception?.values !== undefined) {
      out.exception = {
        ...event.exception,
        values: event.exception.values.map((value) => {
          const next = { ...value };
          if (typeof value.value === 'string') next.value = scrubText(value.value);
          if (value.stacktrace?.frames !== undefined) {
            next.stacktrace = {
              ...value.stacktrace,
              frames: value.stacktrace.frames.map((frame) => {
                const f = { ...frame };
                if (typeof frame.filename === 'string') f.filename = noQuery(frame.filename);
                if (typeof frame.abs_path === 'string') f.abs_path = noQuery(frame.abs_path);
                return f;
              }),
            };
          }
          return next;
        }),
      };
    }
    return out;
  } catch {
    return null;
  }
}

/** Every category off (checked against the SDK's own list at compile time). */
const NOTHING = {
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
} satisfies ExhaustiveDataCollection;

/** Starts Sentry. Does nothing without a DSN or in dev. */
export function initMonitoring({ dsn, release }: { readonly dsn: string | null; readonly release: string }): void {
  if (dsn === null || import.meta.env.DEV) return;
  Sentry.init({
    dsn,
    release,
    environment: 'production',
    defaultIntegrations: false,
    integrations: [
      Sentry.eventFiltersIntegration(),
      Sentry.functionToStringIntegration(),
      Sentry.browserApiErrorsIntegration(),
      Sentry.globalHandlersIntegration(),
      Sentry.linkedErrorsIntegration(),
      Sentry.dedupeIntegration(),
    ],
    sampleRate: 1,
    tracesSampleRate: 0,
    sendClientReports: false,
    dataCollection: NOTHING,
    beforeBreadcrumb: () => null,
    beforeSend: scrubEvent,
  });
  active = true;
}

/** Reports an unexpected error. `where` is a fixed snake_case place name from our code, never data. */
export function captureException(error: unknown, where: string): void {
  if (!active) return;
  Sentry.captureException(error, { tags: { where } });
}
