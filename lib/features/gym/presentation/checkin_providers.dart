import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show AsyncNotifierProviderFamily;
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/connectivity.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';
import 'package:gym_tracker/features/body/domain/usecases/latest_body_entry.dart';
import 'package:gym_tracker/features/body/domain/usecases/share_for_checkin.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/body/presentation/body_sync.dart';
import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';
import 'package:gym_tracker/features/gym/domain/usecases/checkin_usecases.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_analytics.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_providers.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_sync.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:meta/meta.dart';

/// Whether the phone has a network connection. Override in tests:
/// `checkinOnlineProvider.overrideWith((ref) => Stream.value(false))`. While
/// it is not known the phone counts as online (a send then fails by itself).
final StreamProvider<bool> checkinOnlineProvider =
    StreamProvider.autoDispose<bool>((ref) => ConnectivityStatus.onlineChanges);

/// Runs the body sync once, before a check-in that shares a measurement is
/// sent. Override in tests.
final checkinBodySyncProvider = Provider<Future<void> Function()>(
  (ref) =>
      () => ref.read(bodySyncProvider).run(),
);

/// Puts the measurement a check-in shares, and the photos picked for it, on
/// the account (even with backup and shares off; it needs the member's
/// consent, asked by the screen).
/// Override in tests.
final checkinUploadProvider =
    Provider<Future<Result<void>> Function(BodyEntry, List<String>)>(
      (ref) =>
          (entry, photoIds) => UploadForCheckin(
            repo: ref.read(bodyRepositoryProvider),
            remote: ref.read(bodyRemoteProvider),
            queue: ref.read(bodyQueueProvider),
            files: ref.read(bodyPhotoFilesProvider),
            consent: ref.read(bodyConsentRemoteProvider),
            consentStore: ref.read(bodyConsentStoreProvider),
          )(entry: entry, photoIds: photoIds),
    );

/// This week's check-in window for a coach membership (the family argument),
/// for the coach card. A refresh keeps what is shown until the answer comes.
final AsyncNotifierProviderFamily<CheckinStateController, CheckinState, String>
checkinStateControllerProvider = AsyncNotifierProvider.autoDispose
    .family<CheckinStateController, CheckinState, String>(
      CheckinStateController.new,
      retry: (_, _) => null,
    );

class CheckinStateController extends AsyncNotifier<CheckinState> {
  new(this.membershipId);

  final String membershipId;

  @override
  Future<CheckinState> build() => _load();

  Future<CheckinState> _load() async {
    final result = await LoadCheckinState(ref.read(gymRepositoryProvider))(
      membershipId,
    );
    switch (result) {
      case Success(:final value):
        return value;
      case Failed(:final failure):
        throw failure;
    }
  }

  /// Asks again; a failure keeps what is shown.
  Future<void> refresh() async {
    if (state.value == null) {
      ref.invalidateSelf();
      return;
    }
    try {
      final next = await _load();
      if (ref.mounted) state = AsyncData(next);
    } on Object {
      // Keep what is shown.
    }
  }
}

/// What the person fills in. Plain values: the notes are kept as typed.
@immutable
class CheckinForm {
  const new({
    this.mood,
    this.energy,
    this.sleep,
    this.hunger,
    this.adherence,
    this.notes = '',
    this.shareBody = false,
    this.photoIds = const [],
  });

  /// The form of an already sent check-in, to change it. Only the photos
  /// that are still [photos] of the measurement stay picked.
  factory fromSent(
    Checkin sent, {
    required bool shareBody,
    List<BodyPhoto> photos = const [],
  }) => CheckinForm(
    mood: sent.mood,
    energy: sent.energy,
    sleep: sent.sleep,
    hunger: sent.hunger,
    adherence: sent.adherence,
    notes: sent.notes ?? '',
    shareBody: shareBody,
    photoIds: shareBody
        ? [
            for (final id in sent.photoIds)
              if (photos.any((p) => p.id == id)) id,
          ]
        : const [],
  );

  final int? mood;
  final int? energy;
  final int? sleep;
  final int? hunger;
  final int? adherence;
  final String notes;
  final bool shareBody;

  /// The photos picked to go with the measurement (at most 3).
  final List<String> photoIds;

