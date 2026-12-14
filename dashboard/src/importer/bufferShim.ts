// mdb-reader needs Node's `Buffer` and its crypto dependencies expect a
// `process` object; a browser worker has neither. The `buffer` package (the
// trailing slash makes the bundler take the npm package, not a Node built-in
// stub) provides Buffer, and a few harmless `process` fields cover the rest.
// Import this file first in the worker.
import { Buffer } from 'buffer/';

const scope = globalThis as { Buffer?: unknown; process?: unknown };
scope.Buffer ??= Buffer;
scope.process ??= {
  browser: true,
  env: {},
  version: '',
  versions: {},
  nextTick: (fn: (...args: unknown[]) => void, ...args: unknown[]): void => {
    queueMicrotask(() => {
      fn(...args);
    });
  },
};
