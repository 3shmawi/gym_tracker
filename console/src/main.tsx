import { render } from 'preact';
import { App } from './app/App.tsx';
import { parseSupabaseUrl } from './core/config.ts';
import { rightAddress } from './core/origin.ts';
import './styles/tokens.css';
import './styles/app.css';

parseSupabaseUrl(import.meta.env.VITE_SUPABASE_URL);
const root = document.getElementById('app');
if (root) {
  // CI checks that this build, and no other, carries the marker.
  root.dataset.app = 'AZM_OWNER_CONSOLE';
  render(<App wrongAddress={!rightAddress(window.location.origin, import.meta.env.DEV)} />, root);
}
