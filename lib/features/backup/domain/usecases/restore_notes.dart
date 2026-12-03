import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/backup/domain/entities/restore.dart';
import 'package:gym_tracker/features/backup/domain/repositories/backup_repositories.dart';
import 'package:gym_tracker/features/notes/domain/repositories/notes_queue.dart';

/// Brings the account's notes onto this phone, 200 at a time, oldest first,
/// saving the position after every page (docs/designs/notes.md §4). Never
/// changes or deletes a note on the phone: notes are added by id, already
/// marked as backed up. A failure keeps the position: the next call carries
/// on. Done once [BackupSettings.notesRestoreCursor] is `done`.
class RestoreNotes {
  const new({
    required this.remote,
    required this.notes,
    required this.settings,
    this.pageSize = 200,
  });

  final BackupRemote remote;
  final NotesQueue notes;
  final BackupSettings settings;
  final int pageSize;

  /// The saved position meaning "from the start" (a new phone, or a
  /// database rebuilt from a damaged file).
  static const fromStart = 'start';

  /// How many notes were added.
  Future<Result<int>> call() async {
    if (settings.notesRestoreCursor == RestoreCursor.done) {
      return const Success(0);
    }
    var added = 0;
    var position = RestoreCursor.parse(settings.notesRestoreCursor);
    while (true) {
      final NotesPage page;
      switch (await remote.fetchNotes(after: position, limit: pageSize)) {
        case Failed(:final failure):
          return Failed(failure);
        case Success(:final value):
          page = value;
      }
      final stored = await guard(
        () => notes.addBackedUp(page.notes),
        retries: 0,
      );
      switch (stored) {
        case Failed(:final failure):
          return Failed(failure);
        case Success(:final value):
          added += value;
      }
      position = page.next;
      await settings.setNotesRestoreCursor(
        position?.toString() ?? RestoreCursor.done,
      );
      if (position == null) break;
    }
    return Success(added);
  }
}
