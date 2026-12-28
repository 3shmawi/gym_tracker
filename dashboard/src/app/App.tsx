import { useCallback, useEffect, useMemo, useRef, useState } from 'preact/hooks';
import type { AuthService, SignedIn } from '../auth/auth';
import type { Captcha } from '../auth/turnstile';
import type { Failure } from '../core/failure';
import { useOnline } from '../core/online';
import { loadPrefs, savePrefs, type Prefs } from '../core/prefs';
import type { GymsRepository, ManagedGym } from '../gyms/gyms';
import { I18nContext, makeI18n } from '../i18n';
import type { SignalSubscriber } from '../core/realtime';
import { SignalsContext } from '../core/signals';
import { GymPickerPage } from '../pages/GymPickerPage';
import type { ActivityRepository } from '../activity/activity';
import { DeskOwnerPage } from '../desk-owner/DeskOwnerPage';
import { TodayPage } from '../desk-owner/TodayPage';
import { FollowupPage } from '../desk-owner/FollowupPage';
import { MoneyPage } from '../desk-owner/MoneyPage';
import { AlertsPage } from '../desk-owner/AlertsPage';
import { AnnouncementsPage } from '../desk-owner/AnnouncementsPage';
import { RequestsPage } from '../desk-owner/RequestsPage';
import type { DeskOwnerRepository } from '../desk-owner/api';
import type { PushService } from '../desk-owner/push';
import type { CaptainInvitesRepository, MyCaptainInvite } from '../members/captainInvites';
import type { CoachingRepository } from '../coaching/coaching';
import type { FeesRepository } from '../coaching/fees';
import type { MessagesRepository } from '../coaching/messages';
import type { NutritionRepository } from '../coaching/nutrition';
import type { MembersRepository } from '../members/members';
import type { MediaRepository } from '../exercises/media';
import type { GymSectionsRepository } from '../exercises/gymSections';
import type { PlansRepository } from '../plans/plans';
import type { TemplatesRepository } from '../plans/templates';
import type { ProgressRepository } from '../progress/progress';
import type { BodyRepository } from '../members/body';
import type { GymSettingsRepository } from '../gyms/settings';
import { ActivityPage } from '../pages/ActivityPage';
import { ClientsPage } from '../pages/ClientsPage';
import { CoachWeekPage } from '../pages/CoachWeekPage';
import { SettingsPage } from '../pages/SettingsPage';
import { MealTemplatesPage } from '../pages/MealTemplatesPage';
import { TemplatesPage } from '../pages/TemplatesPage';
import { PlanPage } from '../pages/PlanPage';
import { AddCaptainPage } from '../pages/AddCaptainPage';
import { AddMembersPage } from '../pages/AddMembersPage';
import { CaptainInvitesPage } from '../pages/CaptainInvitesPage';
import { ExercisePage } from '../pages/ExercisePage';
import { ExerciseSectionsPage } from '../pages/ExerciseSectionsPage';
import { ExercisesPage } from '../pages/ExercisesPage';
import { MemberPage } from '../pages/MemberPage';
import { MembersPage } from '../pages/MembersPage';
import { SignInPage } from '../pages/SignInPage';
import { Shell, type ShellProps } from '../ui/Shell';
import { ErrorView, ForbiddenView, LoadingView, NoAccessView, NoGymView, NotFoundView, SessionEndedView } from '../ui/states';
import { landingOf } from '../gyms/permissions';
import { routeAllowed, landingRoute } from './access';
import { navigate, useRoute } from './router';

