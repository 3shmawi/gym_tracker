/// <reference types="vite/client" />

interface ImportMetaEnv {
  /** 'desk' for the Windows app build (`vite build --mode desk`), otherwise the web dashboard. */
  readonly VITE_SHELL?: 'web' | 'desk';
}

interface ImportMeta {
  readonly env: ImportMetaEnv;
}
