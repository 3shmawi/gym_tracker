// The server's real handler, bundled for Node by global-setup.ts.
import { fileURLToPath } from 'node:url';

export interface Deps {
  enabled(): boolean;
  adminToken(): string | undefined;
  rpc(name: string, args: Record<string, unknown>): Promise<unknown>;
  sendMail(mail: unknown): Promise<string | null>;
  mailReady(): boolean;
  now(): number;
  randomBytes(n: number): Uint8Array;
}

export interface Handler {
  handleOwner(req: Request, deps: Deps): Promise<Response>;
}

export const BUNDLE = fileURLToPath(new URL('../.build/handler.mjs', import.meta.url));

export const loadHandler = (): Promise<Handler> => import(BUNDLE) as Promise<Handler>;
