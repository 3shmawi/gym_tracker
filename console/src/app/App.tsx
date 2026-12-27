import { browserSupportsWebAuthn } from '@simplewebauthn/browser';
import { useEffect, useLayoutEffect, useState } from 'preact/hooks';
import { loadPrefs, savePrefs, type Prefs, type Theme } from '../core/prefs.ts';
import { endSession, sessionLeft, sessionToken } from '../core/session.ts';
import { DICTIONARIES, LangContext } from '../i18n/index.ts';
import { Done, Expired, Off, Unsupported, WrongAddress } from '../screens/Notices.tsx';
import { Recovery } from '../screens/Recovery.tsx';
import { Security } from '../screens/Security.tsx';
import { Setup } from '../screens/Setup.tsx';
import { SignIn } from '../screens/SignIn.tsx';
import { Center, type Toggles } from '../ui/frame.tsx';
import { Icon } from '../ui/icons.tsx';

/** The URL never changes and never carries any of this. */
type View =
  | { name: 'signin'; signedOut?: boolean }
  | { name: 'recovery' }
  | { name: 'setup'; recovery: boolean }
  | { name: 'done'; recovery: boolean }
  | { name: 'security' }
  | { name: 'expired'; enrol: boolean }
  | { name: 'off' };

const darkQuery = () => window.matchMedia('(prefers-color-scheme: dark)');

export function App({ wrongAddress }: { wrongAddress: boolean }) {
  const [prefs, setPrefs] = useState<Prefs>(loadPrefs);
  const [systemDark, setSystemDark] = useState(() => darkQuery().matches);
  const [view, setView] = useState<View>({ name: 'signin' });
  const [online, setOnline] = useState(navigator.onLine);
  const [now, setNow] = useState(Date.now());
  const theme: Theme = prefs.theme ?? (systemDark ? 'dark' : 'light');
  const t = DICTIONARIES[prefs.lang];

  useLayoutEffect(() => {
    const root = document.documentElement;
    root.lang = prefs.lang;
    root.dir = prefs.lang === 'ar' ? 'rtl' : 'ltr';
    root.dataset.theme = theme;
    document.title = `${t.appName} · ${t.console}`;
  }, [prefs.lang, theme]);

  useEffect(() => {
    const query = darkQuery();
    const scheme = () => { setSystemDark(query.matches); };
    const network = () => { setOnline(navigator.onLine); };
    // Leaving the page (or going into the back-forward cache) signs out: a page
    // brought back has nothing private left.
    const leave = () => {
      endSession();
      setView({ name: 'signin' });
    };
    const restore = (event: PageTransitionEvent) => {
      if (event.persisted) leave();
    };
    query.addEventListener('change', scheme);
    window.addEventListener('online', network);
    window.addEventListener('offline', network);
    window.addEventListener('pagehide', leave);
    window.addEventListener('pageshow', restore);
    return () => {
      query.removeEventListener('change', scheme);
      window.removeEventListener('online', network);
      window.removeEventListener('offline', network);
      window.removeEventListener('pagehide', leave);
      window.removeEventListener('pageshow', restore);
    };
  }, []);

  // The wall clock decides, not the timer: a hidden or sleeping tab is checked
  // as soon as it is looked at.
  useEffect(() => {
    if (view.name !== 'security') return;
    const check = () => {
      setNow(Date.now());
      if (sessionToken() === null || sessionLeft() <= 0) {
        endSession();
        setView({ name: 'expired', enrol: false });
      }
    };
    check();
    const timer = window.setInterval(check, 1000);
    document.addEventListener('visibilitychange', check);
    window.addEventListener('focus', check);
    return () => {
      window.clearInterval(timer);
      document.removeEventListener('visibilitychange', check);
      window.removeEventListener('focus', check);
    };
  }, [view.name]);

  function update(next: Prefs) {
    savePrefs(next);
    setPrefs(next);
  }
  const toggles: Toggles = {
    theme,
    onLang: () => { update({ ...prefs, lang: prefs.lang === 'ar' ? 'en' : 'ar' }); },
    onTheme: () => { update({ ...prefs, theme: theme === 'dark' ? 'light' : 'dark' }); },
  };
  const offline = !online && (
    <div class="offline" role="status" data-testid="offline">
      <Icon name="off" />
      <span>{t.offlineBanner}</span>
    </div>
  );
  const gone = (error: 'no_session' | 'not_found') => {
    endSession();
    setView(error === 'not_found' ? { name: 'off' } : { name: 'expired', enrol: view.name === 'setup' });
  };
  const signIn = () => { setView({ name: 'signin' }); };
  const off = () => { gone('not_found'); };

  function screen() {
    if (wrongAddress) return <WrongAddress />;
    if (!browserSupportsWebAuthn()) return <Unsupported />;
    switch (view.name) {
      case 'signin':
        return <SignIn notice={view.signedOut === true} onSignedIn={() => { setView({ name: 'security' }); }} onRecovery={() => { setView({ name: 'recovery' }); }} onOff={off} />;
      case 'recovery':
        return <Recovery onRedeemed={(recovery) => { setView({ name: 'setup', recovery }); }} onBack={signIn} onOff={off} />;
      case 'setup':
        return <Setup recovery={view.recovery} onDone={() => { setView({ name: 'done', recovery: view.recovery }); }} onCancel={signIn} onGone={gone} />;
      case 'done':
        return <Done recovery={view.recovery} onSignIn={signIn} />;
      case 'expired':
        return <Expired enrol={view.enrol} onNext={() => { setView(view.enrol ? { name: 'recovery' } : { name: 'signin' }); }} onSignIn={signIn} />;
      case 'off':
        return <Off onRetry={signIn} />;
      case 'security':
        return null;
    }
  }

  return (
    <LangContext.Provider value={prefs.lang}>
      {view.name === 'security' && !wrongAddress ? (
        <Security toggles={toggles} banner={offline} left={sessionToken() === null ? 0 : sessionLeft(now)} onSignedOut={() => { setView({ name: 'signin', signedOut: true }); }} onGone={gone} />
      ) : (
        // A new card for each screen, so that no field keeps its text.
        <Center key={view.name} toggles={toggles} banner={offline} wide={view.name === 'setup'}>
          {screen()}
        </Center>
      )}
    </LangContext.Provider>
  );
}
