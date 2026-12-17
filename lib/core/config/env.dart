/// Compile-time configuration, read from `env/<flavor>.json` via
/// `--dart-define-from-file`. Never put real secrets here: anything compiled
/// into the app can be extracted. Server-side secrets live in Supabase.
abstract final class Env {
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabasePublishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
  );
  static const posthogApiKey = String.fromEnvironment('POSTHOG_API_KEY');
  static const posthogHost = String.fromEnvironment(
    'POSTHOG_HOST',
    defaultValue: 'https://eu.i.posthog.com',
  );

  /// Cloudflare Turnstile **site** key (publishable). The secret key lives only
  /// in Supabase → Authentication → Attack Protection. Empty: no captcha is
  /// asked for (the project must then have captcha protection off).
  static const turnstileSiteKey = String.fromEnvironment('TURNSTILE_SITE_KEY');
  static const sentryDsn = String.fromEnvironment('SENTRY_DSN');

  /// Cloudinary **cloud name** of the exercise picture library (public: it is
  /// in every picture URL). Empty: gym-chosen pictures are off and the app
  /// shows only its bundled pictures.
  static const cloudinaryCloudName = String.fromEnvironment(
    'CLOUDINARY_CLOUD_NAME',
  );
  static const clarityProjectId = String.fromEnvironment('CLARITY_PROJECT_ID');

  /// Firebase Cloud Messaging for the gym news (docs/decisions/
  /// push_notifications.md). All four are public by design (they only name the
  /// project and the app; the API key is restricted to the app's package in the
  /// Google Cloud console). Any of them empty: push is off and the app works.
  static const firebaseProjectId = String.fromEnvironment(
    'FIREBASE_PROJECT_ID',
  );
  static const firebaseMessagingSenderId = String.fromEnvironment(
    'FIREBASE_MESSAGING_SENDER_ID',
  );
  static const firebaseAndroidApiKey = String.fromEnvironment(
    'FIREBASE_ANDROID_API_KEY',
  );
  static const firebaseAndroidAppId = String.fromEnvironment(
    'FIREBASE_ANDROID_APP_ID',
  );

  /// The same project's iOS app (the iPhone build uses these two with
  /// [firebaseProjectId] and [firebaseMessagingSenderId]).
  static const firebaseIosApiKey = String.fromEnvironment(
    'FIREBASE_IOS_API_KEY',
  );
  static const firebaseIosAppId = String.fromEnvironment('FIREBASE_IOS_APP_ID');
}
