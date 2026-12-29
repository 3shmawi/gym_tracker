import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/backend/backend.dart';
import 'package:gym_tracker/core/captcha/turnstile_captcha.dart';
import 'package:gym_tracker/core/config/env.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/legal/legal.dart';
import 'package:gym_tracker/core/media/video_info.dart';
import 'package:gym_tracker/core/monitoring/monitoring.dart';
import 'package:gym_tracker/core/notifications/local_notifications.dart';
import 'package:gym_tracker/core/notifications/rest_timer_channel.dart';
import 'package:gym_tracker/core/push/firebase_messaging_adapter.dart';
import 'package:gym_tracker/core/push/firebase_push_service.dart';
import 'package:gym_tracker/core/push/local_push_notifier.dart';
import 'package:gym_tracker/core/push/push_service.dart';
import 'package:gym_tracker/core/push/supabase_push_token_remote.dart';
import 'package:gym_tracker/core/screen_awake/screen_awake.dart';
import 'package:gym_tracker/core/screen_brightness/screen_brightness_control.dart';
import 'package:gym_tracker/core/storage/open_private_database.dart';
import 'package:gym_tracker/core/storage/private_database.dart';
import 'package:gym_tracker/features/announcements/data/prefs_announcements_seen.dart';
import 'package:gym_tracker/features/announcements/data/supabase_announcements_repository.dart';
import 'package:gym_tracker/features/announcements/domain/repositories/announcements_repository.dart';
import 'package:gym_tracker/features/backup/data/in_memory_backup.dart';
import 'package:gym_tracker/features/backup/data/prefs_backup_settings.dart';
import 'package:gym_tracker/features/backup/data/sqlite_backup_queue.dart';
import 'package:gym_tracker/features/backup/data/supabase_backup_remote.dart';
import 'package:gym_tracker/features/backup/domain/repositories/backup_repositories.dart';
import 'package:gym_tracker/features/backup/domain/usecases/restore_notes.dart';
import 'package:gym_tracker/features/body/data/body_share_asked_store.dart';
import 'package:gym_tracker/features/body/data/in_memory_body_photo_files.dart';
import 'package:gym_tracker/features/body/data/local_body_photo_files.dart';
import 'package:gym_tracker/features/body/data/prefs_body_consent_store.dart';
import 'package:gym_tracker/features/body/data/prefs_body_photo_prefs.dart';
import 'package:gym_tracker/features/body/data/prefs_body_units_store.dart';
import 'package:gym_tracker/features/body/data/sqlite_body_queue.dart';
import 'package:gym_tracker/features/body/data/sqlite_body_repository.dart';
import 'package:gym_tracker/features/body/data/supabase_body_consent_remote.dart';
import 'package:gym_tracker/features/body/data/supabase_body_remote.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_consent_repositories.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';
import 'package:gym_tracker/features/guide/data/guide_consent_store.dart';
import 'package:gym_tracker/features/guide/data/guide_discovery_store.dart';
import 'package:gym_tracker/features/guide/data/supabase_guide_repository.dart';
import 'package:gym_tracker/features/guide/domain/repositories/guide_repository.dart';
import 'package:gym_tracker/features/gym/data/datasources/secret_store.dart';
import 'package:gym_tracker/features/gym/data/datasources/secure_install_id_store.dart';
import 'package:gym_tracker/features/gym/data/in_memory_coach_message_store.dart';
import 'package:gym_tracker/features/gym/data/repositories/file_gym_logo_store.dart';
import 'package:gym_tracker/features/gym/data/repositories/in_memory_gym_local_repository.dart';
import 'package:gym_tracker/features/gym/data/repositories/in_memory_gym_logos.dart';
import 'package:gym_tracker/features/gym/data/repositories/in_memory_gym_media.dart';
import 'package:gym_tracker/features/gym/data/repositories/in_memory_plan_sync.dart';
import 'package:gym_tracker/features/gym/data/repositories/in_memory_solo_import.dart';
import 'package:gym_tracker/features/gym/data/repositories/prefs_gym_history_cursor.dart';
import 'package:gym_tracker/features/gym/data/repositories/prefs_gym_local_repository.dart';
import 'package:gym_tracker/features/gym/data/repositories/prefs_gym_media_store.dart';
import 'package:gym_tracker/features/gym/data/repositories/prefs_gym_plan_store.dart';
import 'package:gym_tracker/features/gym/data/repositories/prefs_solo_import_store.dart';
import 'package:gym_tracker/features/gym/data/repositories/supabase_account_repository.dart';
import 'package:gym_tracker/features/gym/data/repositories/supabase_coach_messages_repository.dart';
import 'package:gym_tracker/features/gym/data/repositories/supabase_gym_catalog_repository.dart';
import 'package:gym_tracker/features/gym/data/repositories/supabase_gym_logo_repository.dart';
import 'package:gym_tracker/features/gym/data/repositories/supabase_gym_media_repository.dart';
import 'package:gym_tracker/features/gym/data/repositories/supabase_gym_plan_repository.dart';
import 'package:gym_tracker/features/gym/data/repositories/supabase_gym_repository.dart';
import 'package:gym_tracker/features/gym/data/repositories/supabase_picture_catalog_repository.dart';
import 'package:gym_tracker/features/gym/data/repositories/supabase_session_uploader.dart';
import 'package:gym_tracker/features/gym/data/repositories/supabase_signal_source.dart';
import 'package:gym_tracker/features/gym/data/repositories/supabase_solo_import_repository.dart';
import 'package:gym_tracker/features/gym/data/repositories/unconfigured_coach_messages.dart';
import 'package:gym_tracker/features/gym/data/repositories/unconfigured_gym_catalog_repository.dart';
import 'package:gym_tracker/features/gym/data/repositories/unconfigured_gym_repositories.dart';
import 'package:gym_tracker/features/gym/data/sqlite_coach_message_store.dart';
import 'package:gym_tracker/features/gym/domain/repositories/account_repository.dart';
import 'package:gym_tracker/features/gym/domain/repositories/coach_messages_repository.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_catalog_repository.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_local_repository.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_logo_repository.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_media_repository.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_plan_repository.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_repository.dart';
import 'package:gym_tracker/features/gym/domain/repositories/picture_catalog_repository.dart';
import 'package:gym_tracker/features/gym/domain/repositories/session_outbox.dart';
import 'package:gym_tracker/features/gym/domain/repositories/signal_source.dart';
import 'package:gym_tracker/features/gym/domain/repositories/solo_import_repository.dart';
import 'package:gym_tracker/features/gym/domain/usecases/restore_gym_history.dart';
import 'package:gym_tracker/features/gym_card/data/notification_gym_card_reminders.dart';
import 'package:gym_tracker/features/gym_card/data/prefs_gym_card_cache.dart';
import 'package:gym_tracker/features/gym_card/data/supabase_gym_card_repository.dart';
import 'package:gym_tracker/features/gym_card/data/unconfigured_gym_card_repository.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_cache.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_reminders.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_repository.dart';
import 'package:gym_tracker/features/gym_requests/data/supabase_gym_requests_repository.dart';
import 'package:gym_tracker/features/gym_requests/domain/repositories/gym_requests_repository.dart';
import 'package:gym_tracker/features/move/data/datasources/flame_move_sounds.dart';
import 'package:gym_tracker/features/move/data/datasources/mlkit_pose_source.dart';
import 'package:gym_tracker/features/move/data/datasources/tts_move_voice.dart';
import 'package:gym_tracker/features/move/data/repositories/prefs_move_local_repository.dart';
import 'package:gym_tracker/features/move/domain/repositories/move_local_repository.dart';
import 'package:gym_tracker/features/move/domain/repositories/move_sounds.dart';
import 'package:gym_tracker/features/move/domain/repositories/move_voice.dart';
import 'package:gym_tracker/features/move/domain/repositories/pose_source.dart';
import 'package:gym_tracker/features/notes/data/sqlite_notes_queue.dart';
import 'package:gym_tracker/features/notes/data/sqlite_notes_repository.dart';
import 'package:gym_tracker/features/notes/domain/repositories/notes_queue.dart';
import 'package:gym_tracker/features/notes/domain/repositories/notes_repository.dart';
import 'package:gym_tracker/features/nutrition/data/sqlite_nutrition_queue.dart';
import 'package:gym_tracker/features/nutrition/data/sqlite_nutrition_repository.dart';
import 'package:gym_tracker/features/nutrition/data/supabase_nutrition_remote.dart';
import 'package:gym_tracker/features/nutrition/domain/repositories/nutrition_repositories.dart';
import 'package:gym_tracker/features/settings/data/repositories/shared_prefs_settings_repository.dart';
import 'package:gym_tracker/features/settings/domain/repositories/settings_repository.dart';
import 'package:gym_tracker/features/workout/data/local/open_workout_repository.dart';
import 'package:gym_tracker/features/workout/data/local/workout_database.dart';
import 'package:gym_tracker/features/workout/data/prefs_effort_question_store.dart';
import 'package:gym_tracker/features/workout/data/services/flame_rest_chime.dart';
import 'package:gym_tracker/features/workout/data/services/notification_rest_alarm.dart';
import 'package:gym_tracker/features/workout/domain/repositories/effort_question_store.dart';
import 'package:gym_tracker/features/workout/domain/repositories/restore_sink.dart';
import 'package:gym_tracker/features/workout/domain/repositories/workout_repository.dart';
import 'package:gym_tracker/features/workout/domain/services/rest_alarm.dart';
import 'package:gym_tracker/features/workout/domain/services/rest_chime.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Composition root: the only place that knows which implementation backs
/// each domain interface. Add new repositories / services here.
abstract final class Dependencies {
  static late SettingsRepository settingsRepository;

