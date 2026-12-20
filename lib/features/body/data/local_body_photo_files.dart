import 'dart:io';
import 'dart:typed_data';

import 'package:gym_tracker/core/device/backup_exclusion.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';
import 'package:path_provider/path_provider.dart';

/// The progress photos as files: `<app support>/body_photos/<id>.jpg`, in the
/// app's private storage (never the gallery), left out of the phone's cloud
/// backup (`BackupExclusion`, the Android backup rules). A copy downloaded
/// from the account goes to `<temp>/body_photos_cache/` and is emptied on
/// sign-out. A name that is not a UUID is never touched (no path tricks), and
/// no path is ever logged or put in an error.
class LocalBodyPhotoFiles implements BodyPhotoFiles {
  new({
    Future<Directory> Function()? support,
    Future<Directory> Function()? temp,
    Future<bool> Function(Directory)? exclude,
  }) : _support = support ?? getApplicationSupportDirectory,
       _temp = temp ?? getTemporaryDirectory,
       _exclude = exclude ?? BackupExclusion.exclude;

  final Future<Directory> Function() _support;
  final Future<Directory> Function() _temp;
  final Future<bool> Function(Directory) _exclude;

  static const folderName = 'body_photos';
  static const cacheFolderName = 'body_photos_cache';

  Directory? _dir;

  /// The photos' folder, created (and left out of the backup) on first use.
  Future<Directory> _photos() async {
    final known = _dir;
    if (known != null && known.existsSync()) return known;
    final root = await _support();
    final dir = Directory('${root.path}${Platform.pathSeparator}$folderName');
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    // Every time the folder is made: a new install or a restore may have
    // lost the flag.
    await _exclude(dir);
    return _dir = dir;
  }

  Future<Directory> _cache() async {
    final root = await _temp();
    final dir = Directory(
      '${root.path}${Platform.pathSeparator}$cacheFolderName',
    );
    if (!dir.existsSync()) await dir.create(recursive: true);
    return dir;
  }

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  static bool _valid(String id) => _uuid.hasMatch(id);

  File _file(Directory dir, String id) =>
      File('${dir.path}${Platform.pathSeparator}$id.jpg');

  @override
  Future<void> write(String id, Uint8List bytes) async {
    if (!_valid(id)) throw ArgumentError('id');
    final dir = await _photos();
    final tmp = File('${dir.path}${Platform.pathSeparator}$id.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(_file(dir, id).path);
  }

  @override
  Future<Uint8List?> read(String id) async {
    if (!_valid(id)) return null;
    for (final dir in [await _photos(), await _cache()]) {
      final file = _file(dir, id);
      try {
        if (file.existsSync()) return await file.readAsBytes();
      } on FileSystemException {
        // Unreadable: as if it was not there.
      }
    }
    return null;
  }

  @override
  Future<void> writeCache(String id, Uint8List bytes) async {
    if (!_valid(id)) throw ArgumentError('id');
    final dir = await _cache();
    await _file(dir, id).writeAsBytes(bytes, flush: true);
  }

  @override
  Future<void> delete(String id) async {
    if (!_valid(id)) return;
    for (final dir in [await _photos(), await _cache()]) {
      try {
        final file = _file(dir, id);
        if (file.existsSync()) await file.delete();
      } on FileSystemException {
        // Already gone.
      }
    }
  }

  @override
  Future<void> deleteAll() async {
    final dir = await _photos();
    for (final entity in dir.listSync()) {
      try {
        if (entity is File) await entity.delete();
      } on FileSystemException {
        // Already gone.
      }
    }
    await clearCache();
  }

  @override
  Future<void> clearCache() async {
    final root = await _temp();
    final dir = Directory(
      '${root.path}${Platform.pathSeparator}$cacheFolderName',
    );
    try {
      if (dir.existsSync()) await dir.delete(recursive: true);
    } on FileSystemException {
      // Already gone.
    }
  }
}
