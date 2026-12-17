import { defineConfig, loadEnv, type Plugin } from 'vite';
import preact from '@preact/preset-vite';
import { parseConfig } from './src/core/config';
import { fileURLToPath } from 'node:url';
import { mkdirSync, rmSync, writeFileSync } from 'node:fs';
import { deskGenConfig } from './build/deskConfig';
import { headersFile } from './build/headers';

// Writes dist/_headers with a CSP that allows only our Supabase project (and,
// when set, the exercise pictures' Cloudinary path).
// The build fails when the Supabase settings are missing or not publishable.
function securityHeaders(supabaseUrl: string, turnstile: boolean, cloudinaryCloudName: string | null): Plugin {
  return {
    name: 'azm-security-headers',
    apply: 'build',
    generateBundle() {
      this.emitFile({ type: 'asset', fileName: '_headers', source: headersFile({ supabaseUrl, turnstile, cloudinaryCloudName }) });
    },
  };
}

// Desk build: Tauri reads the per-build CSP from this generated file
// (`tauri build --config src-tauri/desk.gen.conf.json`). It is git-ignored.
// A release build also gets its version from AZM_DESK_VERSION (build/deskConfig.ts).
function deskConfig(supabaseUrl: string, sentryDsn: string | null): Plugin {
  return {
    name: 'azm-desk-config',
    apply: 'build',
    closeBundle() {
      mkdirSync('src-tauri', { recursive: true });
      writeFileSync('src-tauri/desk.gen.conf.json', `${JSON.stringify(deskGenConfig(supabaseUrl, process.env.AZM_DESK_VERSION, sentryDsn), null, 2)}\n`);
    },
  };
}

// Web build only: the web app manifest (home-screen install, needed by iOS for Web Push)
// is linked from index.html. The files in public/ (manifest, sw.js, icon-512.png) are
// copied by Vite into both builds, so the desk build removes them again: the desk
// shell has no service worker and no manifest (scripts/check_dist.mjs checks both).
const WEB_ONLY_FILES = ['sw.js', 'manifest.webmanifest', 'icon-512.png'];

function webPwa(shell: 'web' | 'desk'): Plugin {
  return {
    name: 'azm-web-pwa',
    transformIndexHtml() {
      return shell === 'web' ? [{ tag: 'link', attrs: { rel: 'manifest', href: '/manifest.webmanifest' }, injectTo: 'head' as const }] : [];
    },
    closeBundle() {
      if (shell !== 'desk') return;
      for (const name of WEB_ONLY_FILES) rmSync(`dist-desk/${name}`, { force: true });
    },
  };
}

export default defineConfig(({ mode }) => {
  const env = { ...loadEnv(mode, process.cwd(), 'VITE_'), ...pick(process.env) };
  const shell = mode === 'desk' ? 'desk' : 'web';
  const config = parseConfig(env, shell);
  return {
    plugins: [
      preact(),
      webPwa(shell),
      shell === 'desk' ? deskConfig(config.supabaseUrl, config.sentryDsn) : securityHeaders(config.supabaseUrl, config.turnstileSiteKey !== null, config.cloudinaryCloudName),
    ],
    resolve: { alias: { '@desk-shared': fileURLToPath(new URL('../supabase/functions/_shared/desk', import.meta.url)) } },
    define: { 'import.meta.env.VITE_SHELL': JSON.stringify(shell) },
    build: {
      outDir: shell === 'desk' ? 'dist-desk' : 'dist',
      // No inline script: the CSP has no 'unsafe-inline'.
      modulePreload: { polyfill: false },
      // No data: URIs (img-src/font-src are 'self' only).
      assetsInlineLimit: 0,
      sourcemap: false,
      target: 'es2022',
    },
    // The desk imports the server's shared rules (supabase/functions/_shared/desk), outside the project root.
    server: { port: 5173, strictPort: true, fs: { allow: ['..'] } },
    preview: { port: 4173, strictPort: true },
  };
});

function pick(source: NodeJS.ProcessEnv): Record<string, string> {
  const out: Record<string, string> = {};
  for (const [k, v] of Object.entries(source)) if (k.startsWith('VITE_') && typeof v === 'string') out[k] = v;
  return out;
}
