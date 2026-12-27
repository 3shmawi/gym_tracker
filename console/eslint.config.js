import js from '@eslint/js';
import tseslint from 'typescript-eslint';

export default tseslint.config(
  { ignores: ['dist/', 'public/', 'node_modules/', 'e2e/.build/', 'test-results/', 'playwright-report/', 'shots/'] },
  js.configs.recommended,
  ...tseslint.configs.strictTypeChecked,
  {
    languageOptions: {
      parserOptions: { projectService: true, tsconfigRootDir: import.meta.dirname },
    },
    rules: {
      // Untrusted text is never parsed as HTML.
      'no-restricted-properties': [
        'error',
        { property: 'innerHTML', message: 'Render text with JSX; never parse HTML.' },
        { property: 'outerHTML', message: 'Render text with JSX; never parse HTML.' },
        { property: 'insertAdjacentHTML', message: 'Render text with JSX; never parse HTML.' },
      ],
      'no-eval': 'error',
      'no-implied-eval': 'error',
      '@typescript-eslint/restrict-template-expressions': ['error', { allowNumber: true }],
    },
  },
  {
    // The session token and everything private stay in memory.
    files: ['src/**'],
    rules: {
      'no-console': 'error',
      'no-restricted-globals': ['error', 'localStorage', 'sessionStorage', 'indexedDB'],
      'no-restricted-syntax': [
        'error',
        { selector: "JSXAttribute[name.name='dangerouslySetInnerHTML']", message: 'Never inject HTML.' },
        { selector: "JSXAttribute[name.name='style']", message: 'The CSP blocks style attributes: use a class.' },
        { selector: 'MemberExpression[property.name=/^(localStorage|sessionStorage|indexedDB|cookie)$/]', message: 'Nothing is stored: core/prefs.ts keeps only theme and language.' },
      ],
    },
  },
  {
    files: ['src/core/prefs.ts'],
    rules: { 'no-restricted-syntax': 'off' },
  },
  {
    // Tests may assert what they set up themselves.
    files: ['test/**', 'e2e/**'],
    rules: {
      '@typescript-eslint/no-non-null-assertion': 'off',
      '@typescript-eslint/no-confusing-void-expression': 'off',
      '@typescript-eslint/no-misused-spread': 'off',
    },
  },
  {
    files: ['eslint.config.js', 'scripts/**/*.mjs'],
    extends: [tseslint.configs.disableTypeChecked],
    languageOptions: { globals: { process: 'readonly', console: 'readonly', URL: 'readonly', Buffer: 'readonly' } },
  },
);
