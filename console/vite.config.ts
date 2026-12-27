import preact from '@preact/preset-vite';
import { defineConfig, loadEnv, type Plugin } from 'vite';
import { headersFile } from './build/headers.ts';
import { parseSupabaseUrl } from './src/core/config.ts';

// Writes dist/_headers with a CSP that reaches the console's one function and
// nothing else. The build fails without a valid project address.
function securityHeaders(supabaseUrl: string): Plugin {
  return {
    name: 'azm-security-headers',
    apply: 'build',
    generateBundle() {
      this.emitFile({ type: 'asset', fileName: '_headers', source: headersFile(supabaseUrl) });
    },
  };
}

export default defineConfig(({ command, mode }) => {
  const url = process.env.VITE_SUPABASE_URL ?? loadEnv(mode, process.cwd(), 'VITE_').VITE_SUPABASE_URL;
  return {
    plugins: [preact(), command === 'build' && securityHeaders(parseSupabaseUrl(url))],
    build: {
      // No inline script and no data: URI: the CSP allows neither.
      modulePreload: { polyfill: false },
      assetsInlineLimit: 0,
      sourcemap: false,
      target: 'es2022',
    },
    server: { port: 5174, strictPort: true },
  };
});
