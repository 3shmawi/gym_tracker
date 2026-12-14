// The window's side of the reader: checks the size first, then hands the file
// to the worker and waits for its answer.
import { MAX_FILE_BYTES, tableSource, type ReadErrorCode, type SourceDb } from './source';
import type { WorkerAnswer } from './worker';

export type ReadOutcome = { ok: true; db: SourceDb } | { ok: false; code: ReadErrorCode };

/** Reads one picked file. Never throws: every failure is a typed code. */
export async function readAccessFile(file: Pick<File, 'size' | 'arrayBuffer'>): Promise<ReadOutcome> {
  if (file.size === 0) return { ok: false, code: 'empty' };
  if (file.size > MAX_FILE_BYTES) return { ok: false, code: 'too_big' };
  let buffer: ArrayBuffer;
  try {
    buffer = await file.arrayBuffer();
  } catch {
    return { ok: false, code: 'corrupt' };
  }
  return new Promise<ReadOutcome>((resolve) => {
    let worker: Worker;
    try {
      worker = new Worker(new URL('./worker.ts', import.meta.url), { type: 'module' });
    } catch {
      resolve({ ok: false, code: 'corrupt' });
      return;
    }
    const done = (outcome: ReadOutcome): void => {
      worker.terminate();
      resolve(outcome);
    };
    worker.onmessage = (event: MessageEvent<WorkerAnswer>) => {
      const answer = event.data;
      done(answer.ok ? { ok: true, db: tableSource(answer.tables) } : { ok: false, code: answer.code });
    };
    worker.onerror = () => {
      done({ ok: false, code: 'corrupt' });
    };
    worker.postMessage(buffer, [buffer]);
  });
}