export interface AppServices {
  readonly auth: AuthService;
  readonly gyms: GymsRepository;
  /** Turnstile, when a site key is configured; otherwise null. */
  readonly captcha: Captcha | null;
  readonly members: MembersRepository;
  /** Captain email invites: the owner's and the invitee's side (migration 0030). */
  readonly captainInvites: CaptainInvitesRepository;
  /** A coach's side of online coaching: requests, the invite link, clients (migration 0054). */
  readonly coaching: CoachingRepository;
  /** The coach's side of the messages with a client (migration 0060). */
  readonly messages: MessagesRepository;
  /** The coach's side of the fees clients pay (migration 0062). */
  readonly fees: FeesRepository;
  /** The coach's side of nutrition (migration 0068); absent while the build switch `VITE_NUTRITION` is off. */
  readonly nutrition?: NutritionRepository | undefined;
  /** The bitmap for the middle of the QR: the gym's logo, else the app icon. */
  readonly loadLogo: (logoPath: string | null) => Promise<ImageBitmap | null>;
  /** Exercise pictures and videos (D2). */
  readonly media: MediaRepository;
  /** A gym's own exercise sections, exercises and moves (migration 0032). */
  readonly gymSections: GymSectionsRepository;
  /** Cloudinary cloud name of the picture library, or null (plain tiles). */
  readonly cloudName: string | null;
  /** Members' plans (D3). */
  readonly plans: PlansRepository;
  /** The gym's plan templates (D4). */
  readonly templates: TemplatesRepository;
  /** Members' progress (D5, views of migration 0012). */
  readonly progress: ProgressRepository;
  /** Members' body measurements (migration 0055), for a person with `members_body`. */
  readonly body: BodyRepository;
  /** Gym settings: name, logo, history after a membership ends (D5). */
  readonly gymSettings: GymSettingsRepository;
  /** Who changed what in the gym, owner only (migration 0031). */
  readonly activity: ActivityRepository;
  /** The front desk PC, owner side: status, pairing, lock, reports and alerts (migrations 0035, 0036). */
  readonly deskOwner: DeskOwnerRepository;
  /** Web Push of the owner's alerts (W7); null when no VAPID public key is configured. */
  readonly push?: PushService | null;
  /** Real-time signals of a gym (docs/designs/realtime.md); absent means the 30 s timer only. */
  readonly signals?: SignalSubscriber;
}

type Session =
  | { readonly state: 'checking' }
  | { readonly state: 'signed_out' }
  | { readonly state: 'ended' } // was signed in, then the session went away
  | { readonly state: 'signed_in'; readonly user: SignedIn };

type Gyms =
  | { readonly state: 'loading' }
  | { readonly state: 'failed'; readonly failure: Failure }
  | { readonly state: 'ready'; readonly gyms: readonly ManagedGym[] };

type Invites = { readonly state: 'loading' } | { readonly state: 'ready'; readonly list: readonly MyCaptainInvite[] };