  /// Whether the member agreed to the Terms and Privacy Policy.
  static ConsentStore consentStore = const AcceptedConsentStore();

  /// The last known feature flag answers (`FlagCache`).
  static FlagCache flagCache = InMemoryFlagCache();
  static late WorkoutRepository workoutRepository;

  /// The AI guide (docs/designs/in_app_guide.md): the `guide` function, and
  /// whether the person allowed questions to go to it.
  static GuideRepository guideRepository = const UnconfiguredGuideRepository();
  static GuideConsentStore guideConsentStore = InMemoryGuideConsentStore();
  static GuideDiscoveryStore guideDiscoveryStore =
      InMemoryGuideDiscoveryStore();

  /// The database under [workoutRepository]; null when the preferences are
  /// used (it could not be opened).
  static WorkoutDatabase? workoutDatabase;

  /// The phone's second database, left out of the phone's backup (null until
  /// [init], and when it could not be used this start).
  static PrivateDatabase? privateDatabase;

  /// Backing up the member's own training (docs/features/backup.md). With no
  /// database there is nothing to queue.
  static BackupRemote backupRemote = const UnconfiguredBackupRemote();
  static BackupQueue backupQueue = const EmptyBackupQueue();
  static BackupSettings backupSettings = InMemoryBackupSettings();

