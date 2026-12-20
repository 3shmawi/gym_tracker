import 'package:meta/meta.dart';

/// Push notifications for the gym news (docs/designs/gym_announcements.md,
/// W8b). Pure Dart: the domain of the account use cases may use it. The
/// Firebase code is behind [PushMessagingAdapter] (`firebase_push_service.dart`
/// and `firebase_messaging_adapter.dart`).
abstract interface class PushService {
  /// Whether push can work in this build on this phone: Android or iPhone, and
  /// the four Firebase values were compiled in. False: the app offers nothing.
  bool get isAvailable;

  /// True when the person turned notifications on here and the phone still
  /// lets the app show them. Reads the phone only; no Firebase, no network.
  Future<bool> isEnabled();

  /// Turns notifications on: asks the system permission (Android 13+),
  /// registers the phone and sends its registration id to the server.
  Future<PushEnableResult> enable({required String lang});

  /// Turns notifications off for this person: unregisters the phone (even
  /// offline) and removes its id from the server (a failure there is ignored:
  /// the server drops dead ids by itself). Does nothing, and never starts
  /// Firebase, when notifications were never on.
  Future<void> disable();

  /// Unregisters the phone only (the account is gone or the session ended:
  /// the server rows go with the account).
  Future<void> stopLocal();

  /// At app start: when notifications were on and the phone still allows them,
  /// registers again (the id can change) and listens for messages. When the
  /// phone no longer allows them, they are turned off.
  Future<void> refreshIfEnabled({required String lang});

  /// The words of what the app shows itself while it is open, in the app's
  /// language. Set again whenever the language changes.
  void useTexts(PushTexts texts);

  /// A tap on a news notification (shown by the app, or by the system and the
  /// app was running).
  Stream<PushNewsTap> get taps;

  /// The tap that started the app, once, or null.
  Future<PushNewsTap?> launchTap();
}

enum PushEnableResult {
  /// On: the phone is registered and the server has its id.
  enabled,

  /// The person said no to the system permission.
  denied,

  /// Not in this build or on this phone.
  unavailable,

  /// The registration or the server call failed; nothing is on.
  failed,
}

@immutable
class PushTexts {
  const new({required this.channelName});

  /// The name of the "Gym news" channel in the phone's settings.
  final String channelName;

  @override
  bool operator ==(Object other) =>
      other is PushTexts && other.channelName == channelName;

  @override
  int get hashCode => channelName.hashCode;
}

/// What a push opens.
enum PushTapKind {
  /// A gym news item (`type: announcement`): the news list.
  announcement,

  /// The gym answered a request of the member (`type: member_request`): My
  /// requests (docs/designs/member_requests.md R10).
  memberRequest,

  /// A coach accepted the person (`type: coach_joined`): the coach's space,
  /// on its home screen (docs/designs/online_coaching.md 6.1). The id is the
  /// join request's.
  coachJoined,

  /// The weekly check-in is open (`type: checkin_due`): the check-in screen
  /// of that coach (docs/designs/online_coaching.md 6.2). The id is the
  /// membership's.
  checkinDue,

  /// The coach wrote (`type: coach_message`): the messages screen of the
  /// person's active trainee membership of that coach space. The data has
  /// the coach space's `gym_id` and no `id`
  /// (docs/designs/online_coaching.md 6.3: a push never names a message).
  coachMessage,
}

/// What a notification opens: the gym and the announcement or request it
/// came from. Built only by [tryParse], which accepts nothing but the two
/// UUIDs and one of the known words for `type`.
@immutable
class PushNewsTap {
  const new({
    required this.gymId,
    required this.announcementId,
    this.kind = PushTapKind.announcement,
  });

  final String gymId;

  /// The announcement's id, or the request's id for
  /// [PushTapKind.memberRequest] and [PushTapKind.coachJoined]; the
  /// membership's id for [PushTapKind.checkinDue]. Empty for
  /// [PushTapKind.coachMessage], whose push has no id.
  final String announcementId;
  final PushTapKind kind;

  static final _uuid = RegExp(
    '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}'
    r'-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  static PushNewsTap? tryParse(Map<String, Object?> data) {
    final kind = switch (data['type']) {
      'announcement' => PushTapKind.announcement,
      'member_request' => PushTapKind.memberRequest,
      'coach_joined' => PushTapKind.coachJoined,
      'checkin_due' => PushTapKind.checkinDue,
      'coach_message' => PushTapKind.coachMessage,
      _ => null,
    };
    if (kind == null) return null;
    final gym = data['gym_id'];
    if (gym is! String || !_uuid.hasMatch(gym)) return null;
    // A coach message push has no id: it is the only kind that may come
    // without one, and any id it carries is ignored. Every other kind is
    // strict.
    if (kind == PushTapKind.coachMessage) {
      return PushNewsTap(
        gymId: gym.toLowerCase(),
        announcementId: '',
        kind: kind,
      );
    }
    final id = data['id'];
    if (id is! String || !_uuid.hasMatch(id)) return null;
    return PushNewsTap(
      gymId: gym.toLowerCase(),
      announcementId: id.toLowerCase(),
      kind: kind,
    );
  }