  CheckinForm copyWith({
    int? Function()? mood,
    int? Function()? energy,
    int? Function()? sleep,
    int? Function()? hunger,
    int? Function()? adherence,
    String? notes,
    bool? shareBody,
    List<String>? photoIds,
  }) => CheckinForm(
    mood: mood == null ? this.mood : mood(),
    energy: energy == null ? this.energy : energy(),
    sleep: sleep == null ? this.sleep : sleep(),
    hunger: hunger == null ? this.hunger : hunger(),
    adherence: adherence == null ? this.adherence : adherence(),
    notes: notes ?? this.notes,
    shareBody: shareBody ?? this.shareBody,
    photoIds: photoIds ?? (shareBody == false ? const [] : this.photoIds),
  );

  /// What would be sent; [entryId] is the measurement to share (or null).
  CheckinDraft toDraft({String? entryId}) => CheckinDraft(
    mood: mood,
    energy: energy,
    sleep: sleep,
    hunger: hunger,
    adherence: adherence,
    notes: notes,
    entryId: shareBody ? entryId : null,
    photoIds: shareBody && entryId != null ? photoIds : const [],
  );

  /// The notes are too long or have characters the server refuses.
  bool get notesInvalid {
    final clean = CheckinText.clean(notes);
    return clean.isNotEmpty && !CheckinText.isValid(clean);
  }

  @override
  String toString() => 'CheckinForm()';
}

/// Where sending the form stands.
@immutable
sealed class CheckinSubmit {
  const new();
}

final class CheckinIdle extends CheckinSubmit {
  const new();
}

final class CheckinSending extends CheckinSubmit {
  const new();
}

/// Sent; changing the form again goes back to [CheckinIdle].
final class CheckinSentNow extends CheckinSubmit {
  const new();
}

final class CheckinSendFailed extends CheckinSubmit {
  const new(this.failure);

  final AppFailure failure;
}

/// Everything the check-in screen shows.
@immutable
class CheckinPageData {
  const new({
    required this.state,
    required this.past,
    required this.form,
    this.entry,
    this.photos = const [],
    this.submit = const CheckinIdle(),
  });

  final CheckinState state;

  /// The person's check-ins with this coach, newest week first.
  final List<Checkin> past;

  /// The newest measurement of the last 10 days, to offer.
  final BodyEntry? entry;

  /// The live photos of [entry], newest first, at most 3.
  final List<BodyPhoto> photos;
  final CheckinForm form;
  final CheckinSubmit submit;

  /// This week's sent check-in, when there is one.
  Checkin? get sent {
    final id = state.checkinId;
    if (!state.submitted || id == null) return null;
    for (final c in past) {
      if (c.id == id) return c;
    }
    return null;
  }

  /// The sent check-in shared a measurement that can't be offered again
  /// (none in the last 10 days): sending again takes it out.
  bool get bodyWouldBeDropped => entry == null && (sent?.bodyShared ?? false);

  /// Photos in the sent check-in that sending again would take out too.
  bool get photosWouldBeDropped =>
      bodyWouldBeDropped && (sent?.photoCount ?? 0) > 0;

  CheckinPageData copyWith({
    CheckinState? state,
    List<Checkin>? past,
    BodyEntry? Function()? entry,
    List<BodyPhoto>? photos,
    CheckinForm? form,
    CheckinSubmit? submit,
  }) => CheckinPageData(
    state: state ?? this.state,
    past: past ?? this.past,
    entry: entry == null ? this.entry : entry(),
    photos: photos ?? this.photos,
    form: form ?? this.form,
    submit: submit ?? this.submit,
  );
}

/// The check-in screen of one coach membership (the family argument): the
/// window, the form, the past check-ins. Offline there is no queue: the form
/// keeps its values in memory (a send that failed can be tried again).
final AsyncNotifierProviderFamily<
  CheckinPageController,
  CheckinPageData,
  String
>
checkinPageControllerProvider = AsyncNotifierProvider.autoDispose
    .family<CheckinPageController, CheckinPageData, String>(
      CheckinPageController.new,
      retry: (_, _) => null,
    );

class CheckinPageController extends AsyncNotifier<CheckinPageData> {
  new(this.membershipId);

  final String membershipId;

  DateTime get _now => ref.read(clockProvider)();