  /// Where restored workouts go (the phone's database; none without it).
  static RestoreSink restoreSink = const EmptyRestoreSink();

  /// The notes on the phone; none this start when the database didn't open.
  static NotesRepository notesRepository = const UnavailableNotesRepository();

  /// The notes waiting for the backup; none without the database.
  static NotesQueue notesQueue = const EmptyNotesQueue();

  /// The body measurements on the phone, what waits to be sent, the account's
  /// side and the units; none without the database / the backend.
  static BodyRepository bodyRepository = const UnavailableBodyRepository();
  static BodyQueue bodyQueue = const EmptyBodyQueue();
  static BodyRemote bodyRemote = const UnconfiguredBodyRemote();
  static BodyConsentRemote bodyConsentRemote =
      const UnconfiguredBodyConsentRemote();
  static BodyConsentStore bodyConsentStore = InMemoryBodyConsentStore();

  /// Nutrition on the phone (the private database), what waits to be sent,
  /// and the account's side (docs/features/nutrition.md).
  static NutritionRepository nutritionRepository =
      const UnavailableNutritionRepository();
  static NutritionQueue nutritionQueue = const EmptyNutritionQueue();
  static NutritionRemote nutritionRemote = const UnconfiguredNutritionRemote();
  static BodyUnitsStore bodyUnitsStore = InMemoryBodyUnitsStore();

