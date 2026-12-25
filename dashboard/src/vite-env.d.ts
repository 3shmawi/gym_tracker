/// <reference types="vite/client" />

interface ImportMetaEnv {
  /** 'desk' for the Windows app build (`vite build --mode desk`), otherwise the web dashboard. */
  readonly VITE_SHELL?: 'web' | 'desk';
  /** 'on' shows the coach's Nutrition tab (N1c). Off in the deployed builds until launch. */
  readonly VITE_NUTRITION?: string;
}

interface ImportMeta {
  readonly env: ImportMetaEnv;
}
