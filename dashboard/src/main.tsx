import './styles/app.css';

// The build picks one shell (vite.config.ts → VITE_SHELL); the other is left out of the bundle.
if (import.meta.env.VITE_SHELL === 'desk') {
  void import('./desk/main').then((m) => {
    m.start();
  });
} else {
  void import('./app/webMain').then((m) => {
    m.start();
  });
}