  /// "Ask for reps left" in the workout.
  static EffortQuestionStore effortQuestionStore =
      InMemoryEffortQuestionStore();

  /// The progress photos' files and the "Back up progress photos" choice.
  static BodyPhotoFiles bodyPhotoFiles = InMemoryBodyPhotoFiles();
  static BodyPhotoPrefs bodyPhotoPrefs = InMemoryBodyPhotoPrefs();

  /// Which gym memberships were already asked about sharing body data.
  static BodyShareAskedStore bodyShareAskedStore =
      InMemoryBodyShareAskedStore();

  /// Move games: a new pose source (front camera + on-device model) per
  /// screen. Tests and the simulator demo replay recorded frames instead.
  static PoseSource Function() poseSource = MlKitPoseSource.new;

  /// Move games' best scores and flags on the phone.
  static MoveLocalRepository moveLocalRepository =
      InMemoryMoveLocalRepository();

  /// Move games' sounds, made per round. Silent until [init] runs (and in
  /// widget tests).
  static MoveSounds Function() moveSounds = SilentMoveSounds.new;

  /// Move games' spoken count, made per round. Silent until [init] runs
  /// (and in widget tests).
  static MoveVoice Function() moveVoice = SilentMoveVoice.new;

  /// Keeps the screen on during a Move games round.
  static ScreenAwake screenAwake = const ChannelScreenAwake();

  /// Full brightness while the member's gym card shows. Silent until [init]
  /// runs (and in widget tests).
  static ScreenBrightnessControl screenBrightness =
      const SilentScreenBrightness();

  /// The member's gym card (server, the phone's copy and the reminders made
  /// from it; docs/features/gym_card.md). Until [init] runs, in widget tests
  /// and without Supabase values in the env file there is no server and no
  /// reminder.
  static GymCardRepository gymCardRepository =
      const UnconfiguredGymCardRepository();
  static GymCardCache gymCardCache = InMemoryGymCardCache();
  static GymCardReminders gymCardReminders = const SilentGymCardReminders();

  /// The news a gym sent its members, and which the member has seen
  /// (docs/features/announcements.md).
  static AnnouncementsRepository announcementsRepository =
      const UnconfiguredAnnouncementsRepository();
  static AnnouncementsSeen announcementsSeen = InMemoryAnnouncementsSeen();

  /// The member's requests to their gym: renew by transfer and freeze
  /// (docs/features/member_requests.md).
  static GymRequestsRepository gymRequestsRepository =
      const UnconfiguredGymRequestsRepository();

  /// Push notifications for the gym news (Android; docs/decisions/
  /// push_notifications.md). Off until [init] runs, in widget tests, without
  /// Supabase values and without the four Firebase values.
  static PushService pushService = const UnavailablePushService();

  /// Gym accounts. Until [init] runs, in widget tests and without Supabase
  /// values in the env file, joining fails with "offline" and nobody is
  /// signed in.
  static GymRepository gymRepository = const UnconfiguredGymRepository();
  static AccountRepository accountRepository =
      const UnconfiguredAccountRepository();
  static GymLocalRepository gymLocalRepository = InMemoryGymLocalRepository();
  static SoloImportRepository soloImportRepository =
      const UnconfiguredSoloImportRepository();

