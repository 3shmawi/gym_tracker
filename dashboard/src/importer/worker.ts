// The Web Worker that reads the Access file, so the window never blocks.
// It receives the file's ArrayBuffer (transferred), and answers with the tables
// as plain values, or with a typed error code (read.ts). Same-origin module
// worker: the desk CSP's `script-src 'self'` covers it (docs/security.md).
import './bufferShim';
import { readAccess, type ReadResult } from './read';

export type WorkerAnswer = ReadResult;

const scope = self as unknown as { postMessage: (message: WorkerAnswer) => void; onmessage: ((event: MessageEvent<ArrayBuffer>) => void) | null };

scope.onmessage = (event) => {
  let answer: WorkerAnswer;
  try {
    answer = readAccess(new Uint8Array(event.data));
  } catch {
    answer = { ok: false, code: 'corrupt' };
  }
  scope.postMessage(answer);
};
