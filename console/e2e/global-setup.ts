import { fileURLToPath } from 'node:url';
import { build } from 'vite';
import { SUPABASE_URL } from './fixtures/env.ts';

const at = (path: string) => fileURLToPath(new URL(path, import.meta.url));

/** The site as it ships, and owner_api's handler as it is in supabase/. */
export default async function globalSetup(): Promise<void> {
  process.env.VITE_SUPABASE_URL = SUPABASE_URL;
  await build({ root: at('..'), configFile: at('../vite.config.ts'), logLevel: 'warn' });
  await build({
    configFile: false,
    root: at('..'),
    logLevel: 'warn',
    publicDir: false,
    build: {
      ssr: at('../../supabase/functions/owner_api/handler.ts'),
      outDir: at('.build'),
      emptyOutDir: true,
      // Outside console/: the bare import resolves from the bundle's folder to console/node_modules.
      rolldownOptions: { external: ['@simplewebauthn/server'], // The handler logs one fixed word per request: not in the test output.
        output: { entryFileNames: 'handler.mjs', banner: 'const console = { log() {} };' } },
    },
  });
}