  @override
  Future<CheckinPageData> build() async {
    final loaded = await _loadAll();
    final sent = _sentOf(loaded.state, loaded.past);
    return CheckinPageData(
      state: loaded.state,
      past: loaded.past,
      entry: loaded.entry,
      photos: loaded.photos,
      form: sent == null
          ? const CheckinForm()
          : CheckinForm.fromSent(
              sent,
              shareBody: sent.bodyShared && loaded.entry != null,
              photos: loaded.photos,
            ),
    );
  }

  static Checkin? _sentOf(CheckinState state, List<Checkin> past) {
    final id = state.checkinId;
    if (!state.submitted || id == null) return null;
    for (final c in past) {
      if (c.id == id) return c;
    }
    return null;
  }

  Future<
    ({
      CheckinState state,
      List<Checkin> past,
      BodyEntry? entry,
      List<BodyPhoto> photos,
    })
  >
  _loadAll() async {
    final gyms = ref.read(gymRepositoryProvider);
    final body = ref.read(bodyRepositoryProvider);
    final results = await Future.wait([
      LoadCheckinState(gyms)(membershipId),
      LoadCheckins(gyms)(membershipId),
      LatestBodyEntry(body)(_now),
    ]);
    final stateResult = results[0]! as Result<CheckinState>;
    final pastResult = results[1]! as Result<List<Checkin>>;
    final entry = results[2] as BodyEntry?;
    switch ((stateResult, pastResult)) {
      case (Failed(:final failure), _) || (_, Failed(:final failure)):
        throw failure;
      case (Success(value: final state), Success(value: final past)):
        return (
          state: state,
          past: past,
          entry: entry,
          photos: entry == null
              ? const <BodyPhoto>[]
              : await _photosOf(body, entry),
        );
    }
  }