  /// Messages with a coach (online coaching): the server calls and what the
  /// phone keeps (the newest messages and the outbox). The store holds
  /// message text and is cleared with the gym state on sign-out and on
  /// account deletion.
  static CoachMessagesRepository coachMessagesRepository =
      const UnconfiguredCoachMessagesRepository();
  static CoachMessageStore coachMessageStore = InMemoryCoachMessageStore();
  static SoloImportStore soloImportStore = InMemorySoloImportStore();

  /// The gym's plan (server + the phone's copy) and the queue of finished
  /// workouts waiting to be uploaded.
  static GymPlanRepository gymPlanRepository =
      const UnconfiguredGymPlanRepository();
  static GymPlanStore gymPlanStore = InMemoryGymPlanStore();
  static SessionOutbox sessionOutbox = InMemorySessionOutbox();
  static SessionUploader sessionUploader = const UnconfiguredSessionUploader();

  /// "Something changed" signals from the server (docs/designs/realtime.md).
  static SignalSource signalSource = const NoSignalSource();

  /// What the gym chose to show on exercise screens (server + the phone's
  /// copy).
  static GymMediaRepository gymMediaRepository =
      const UnconfiguredGymMediaRepository();
  static GymMediaStore gymMediaStore = InMemoryGymMediaStore();

  /// The gym's own sections and exercises for the exercise picker.
  static GymCatalogRepository gymCatalogRepository =
      const UnconfiguredGymCatalogRepository();

  /// Where the gym history restore stands on this phone
  /// (docs/designs/gym_history_restore.md).
  static GymHistoryCursorStore gymHistoryCursor = InMemoryGymHistoryCursor();

  /// The gyms' logos (server + the phone's copy; docs/designs/gym_logo.md).
  static GymLogoRepository gymLogoRepository =
      const UnconfiguredGymLogoRepository();
  static GymLogoStore gymLogoStore = InMemoryGymLogoStore();

  /// The shared picture library, searched by solo members.
  static PictureCatalogRepository pictureCatalog =
      const UnconfiguredPictureCatalogRepository();

  /// The phone's copy of video titles (null until [init], and in widget
  /// tests: the card then only knows what oEmbed answers).
  static VideoInfoStore? videoInfoStore;

  /// Silent until [init] runs (and in widget tests).
  static RestAlarm restAlarm = const SilentRestAlarm();

  /// Android only: counts the rest down with the app out of sight. Does
  /// nothing until [init] runs, elsewhere, and in widget tests.
  static RestTimer restTimer = const NoRestTimer();

  /// Silent until [init] runs (and in widget tests).
  static RestChime Function() restChime = SilentRestChime.new;