export function App({ services }: { readonly services: AppServices }) {
  const [prefs, setPrefs] = useState<Prefs>(loadPrefs);
  const i18n = useMemo(() => makeI18n(prefs.lang), [prefs.lang]);
  const online = useOnline();
  const route = useRoute();
  const [session, setSession] = useState<Session>({ state: 'checking' });
  const [gyms, setGyms] = useState<Gyms>({ state: 'loading' });
  // Captain invites waiting for this person. A failed load counts as none (the gyms still load).
  const [invites, setInvites] = useState<Invites>({ state: 'loading' });
  // "Not now" on the invites page: hidden until the page is reloaded.
  const [notNow, setNotNow] = useState(false);
  // Set while the person signs out on purpose, so it isn't shown as "session ended".
  const signingOut = useRef(false);
  // Member requests waiting for the owner of the open gym (the number on the nav link). A failed or missing count shows nothing.
  const [openRequests, setOpenRequests] = useState<number | null>(null);

  // <html lang dir> and the theme follow the preferences.
  useEffect(() => {
    const root = document.documentElement;
    root.lang = prefs.lang;
    root.dir = i18n.dir;
    root.dataset.theme = prefs.theme;
    document.title = i18n.t('app.name');
    savePrefs(prefs);
  }, [prefs, i18n]);

  useEffect(() => {
    let alive = true;
    void services.auth.current().then((result) => {
      if (!alive) return;
      setSession(result.ok && result.value ? { state: 'signed_in', user: result.value } : { state: 'signed_out' });
    });
    const stop = services.auth.onSignedOut(() => {
      if (signingOut.current) return;
      setSession((s) => (s.state === 'signed_in' ? { state: 'ended' } : s));
    });
    return () => {
      alive = false;
      stop();
    };
  }, [services]);

  const loadGyms = useCallback(
    (user: SignedIn) => {
      setGyms({ state: 'loading' });
      setInvites({ state: 'loading' });
      void services.captainInvites.mine().then((result) => {
        setInvites({ state: 'ready', list: result.ok ? result.value : [] });
      });
      void services.gyms.managedGyms(user.userId).then((result) => {
        if (!result.ok && result.failure.kind === 'session_ended') {
          setSession({ state: 'ended' });
          return;
        }
        setGyms(result.ok ? { state: 'ready', gyms: result.value } : { state: 'failed', failure: result.failure });
      });
    },
    [services],
  );

  useEffect(() => {
    if (session.state === 'signed_in') loadGyms(session.user);
  }, [session, loadGyms]);

  // After a settings change: swap the list without the loading skeleton.
  const refreshGyms = useCallback(() => {
    if (session.state !== 'signed_in') return;
    void services.gyms.managedGyms(session.user.userId).then((result) => {
      if (result.ok) setGyms({ state: 'ready', gyms: result.value });
    });
  }, [services, session]);

  // After an answer: decline just drops the card; accept reloads the gyms and goes to the new one when no invite is left.
  const answered = useCallback(
    async (invite: MyCaptainInvite, accepted: boolean) => {
      if (session.state !== 'signed_in') return;
      const [mine, managed] = await Promise.all([services.captainInvites.mine(), accepted ? services.gyms.managedGyms(session.user.userId) : Promise.resolve(null)]);
      // A refused reload keeps the rest of the cards (minus this one).
      setInvites((current) => ({
        state: 'ready',
        list: mine.ok ? mine.value : current.state === 'ready' ? current.list.filter((i) => i.membershipId !== invite.membershipId) : [],
      }));
      if (managed?.ok) {
        setGyms({ state: 'ready', gyms: managed.value });
        const left = mine.ok ? mine.value.length : 1;
        const joined = managed.value.find((g) => g.id === invite.gymId);
        if (left === 0 && joined) navigate(landingRoute(joined), true);
      }
    },
    [services, session],
  );

  // The invites changed on the server (new terms): read them again, without the loading skeleton.
  const reloadInvites = useCallback(async () => {
    const mine = await services.captainInvites.mine();
    if (mine.ok) setInvites({ state: 'ready', list: mine.value });
  }, [services]);

  const signOut = useCallback(() => {
    signingOut.current = true;
    setNotNow(false);
    // Alerts on this phone end with the session (best effort, a few seconds at most).
    void (services.push?.release() ?? Promise.resolve()).then(() => services.auth.signOut()).then(() => {
      signingOut.current = false;
      setSession({ state: 'signed_out' });
      navigate({ name: 'sign_in' }, true);
    });
  }, [services]);

  // A manager of exactly one gym goes straight to it (not during render).
  const onlyGym =
    session.state === 'signed_in' && gyms.state === 'ready' && gyms.gyms.length === 1 && (route.name === 'home' || route.name === 'sign_in')
      ? gyms.gyms[0]
      : undefined;
  const onlyGymId = onlyGym?.id;
  useEffect(() => {
    if (onlyGym) navigate(landingRoute(onlyGym), true);
  }, [onlyGymId]);

  const countGymId = 'gymId' in route && session.state === 'signed_in' && gyms.state === 'ready' && gyms.gyms.some((g) => g.id === route.gymId && g.role === 'owner' && g.kind !== 'coach') ? route.gymId : null;
  const countRoute = route.name;
  useEffect(() => {
    setOpenRequests(null);
    if (countGymId === null || !online) return;
    let live = true;
    void services.deskOwner.requestsOpenCount(countGymId).then((result) => {
      if (live && result.ok) setOpenRequests(result.value);
    });
    return () => {
      live = false;
    };
  }, [countGymId, countRoute, online]);

  const shellBase: Omit<ShellProps, 'children' | 'gym' | 'gyms' | 'nav'> = {
    requestsOpen: openRequests,
    mealTemplates: services.nutrition !== undefined,
    prefs,
    onPrefs: setPrefs,
    online,
    email: session.state === 'signed_in' ? session.user.email : null,
    onSignOut: session.state === 'signed_in' ? signOut : null,
  };

  const content = (() => {
    if (session.state === 'checking') return <Shell {...shellBase}><LoadingView /></Shell>;
    if (session.state === 'ended') {
      return (
        <Shell {...shellBase}>
          <SessionEndedView onSignIn={() => { setSession({ state: 'signed_out' }); navigate({ name: 'sign_in' }, true); }} />
        </Shell>
      );
    }
    if (session.state === 'signed_out') {
      return (
        <Shell {...shellBase}>
          <SignInPage
            auth={services.auth}
            captcha={services.captcha}
            online={online}
            onSignedIn={(user) => {
              setSession({ state: 'signed_in', user });
              navigate({ name: 'home' }, true);
            }}
          />
        </Shell>
      );
    }
    if (gyms.state === 'loading' || invites.state === 'loading') return <Shell {...shellBase}><LoadingView /></Shell>;
    if (gyms.state === 'failed') {
      return <Shell {...shellBase}><ErrorView failure={gyms.failure} onRetry={() => { loadGyms(session.user); }} /></Shell>;
    }
    const list = gyms.gyms;
    if (invites.list.length > 0 && !notNow) {
      return (
        <Shell {...shellBase} gyms={list}>
          <CaptainInvitesPage invites={invites.list} hasGym={list.length > 0} captainInvites={services.captainInvites} online={online} onAnswered={answered} onStale={reloadInvites} onNotNow={() => { setNotNow(true); }} />
        </Shell>
      );
    }
    if (list.length === 0) return <Shell {...shellBase}><NoGymView onSignOut={signOut} /></Shell>;

    switch (route.name) {
      case 'home':
      case 'sign_in':
      case 'gyms': {
        if (onlyGymId) return <Shell {...shellBase}><LoadingView /></Shell>;
        return (
          <Shell {...shellBase} gyms={list}>
            <GymPickerPage gyms={list} onPick={(gym) => { navigate(landingRoute(gym)); }} />
          </Shell>
        );
      }
      case 'members':
      case 'member':
      case 'member_plan':
      case 'add_members':
      case 'settings':
      case 'activity':
      case 'desk':
      case 'today':
      case 'followup':
      case 'money':
      case 'alerts':
      case 'announcements':
      case 'requests':
      case 'coach_week':
      case 'templates':
      case 'meal_templates':
      case 'exercises':
      case 'exerciseSections':
      case 'exercise': {
        const gym = list.find((g) => g.id === route.gymId);
        if (!gym) {
          return (
            <Shell {...shellBase} gyms={list}>
              <ForbiddenView onPickAnother={() => { navigate({ name: 'gyms' }); }} onSignOut={signOut} />
            </Shell>
          );
        }
        // Nothing allowed at all: say so (no menu to open); a page not allowed is "not found".
        if (landingOf(gym) === 'none') {
          return (
            <Shell {...shellBase} gyms={list} gym={gym}>
              <NoAccessView onSignOut={signOut} />
            </Shell>
          );
        }
        if (!routeAllowed(route, gym) || (route.name === 'meal_templates' && !services.nutrition)) {
          return (
            <Shell {...shellBase} gyms={list} gym={gym} nav="none">
              <NotFoundView onHome={() => { navigate(landingRoute(gym)); }} />
            </Shell>
          );
        }
        switch (route.name) {
          case 'settings':
            return (
              <Shell {...shellBase} gyms={list} gym={gym} nav="settings">
                <SettingsPage key={gym.id} gym={gym} settings={services.gymSettings} loadLogo={services.loadLogo} online={online} onChanged={refreshGyms} coaching={services.coaching} />
              </Shell>
            );
          case 'desk':
            return (
              <Shell {...shellBase} gyms={list} gym={gym} nav="desk">
                <DeskOwnerPage key={gym.id} gym={gym} desk={services.deskOwner} online={online} />
              </Shell>
            );
          case 'today':
            return (
              <Shell {...shellBase} gyms={list} gym={gym} nav="today">
                <TodayPage key={gym.id} gym={gym} desk={services.deskOwner} online={online} />
              </Shell>
            );
          case 'followup':
            return (
              <Shell {...shellBase} gyms={list} gym={gym} nav="followup">
                <FollowupPage key={gym.id} gym={gym} desk={services.deskOwner} online={online} initialList={route.list} />
              </Shell>
            );
          case 'money':
            return (
              <Shell {...shellBase} gyms={list} gym={gym} nav="money">
                <MoneyPage key={gym.id} gym={gym} desk={services.deskOwner} online={online} from={route.from} to={route.to} />
              </Shell>
            );
          case 'alerts':
            return (
              <Shell {...shellBase} gyms={list} gym={gym} nav="alerts">
                <AlertsPage key={gym.id} gym={gym} desk={services.deskOwner} online={online} push={services.push ?? null} />
              </Shell>
            );
          case 'announcements':
            return (
              <Shell {...shellBase} gyms={list} gym={gym} nav="announcements">
                <AnnouncementsPage key={gym.id} gym={gym} desk={services.deskOwner} online={online} />
              </Shell>
            );
          case 'requests':
            return (
              <Shell {...shellBase} gyms={list} gym={gym} nav="requests">
                <RequestsPage key={gym.id} gym={gym} desk={services.deskOwner} online={online} onCount={setOpenRequests} />
              </Shell>
            );
          case 'coach_week':
            return (
              <Shell {...shellBase} gyms={list} gym={gym} nav="coach_week">
                <CoachWeekPage key={gym.id} gym={gym} coaching={services.coaching} fees={services.fees} push={services.push ?? null} online={online} />
              </Shell>
            );
          case 'activity':
            return (
              <Shell {...shellBase} gyms={list} gym={gym} nav="activity">
                <ActivityPage key={gym.id} gym={gym} activity={services.activity} members={services.members} online={online} />
              </Shell>
            );
          case 'templates':
            return (
              <Shell {...shellBase} gyms={list} gym={gym} nav="templates">
                <TemplatesPage gym={gym} templates={services.templates} online={online} />
              </Shell>
            );
          case 'meal_templates':
            return services.nutrition ? (
              <Shell {...shellBase} gyms={list} gym={gym} nav="meal_templates">
                <MealTemplatesPage key={gym.id} gym={gym} nutrition={services.nutrition} online={online} />
              </Shell>
            ) : null;
          case 'exercises':
          case 'exerciseSections':
          case 'exercise':
            return (
              <Shell {...shellBase} gyms={list} gym={gym} nav="exercises">
                {route.name === 'exercises' ? (
                  <ExercisesPage gym={gym} media={services.media} sections={services.gymSections} cloudName={services.cloudName} />
                ) : route.name === 'exerciseSections' ? (
                  <ExerciseSectionsPage gym={gym} sections={services.gymSections} online={online} />
                ) : (
                  <ExercisePage key={route.exerciseId} gym={gym} exerciseId={route.exerciseId} media={services.media} sections={services.gymSections} cloudName={services.cloudName} online={online} />
                )}
              </Shell>
            );
          default:
            return (
              <Shell {...shellBase} gyms={list} gym={gym} nav="members">
                {route.name === 'members' && gym.kind === 'coach' && <ClientsPage key={gym.id} gym={gym} coaching={services.coaching} messages={services.messages} fees={services.fees} loadLogo={services.loadLogo} />}
                {route.name === 'members' && gym.kind !== 'coach' && <MembersPage gym={gym} members={services.members} progress={services.progress} plans={services.plans} captainInvites={services.captainInvites} />}
                {route.name === 'member' && (
                  <MemberPage gym={gym} memberId={route.memberId} tab={route.tab} week={route.week} members={services.members} loadLogo={services.loadLogo} progressDeps={{ progress: services.progress, plans: services.plans, media: services.media, cloudName: services.cloudName }} captainInvites={services.captainInvites} coaching={services.coaching} messages={services.messages} fees={services.fees} {...(services.nutrition ? { nutrition: services.nutrition } : {})} body={services.body} />
                )}
                {route.name === 'member_plan' && (
                  <PlanPage gym={gym} memberId={route.memberId} open={route.open} members={services.members} plans={services.plans} templates={services.templates} media={services.media} sections={services.gymSections} progress={services.progress} cloudName={services.cloudName} online={online} />
                )}
                {route.name === 'add_members' && route.role === 'captain' && <AddCaptainPage gym={gym} members={services.members} captainInvites={services.captainInvites} />}
                {route.name === 'add_members' && route.role === 'trainee' && (
                  <AddMembersPage gym={gym} userId={session.user.userId} members={services.members} loadLogo={services.loadLogo} />
                )}
              </Shell>
            );
        }
      }
      case 'not_found':
        return (
          <Shell {...shellBase} gyms={list}>
            <NotFoundView onHome={() => { navigate({ name: 'home' }); }} />
          </Shell>
        );
    }
  })();

  return (
    <I18nContext.Provider value={i18n}>
      <SignalsContext.Provider value={services.signals ?? null}>{content}</SignalsContext.Provider>
    </I18nContext.Provider>
  );
}