  /// The live photos of [entry], newest first, at most 3. A failure is "no
  /// photos", not an error.
  Future<List<BodyPhoto>> _photosOf(
    BodyRepository body,
    BodyEntry entry,
  ) async {
    try {
      final listed = await body.photosOf(entry.id);
      if (listed is! Success<List<BodyPhoto>>) return const <BodyPhoto>[];
      final photos = [
        for (final p in listed.value)
          if (!p.deleted) p,
      ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return photos.take(BodyPhotoRules.perEntry).toList();
    } on Object {
      return const <BodyPhoto>[];
    }
  }

  /// Reads the window, the list and the measurement again (pull to refresh, a
  /// signal, coming back to the app). What the person typed stays; a failure
  /// keeps what is shown.
  Future<void> refresh() async {
    final current = state.value;
    if (current == null) {
      ref.invalidateSelf();
      return;
    }
    try {
      final loaded = await _loadAll();
      final latest = state.value;
      if (!ref.mounted || latest == null) return;
      state = AsyncData(
        latest.copyWith(
          state: loaded.state,
          past: loaded.past,
          entry: () => loaded.entry,
          photos: loaded.photos,
        ),
      );
    } on Object {
      // Keep what is shown.
    }
  }

  void _edit(CheckinForm Function(CheckinForm form) change) {
    final data = state.value;
    if (data == null || data.submit is CheckinSending) return;
    state = AsyncData(
      data.copyWith(form: change(data.form), submit: const CheckinIdle()),
    );
  }

  void setMood(int? value) => _edit((f) => f.copyWith(mood: () => value));
  void setEnergy(int? value) => _edit((f) => f.copyWith(energy: () => value));
  void setSleep(int? value) => _edit((f) => f.copyWith(sleep: () => value));
  void setHunger(int? value) => _edit((f) => f.copyWith(hunger: () => value));
  void setAdherence(int? value) =>
      _edit((f) => f.copyWith(adherence: () => value));
  void setNotes(String value) => _edit((f) => f.copyWith(notes: value));
  void setShareBody({required bool on}) =>
      _edit((f) => f.copyWith(shareBody: on));

  /// Picks or unpicks one photo of the measurement. A photo that is not one
  /// of the offered ones, or a fourth pick, is ignored.
  void togglePhoto(String id) => _edit((f) {
    if (!f.shareBody) return f;
    if (f.photoIds.contains(id)) {
      return f.copyWith(photoIds: [...f.photoIds.where((p) => p != id)]);
    }
    final offered = state.value?.photos ?? const <BodyPhoto>[];
    if (!offered.any((p) => p.id == id) ||
        f.photoIds.length >= CheckinDraft.maxPhotos) {
      return f;
    }
    return f.copyWith(photoIds: [...f.photoIds, id]);
  });

  /// Sends the form. The result is in the state: sent, or the failure with
  /// the form untouched.
  Future<void> submit() async {
    final data = state.value;
    if (data == null || data.submit is CheckinSending) return;
    final form = data.form;
    final entry = form.shareBody ? data.entry : null;
    final draft = form.toDraft(entryId: entry?.id);
    if (!draft.isValid) return;
    state = AsyncData(data.copyWith(submit: const CheckinSending()));
    if (ref.read(nutritionEnabledProvider)) {
      // The server counts the nutrition days it has: send the waiting ones
      // first. Best effort, it never holds the check-in back for long.
      await ref
          .read(nutritionSyncProvider)
          .run()
          .timeout(const Duration(seconds: 3), onTimeout: () {});
      if (!ref.mounted) return;
    }
    final result = await SubmitCheckin(
      ref.read(gymRepositoryProvider),
      syncBody: ref.read(checkinBodySyncProvider),
      upload: ref.read(checkinUploadProvider),
    )(membershipId, draft, entry: entry);
    if (!ref.mounted) return;
    switch (result) {
      case Success():
        unawaited(
          Analytics.capture(
            'checkin_submitted',
            CheckinAnalytics.submitted(
              edited: data.state.submitted,
              withBody: entry != null,
              fields: draft.optionalCount,
              photos: draft.photoIds.length,
            ),
          ),
        );
        await _afterSent();
      case Failed(:final failure):
        unawaited(
          Analytics.capture('checkin_failed', CheckinAnalytics.failed(failure)),
        );
        final latest = state.value ?? data;
        state = AsyncData(latest.copyWith(submit: CheckinSendFailed(failure)));
    }
  }

  /// The window and the list again (this week's row is there now), keeping
  /// the form; then "Sent".
  Future<void> _afterSent() async {
    CheckinState? nextState;
    List<Checkin>? nextPast;
    try {
      final loaded = await _loadAll();
      nextState = loaded.state;
      nextPast = loaded.past;
    } on Object {
      // The send worked; the lists catch up on the next refresh.
    }
    if (!ref.mounted) return;
    final latest = state.value;
    if (latest == null) return;
    state = AsyncData(
      latest.copyWith(
        state: nextState,
        past: nextPast,
        submit: const CheckinSentNow(),
      ),
    );
    // The coach card shows "Sent" too.
    ref.invalidate(checkinStateControllerProvider(membershipId));
  }

  /// Takes the nutrition counts back out of a sent check-in. Null on success,
  /// else the failure to show.
  Future<AppFailure?> removeNutrition(String checkinId) async {
    final result = await RemoveCheckinNutrition(
      ref.read(gymRepositoryProvider),
    )(checkinId);
    if (!ref.mounted) return null;
    switch (result) {
      case Success():
        await refresh();
        return null;
      case Failed(:final failure):
        return failure;
    }
  }

  /// Takes the measurement (and its photos, when the check-in has some) back
  /// out of a sent check-in. Null on success, else the failure to show.
  Future<AppFailure?> stopSharing(String checkinId) async {
    final data = state.value;
    var withPhotos = false;
    for (final c in data?.past ?? const <Checkin>[]) {
      if (c.id == checkinId) withPhotos = c.photoCount > 0;
    }
    final result = await StopSharingCheckin(ref.read(gymRepositoryProvider))(
      checkinId,
      withPhotos: withPhotos,
    );
    if (!ref.mounted) return null;
    switch (result) {
      case Success():
        unawaited(
          Analytics.capture(
            'checkin_body_unshared',
            CheckinAnalytics.bodyUnshared(withPhotos: withPhotos),
          ),
        );
        final now = state.value;
        // Editing this week's check-in must not put it back by itself.
        if (now != null && now.state.checkinId == checkinId) {
          state = AsyncData(
            now.copyWith(
              form: now.form.copyWith(shareBody: false, photoIds: const []),
            ),
          );
        }
        await refresh();
        return null;
      case Failed(:final failure):
        return failure;
    }
  }
}
