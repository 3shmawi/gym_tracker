import { render } from 'preact';
import { App } from './App';
import { AuthService } from '../auth/auth';
import { TurnstileCaptcha } from '../auth/turnstile';
import { ConfigError, parseConfig } from '../core/config';
import { subscribeGymSignals } from '../core/realtime';
import { makeSupabase } from '../core/supabase';
import { GymsRepository } from '../gyms/gyms';
import { loadLogo } from '../invites/logo';
import { GymSectionsRepository } from '../exercises/gymSections';
import { MediaRepository } from '../exercises/media';
import { ActivityRepository } from '../activity/activity';
import { DeskOwnerRepository } from '../desk-owner/api';
import { browserPushEnv, PushService } from '../desk-owner/push';
import { CaptainInvitesRepository } from '../members/captainInvites';
import { CoachingRepository } from '../coaching/coaching';
import { FeesRepository } from '../coaching/fees';
import { MessagesRepository } from '../coaching/messages';
import { NutritionRepository } from '../coaching/nutrition';
import { MembersRepository } from '../members/members';
import { PlansRepository } from '../plans/plans';
import { TemplatesRepository } from '../plans/templates';
import { ProgressRepository } from '../progress/progress';
import { BodyRepository } from '../members/body';
import { GymSettingsRepository } from '../gyms/settings';
import { ConfigErrorPage } from '../ui/states';

/** Starts the web dashboard (Cloudflare Pages). */
export function start(): void {
  const root = document.getElementById('app');
  if (!root) return;
  document.documentElement.dataset.build = 'AZM_WEB_MANAGE';
  try {
    const config = parseConfig(import.meta.env);
    const supabase = makeSupabase(config);
    const deskOwner = new DeskOwnerRepository(supabase);
    // Build switch: hidden until the production build sets VITE_NUTRITION=on (docs/features/dashboard.md).
    const nutritionOn = import.meta.env.VITE_NUTRITION === 'on';
    const services = {
      auth: new AuthService(supabase),
      gyms: new GymsRepository(supabase),
      captcha: config.turnstileSiteKey ? new TurnstileCaptcha(config.turnstileSiteKey) : null,
      members: new MembersRepository(supabase),
      captainInvites: new CaptainInvitesRepository(supabase),
      coaching: new CoachingRepository(supabase, nutritionOn),
      messages: new MessagesRepository(supabase),
      fees: new FeesRepository(supabase),
      nutrition: nutritionOn ? new NutritionRepository(supabase) : undefined,
      loadLogo: (logoPath: string | null) => loadLogo(supabase, logoPath),
      media: new MediaRepository(supabase),
      gymSections: new GymSectionsRepository(supabase),
      cloudName: config.cloudinaryCloudName,
      plans: new PlansRepository(supabase),
      templates: new TemplatesRepository(supabase),
      progress: new ProgressRepository(supabase),
      body: new BodyRepository(supabase),
      gymSettings: new GymSettingsRepository(supabase),
      activity: new ActivityRepository(supabase),
      deskOwner,
      signals: (gymId: string, onKind: (kind: string) => void) => subscribeGymSignals(supabase, gymId, onKind),
      push: config.vapidPublicKey ? new PushService(deskOwner, browserPushEnv(), config.vapidPublicKey) : null,
    };
    render(<App services={services} />, root);
  } catch (error: unknown) {
    if (!(error instanceof ConfigError)) throw error;
    render(<ConfigErrorPage />, root);
  }
}