  /// Safe to call again (integration tests start the app more than once).
  static Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    settingsRepository = SharedPrefsSettingsRepository(prefs);
    consentStore = PrefsConsentStore(prefs);
    flagCache = PrefsFlagCache(prefs);
    moveLocalRepository = PrefsMoveLocalRepository(prefs);
    moveSounds = FlameMoveSounds.new;
    moveVoice = FlutterTtsMoveVoice.new;
    // The phone's database; the preferences if it cannot be opened.
    await workoutDatabase?.close();
    await privateDatabase?.close();
    privateDatabase = null;
    final storage = await openWorkoutRepository(
      prefs,
      onEvent: (name, data) => unawaited(Analytics.capture(name, data)),
      onError: (error, stack) =>
          unawaited(Monitoring.captureException(error, stack)),
    );
    workoutRepository = storage.repository;
    workoutDatabase = storage.database;
    // Body measurements and coach messages: the file left out of the
    // phone's backup (docs/designs/private_phone_data.md).
    final private = await openPrivateDatabase(
      workout: storage.database,
      prefs: prefs,
      onEvent: (name, data) => unawaited(Analytics.capture(name, data)),
      onError: (error, stack) =>
          unawaited(Monitoring.captureException(error, stack)),
    );
    privateDatabase = private;
    backupSettings = PrefsBackupSettings(prefs);
    final db = storage.database;
    backupQueue = db == null
        ? const EmptyBackupQueue()
        : SqliteBackupQueue(db.database);
    restoreSink = db == null ? const EmptyRestoreSink() : db.sessions;
    notesRepository = db == null
        ? const UnavailableNotesRepository()
        : SqliteNotesRepository(db.database);
    notesQueue = db == null
        ? const EmptyNotesQueue()
        : SqliteNotesQueue(db.database);
    bodyRepository = private == null
        ? UnavailableBodyRepository(
            onClear: () => prefs.setBool(privateEraseBodyKey, true),
          )
        : SqliteBodyRepository(private.database);
    bodyQueue = private == null
        ? const EmptyBodyQueue()
        : SqliteBodyQueue(private.database, prefs);
    final nutrition = private == null
        ? null
        : SqliteNutritionRepository(private.database);
    nutritionRepository =
        nutrition ??
        UnavailableNutritionRepository(
          onClear: () => prefs.setBool(privateEraseNutritionKey, true),
        );
    nutritionQueue = private == null
        ? const EmptyNutritionQueue()
        : SqliteNutritionQueue(
            private.database,
            onChanged: nutrition!.notifyChanged,
          );
    bodyUnitsStore = PrefsBodyUnitsStore(prefs);
    effortQuestionStore = PrefsEffortQuestionStore(prefs);
    bodyPhotoFiles = LocalBodyPhotoFiles();
    bodyPhotoPrefs = PrefsBodyPhotoPrefs(prefs);
    bodyShareAskedStore = PrefsBodyShareAskedStore(prefs);
    bodyConsentStore = PrefsBodyConsentStore(prefs);
    guideConsentStore = PrefsGuideConsentStore(prefs);
    // One more cold start for the help buttons' "new" dot.
    guideDiscoveryStore = PrefsGuideDiscoveryStore(prefs);
    await guideDiscoveryStore.countLaunch();
    // A damaged file was set aside and rebuilt from the old preferences:
    // the workouts came back, the notes did not. With backup on, the next
    // run brings them back from the account (docs/designs/notes.md §2).
    if (db != null && db.report.repaired && backupSettings.enabled) {
      await backupSettings.setNotesRestoreCursor(RestoreNotes.fromStart);
    }
    restTimer = defaultTargetPlatform == TargetPlatform.android
        ? ChannelRestTimer()
        : const NoRestTimer();
    restAlarm = NotificationRestAlarm(
      LocalNotifications(),
      prefs,
      timer: restTimer,
    );
    restChime = FlameRestChime.new;
    screenBrightness = const PluginScreenBrightness();
    gymCardReminders = NotificationGymCardReminders(
      LocalNotifications(),
      prefs,
    );
    gymCardCache = PrefsGymCardCache(prefs, reminders: gymCardReminders);
    announcementsSeen = PrefsAnnouncementsSeen(prefs);
    gymLogoStore = FileGymLogoStore(prefs, getApplicationSupportDirectory);
    coachMessageStore = private == null
        ? InMemoryCoachMessageStore(
            onClear: () => prefs.setBool(privateEraseMessagesKey, true),
          )
        : SqliteCoachMessageStore(private.database);
    gymLocalRepository = PrefsGymLocalRepository(
      prefs,
      logos: gymLogoStore,
      cards: gymCardCache,
      messages: coachMessageStore,
    );
    soloImportStore = PrefsSoloImportStore(prefs);
    gymPlanStore = PrefsGymPlanStore(prefs);
    gymMediaStore = PrefsGymMediaStore(prefs);
    gymHistoryCursor = PrefsGymHistoryCursor(prefs);
    videoInfoStore = VideoInfoStore(prefs);
    sessionOutbox = PrefsSessionOutbox(prefs);
    if (Backend.isConfigured && Backend.isReady) {
      gymRepository = SupabaseGymRepository(
        Backend.client,
        SecureInstallIdStore(const FlutterSecretStore()),
        captchaToken: Env.turnstileSiteKey.isEmpty
            ? null
            : const TurnstileCaptcha(siteKey: Env.turnstileSiteKey).token,
      );
      accountRepository = SupabaseAccountRepository(
        Backend.client,
        captchaToken: Env.turnstileSiteKey.isEmpty
            ? null
            : const TurnstileCaptcha(siteKey: Env.turnstileSiteKey).token,
      );
      soloImportRepository = SupabaseSoloImportRepository(Backend.client);
      coachMessagesRepository = SupabaseCoachMessagesRepository(Backend.client);
      gymCardRepository = SupabaseGymCardRepository(Backend.client);
      announcementsRepository = SupabaseAnnouncementsRepository(Backend.client);
      gymRequestsRepository = SupabaseGymRequestsRepository(Backend.client);
      pushService = FirebasePushService(
        adapter: FirebaseMessagingAdapter(
          defaultTargetPlatform == TargetPlatform.iOS
              ? const PushConfig(
                  projectId: Env.firebaseProjectId,
                  messagingSenderId: Env.firebaseMessagingSenderId,
                  apiKey: Env.firebaseIosApiKey,
                  appId: Env.firebaseIosAppId,
                )
              : const PushConfig(
                  projectId: Env.firebaseProjectId,
                  messagingSenderId: Env.firebaseMessagingSenderId,
                  apiKey: Env.firebaseAndroidApiKey,
                  appId: Env.firebaseAndroidAppId,
                ),
        ),
        remote: SupabasePushTokenRemote(Backend.client),
        notifier: LocalPushNotifier(LocalNotifications()),
        prefs: prefs,
      );
      gymPlanRepository = SupabaseGymPlanRepository(Backend.client);
      sessionUploader = SupabaseSessionUploader(Backend.client);
      signalSource = SupabaseSignalSource.on(Backend.client);
      backupRemote = SupabaseBackupRemote(Backend.client);
      bodyRemote = SupabaseBodyRemote(Backend.client);
      bodyConsentRemote = SupabaseBodyConsentRemote(Backend.client);
      nutritionRemote = SupabaseNutritionRemote(Backend.client);
      gymMediaRepository = SupabaseGymMediaRepository(Backend.client);
      gymCatalogRepository = SupabaseGymCatalogRepository(Backend.client);
      gymLogoRepository = SupabaseGymLogoRepository(Backend.client);
      pictureCatalog = SupabasePictureCatalogRepository(Backend.client);
      guideRepository = SupabaseGuideRepository(Backend.client);
    } else {
      gymRepository = const UnconfiguredGymRepository();
      guideRepository = const UnconfiguredGuideRepository();
      accountRepository = const UnconfiguredAccountRepository();
      soloImportRepository = const UnconfiguredSoloImportRepository();
      coachMessagesRepository = const UnconfiguredCoachMessagesRepository();
      gymCardRepository = const UnconfiguredGymCardRepository();
      announcementsRepository = const UnconfiguredAnnouncementsRepository();
      gymRequestsRepository = const UnconfiguredGymRequestsRepository();
      pushService = const UnavailablePushService();
      gymPlanRepository = const UnconfiguredGymPlanRepository();
      sessionUploader = const UnconfiguredSessionUploader();
      signalSource = const NoSignalSource();
      backupRemote = const UnconfiguredBackupRemote();
      bodyRemote = const UnconfiguredBodyRemote();
      bodyConsentRemote = const UnconfiguredBodyConsentRemote();
      nutritionRemote = const UnconfiguredNutritionRemote();
      gymMediaRepository = const UnconfiguredGymMediaRepository();
      gymCatalogRepository = const UnconfiguredGymCatalogRepository();
      gymLogoRepository = const UnconfiguredGymLogoRepository();
      pictureCatalog = const UnconfiguredPictureCatalogRepository();
    }
  }
}
