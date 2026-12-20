import 'dart:typed_data';

import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';

/// Photo files kept in memory (tests, and before the phone's storage is up).
class InMemoryBodyPhotoFiles implements BodyPhotoFiles {
  final Map<String, Uint8List> local = {};
  final Map<String, Uint8List> cache = {};

  @override
  Future<void> write(String id, Uint8List bytes) async => local[id] = bytes;

  @override
  Future<Uint8List?> read(String id) async => local[id] ?? cache[id];

  @override
  Future<void> writeCache(String id, Uint8List bytes) async =>
      cache[id] = bytes;

  @override
  Future<void> delete(String id) async {
    local.remove(id);
    cache.remove(id);
  }

  @override
  Future<void> deleteAll() async {
    local.clear();
    cache.clear();
  }

  @override
  Future<void> clearCache() async => cache.clear();
}
