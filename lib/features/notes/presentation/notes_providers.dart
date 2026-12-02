import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/features/notes/domain/repositories/notes_repository.dart';

/// The notes on this phone. Override in tests with an in-memory database.
final notesRepositoryProvider = Provider<NotesRepository>(
  (ref) => Dependencies.notesRepository,
);

/// Whether notes show at all (`Flags.notes`): the home button, the Notes
/// screen. Starts from the answer kept on the phone (no flicker), then asks
/// PostHog once and remembers what it said.
final notesEnabledProvider = NotifierProvider<NotesFlag, bool>(NotesFlag.new);

class NotesFlag extends Notifier<bool> {
  @override
  bool build() {
    unawaited(_refresh());
    return Dependencies.flagCache.read(Flags.notes) ?? false;
  }

  Future<void> _refresh() async {
    final bool enabled;
    try {
      enabled = await FeatureFlags.isEnabled(Flags.notes);
    } on Object {
      return; // Keep the last known answer.
    }
    if (!ref.mounted) return;
    await Dependencies.flagCache.write(Flags.notes, value: enabled);
    if (ref.mounted && state != enabled) state = enabled;
  }
}