  /// The `type` word the server sends for this kind.
  String get wireType => switch (kind) {
    PushTapKind.announcement => 'announcement',
    PushTapKind.memberRequest => 'member_request',
    PushTapKind.coachJoined => 'coach_joined',
    PushTapKind.checkinDue => 'checkin_due',
    PushTapKind.coachMessage => 'coach_message',
  };

  @override
  bool operator ==(Object other) =>
      other is PushNewsTap &&
      other.gymId == gymId &&
      other.announcementId == announcementId &&
      other.kind == kind;

  @override
  int get hashCode => Object.hash(gymId, announcementId, kind);
}

/// A message that arrived while the app was open.
@immutable
class PushMessage {
  const new({this.title, this.body, this.data = const {}});

  final String? title;
  final String? body;
  final Map<String, Object?> data;
}

/// The four Firebase values (`Env`), public by design.
@immutable
class PushConfig {
  const new({
    required this.projectId,
    required this.messagingSenderId,
    required this.apiKey,
    required this.appId,
  });

  final String projectId;
  final String messagingSenderId;
  final String apiKey;
  final String appId;

  /// All four are set; with any empty, push is off.
  bool get isComplete =>
      projectId.isNotEmpty &&
      messagingSenderId.isNotEmpty &&
      apiKey.isNotEmpty &&
      appId.isNotEmpty;
}

/// The thin layer over `firebase_core` and `firebase_messaging`, so nothing
/// else (and no test) touches Firebase.
abstract interface class PushMessagingAdapter {
  /// Android or iPhone, and the four values are set.
  bool get isSupported;

  /// `'android'` or `'ios'`: what the server stores with the id.
  String get platform;

  /// `Firebase.initializeApp(options:)`; once, when push is turned on or
  /// refreshed, never at start for a person who never turned it on.
  Future<void> initialize();

  /// Makes the phone ready to register: on iOS, turns auto-init on and waits
  /// for the APNs token; nothing on Android. Throws when it never comes.
  Future<void> prepare();

  /// Undoes [prepare]: on iOS turns auto-init off again; nothing on Android.
  Future<void> stop();

  /// `FirebaseMessaging.register()`: the id arrives on [onRegistered].
  Future<void> register();

  /// `FirebaseMessaging.unregister()`.
  Future<void> unregister();

  /// The Firebase Installation ID (the target of a direct send), each time the
  /// phone registers.
  Stream<String> get onRegistered;

  /// A message that arrived while the app is open.
  Stream<PushMessage> get onMessage;

  /// The data of a notification the person tapped while the app was running in
  /// the background.
  Stream<Map<String, Object?>> get onOpened;

  /// The data of the notification whose tap started the app, or null.
  Future<Map<String, Object?>?> initialOpenData();
}

/// The phone's own notifications, for [PushService] (the app shows a news
/// notification itself while it is open).
abstract interface class PushNotifier {
  Future<bool> requestPermission();
  Future<bool> permissionGranted();
  Future<void> createChannel(PushTexts texts);
  Future<void> show({
    required String title,
    required String body,
    required PushTexts texts,
    required PushNewsTap tap,
  });

  /// Taps on notifications [show] made.
  Stream<PushNewsTap> get taps;
  Future<PushNewsTap?> launchTap();
}

/// The server's side of the registration (`push_token_save` and
/// `push_token_delete`).
abstract interface class PushTokenRemote {
  /// True when the server stored the id.
  Future<bool> save({
    required String token,
    required String platform,
    required String lang,
  });

  /// Throws on failure; the caller ignores it.
  Future<void> delete(String token);
}

/// No push (other platforms, no Firebase values, tests).
class UnavailablePushService implements PushService {
  const new();

  @override
  bool get isAvailable => false;

  @override
  Future<bool> isEnabled() async => false;

  @override
  Future<PushEnableResult> enable({required String lang}) async =>
      PushEnableResult.unavailable;

  @override
  Future<void> disable() async {}

  @override
  Future<void> stopLocal() async {}

  @override
  Future<void> refreshIfEnabled({required String lang}) async {}

  @override
  void useTexts(PushTexts texts) {}

  @override
  Stream<PushNewsTap> get taps => const Stream.empty();

  @override
  Future<PushNewsTap?> launchTap() async => null;
}
