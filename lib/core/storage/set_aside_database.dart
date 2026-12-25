import 'dart:io';

/// Renames a database that can't be opened, and the files SQLite keeps beside
/// it, to `<name>.corrupt-<stamp>[-journal|-wal|-shm]` in the same folder.
/// Nothing is deleted.
Future<void> setAsideDatabaseFiles(String path, DateTime now) async {
  final stamp = now.millisecondsSinceEpoch;
  for (final suffix in ['', '-journal', '-wal', '-shm']) {
    final file = File('$path$suffix');
    if (file.existsSync()) await file.rename('$path.corrupt-$stamp$suffix');
  }
}
