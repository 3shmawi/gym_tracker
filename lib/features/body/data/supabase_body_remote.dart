import 'package:flutter/foundation.dart';

import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/domain/entities/body_share.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// [BodyRemote] on Supabase (migration 0055): `save_body_entries`,
/// `set_body_share`, `delete_my_body_data`, and reads of the person's own
/// `body_entries` and `body_shares` rows.
///
/// RLS also lets a gym's staff read the entries and shares of members who
/// shared with them, and policies add up: every read here is filtered by the
/// caller's own person id.
class SupabaseBodyRemote implements BodyRemote {
  new(
    this._client, {
    this.retries = 2,
    this.userId,
    this.readPerson,
    this.call,
    this.readRows,
    this.readShares,
    this.readPhotoRows,
    this.putFile,
    this.removeFiles,
    this.getFile,
    this.listFiles,
  });

  final SupabaseClient _client;
  final int retries;

  /// Tests pass these; the defaults talk to Supabase: the signed-in user's
  /// id, the person's id (null = none), an RPC by name, a page of entry rows,
  /// the share rows.
  final String? Function()? userId;
  final Future<String?> Function(String user)? readPerson;
  final Future<Object?> Function(String name, Map<String, Object?>? params)?
  call;
  final Future<List<Map<String, Object?>>> Function(
    String person,
    int afterSeq,
    int limit,
  )?
  readRows;
  final Future<List<Map<String, Object?>>> Function(String person)? readShares;

  /// Tests pass these too; the defaults use the `body-photos` bucket: a page
  /// of `body_photos` rows, upload `<path>`, remove paths, download `<path>`,
  /// list the file names of a folder (a page of 100 from an offset).
  final Future<List<Map<String, Object?>>> Function(
    String person,
    int afterSeq,
    int limit,
  )?
  readPhotoRows;
  final Future<void> Function(String path, Uint8List bytes)? putFile;
  final Future<void> Function(List<String> paths)? removeFiles;
  final Future<Uint8List> Function(String path)? getFile;
  final Future<List<String>> Function(String folder, int offset)? listFiles;

  String? _person;
  String? _user;

  /// The server's limit of one save.
  static const maxChunk = 100;

  static const _columns =
      'id, measured_at, source, kind, gym_id, weight_kg, body_fat_pct, '
      'muscle_kg, waist_cm, chest_cm, hips_cm, arm_cm, thigh_cm, neck_cm, '
      'body_water_kg, visceral_fat, bmr_kcal, inbody_score, note, '
      'created_at, updated_at, deleted_at, server_seq';

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  Future<String> _me() async {
    final uid = (userId ?? () => _client.auth.currentUser?.id)();
    if (uid == null) throw const UnauthorizedFailure();
    if (_user != uid) {
      _user = uid;
      _person = null;
    }
    final known = _person ??= await (readPerson ?? _readPerson)(uid);
    if (known == null) throw const UnauthorizedFailure();
    return known;
  }

  Future<String?> _readPerson(String uid) async {
    final row = await _client
        .from('people')
        .select('id')
        .eq('auth_user_id', uid)
        .maybeSingle();
    final id = row?['id'];
    return id is String ? id : null;
  }

  Future<Object?> _rpc(String name, Map<String, Object?>? params) async {
    try {
      final custom = call;
      return await (custom != null
          ? custom(name, params)
          : _client.rpc<Object?>(name, params: params));
    } on PostgrestException catch (e) {
      if (e.message.contains('not_shared') || e.message == 'forbidden') {
        throw UnauthorizedFailure(e);
      }
      if (e.message == 'consent_required') {
        throw BodyConsentFailure(BodyConsentProblem.required, e);
      }
      rethrow;
    }
  }

  /// The JSON of one item of `save_body_entries`.
  static Map<String, Object?> toItem(BodyEntry e) {
    if (e.deleted) return {'id': e.id, 'deleted': true};
    return {
      'id': e.id,
      'measured_at': e.measuredAt.toUtc().toIso8601String(),
      'kind': e.kind.name,
      for (final m in BodyMetric.values)
        if (e.values[m] case final v?) m.column: m.integer ? v.round() : v,
      if (e.note != null) 'note': e.note,
      'created_at': e.createdAt.toUtc().toIso8601String(),
      'updated_at': e.updatedAt.toUtc().toIso8601String(),
    };
  }

  @override
  Future<Result<BodySaved>> saveEntries(List<BodyEntry> entries) =>
      guard(() async {
        if (entries.isEmpty) return const BodySaved();
        if (entries.length > maxChunk) {
          throw const FormatException('too many entries');
        }
        await _me();
        final answer = await _rpc('save_body_entries', {
          'p_items': [for (final e in entries) toItem(e)],
        });
        return parseSaved(answer);
      }, retries: retries);

  /// The reply of `save_body_entries` (`{stored, deleted, refused}`).
  static BodySaved parseSaved(Object? answer) {
    if (answer is! Map) throw const FormatException('no answer');
    Set<String> ids(Object? list) => {
      if (list is List)
        for (final id in list)
          if (id is String) id,
    };
    final refused = <String, String>{};
    if (answer['refused'] case final List<Object?> list) {
      for (final item in list) {
        if (item is Map && item['id'] is String) {
          refused[item['id']! as String] = '${item['reason'] ?? 'refused'}';
        }
      }
    }
    return BodySaved(
      stored: ids(answer['stored']),
      deleted: ids(answer['deleted']),
      refused: refused,
    );
  }

  @override
  Future<Result<BodyPage>> pull(int afterSeq, {int limit = 200}) =>
      guard(() async {
        final person = await _me();
        final rows = await (readRows ?? _readRows)(person, afterSeq, limit);
        return parsePage(rows, afterSeq);
      }, retries: retries);

  Future<List<Map<String, Object?>>> _readRows(
    String person,
    int afterSeq,
    int limit,
  ) async {
    final rows = await _client
        .from('body_entries')
        .select(_columns)
        .eq('person_id', person)
        .gt('server_seq', afterSeq)
        .order('server_seq')
        .limit(limit);
    return [for (final r in rows) Map<String, Object?>.from(r)];
  }

  /// A page of rows as the app reads them; rows it can't read are counted in
  /// `skipped` and still move the position on.
  static BodyPage parsePage(List<Map<String, Object?>> rows, int afterSeq) {
    final parsed = <RemoteBodyRow>[];
    var skipped = 0;
    var last = afterSeq;
    for (final row in rows) {
      final seq = _int(row['server_seq']);
      if (seq == null) throw const FormatException('row without a position');
      if (seq > last) last = seq;
      final item = parseRow(row);
      if (item == null) {
        skipped++;
      } else {
        parsed.add(item);
      }
    }
    return BodyPage(
      rows: parsed,
      lastSeq: last,
      received: rows.length,
      skipped: skipped,
    );
  }

  /// One `body_entries` row, or null when it breaks the rules.
  static RemoteBodyRow? parseRow(Map<String, Object?> row) {
    try {
      final id = row['id'];
      final seq = _int(row['server_seq']);
      if (id is! String || !_uuid.hasMatch(id) || seq == null) return null;
      if (row['deleted_at'] != null) return RemoteBodyRow(id: id, seq: seq);
      final source = BodySource.fromName(row['source']);
      final kind = BodyEntryKind.fromName(row['kind']);
      if (source == null || kind == null) return null;
      final values = <BodyMetric, double>{};
      for (final m in BodyMetric.values) {
        final raw = row[m.column];
        if (raw == null) continue;
        final v = raw is num ? raw.toDouble() : double.tryParse('$raw');
        if (v == null || !m.accepts(v)) return null;
        values[m] = v;
      }
      if (values.isEmpty) return null;
      final note = row['note'];
      return RemoteBodyRow(
        id: id,
        seq: seq,
        entry: BodyEntry(
          id: id,
          measuredAt: _date(row['measured_at']),
          source: source,
          kind: kind,
          values: values,
          note: note is String ? note : null,
          createdAt: _date(row['created_at']),
          updatedAt: _date(row['updated_at']),
          gymId: source == BodySource.gym && row['gym_id'] is String
              ? row['gym_id']! as String
              : null,
        ),
      );
    } on Object {
      return null;
    }
  }

  static int? _int(Object? v) => v is num ? v.toInt() : int.tryParse('$v');

  static DateTime _date(Object? v) => DateTime.parse(v! as String).toUtc();

  @override
  Future<Result<List<BodyShare>>> myShares() => guard(() async {
    final person = await _me();
    final rows = await (readShares ?? _readShares)(person);
    return parseShares(rows);
  }, retries: retries);

  Future<List<Map<String, Object?>>> _readShares(String person) async {
    final rows = await _client
        .from('body_shares')
        .select('membership_id, photos')
        .eq('person_id', person);
    return [for (final r in rows) Map<String, Object?>.from(r)];
  }

  static List<BodyShare> parseShares(List<Map<String, Object?>> rows) => [
    for (final r in rows)
      if (r['membership_id'] is String)
        BodyShare(
          membershipId: r['membership_id']! as String,
          photos: r['photos'] == true,
        ),
  ];

  @override
  Future<Result<void>> setShare(
    String membershipId, {
    required bool on,
    required bool photos,
  }) => guard(() async {
    await _rpc('set_body_share', {
      'p_membership_id': membershipId,
      'p_on': on,
      'p_photos': photos,
    });
  }, retries: retries);

  @override
  Future<Result<void>> deleteAll() => guard(() async {
    // The files first: after the rows are gone nothing would list them, and
    // a failure here must leave the account's data as it was so the member
    // can try again (docs/designs/body_progress.md §3.4).
    await _removeAllFiles();
    await _rpc('delete_my_body_data', null);
  }, retries: retries);

  // --- Progress photos ---

  static const bucket = 'body-photos';

  /// The Storage API's page size when listing a folder.
  static const filePage = 100;

  /// The folder listing never goes on for ever.
  static const maxFilePages = 100;

  static const _photoColumns =
      'id, entry_id, pose, created_at, deleted_at, server_seq';

  static final _jpgName = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$',
  );

  /// The JSON of one item of `save_body_photos`.
  static Map<String, Object?> toPhotoItem(BodyPhotoItem p) {
    if (p.deleted) return {'id': p.id, 'deleted': true};
    return {
      'id': p.id,
      'entry_id': p.entryId,
      'pose': p.pose!.name,
      'created_at': p.createdAt!.toUtc().toIso8601String(),
    };
  }

  @override
  Future<Result<BodySaved>> savePhotoRows(List<BodyPhotoItem> items) =>
      guard(() async {
        if (items.isEmpty) return const BodySaved();
        if (items.length > maxChunk) {
          throw const FormatException('too many photos');
        }
        await _me();
        final answer = await _rpc('save_body_photos', {
          'p_items': [for (final p in items) toPhotoItem(p)],
        });
        return parseSaved(answer);
      }, retries: retries);

  /// Runs a Storage API call and keeps only the kind of its error. A Storage
  /// error's text can quote the URL or the path: a lost connection reads
  /// `ClientException: …, uri=https://…/body-photos/<person>/<id>.jpg`, and
  /// monitoring would get it. So the message never goes on: a lost
  /// connection is a [NetworkFailure] (retried, not reported), 401/403 is
  /// [UnauthorizedFailure], 5xx is [ServerFailure], anything else a
  /// [BodyStorageError] with only its status.
  @visibleForTesting
  static Future<T> storageCall<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on StorageException catch (e) {
      throw storageFailure(e.statusCode);
    } on Object catch (e) {
      // A fake or a future client that throws something else.
      if (e is AppFailure || e is FormatException) rethrow;
      throw storageFailure(e.runtimeType.toString());
    }
  }

  /// The error [storageCall] throws for a Storage status (an HTTP code, or
  /// the name of the client's error type when no answer came).
  @visibleForTesting
  static Exception storageFailure(String? status) {
    final cause = BodyStorageError(status);
    final code = int.tryParse(status ?? '');
    if (code == null) {
      return switch (status) {
        'TimeoutException' => TimeoutFailure(cause),
        'ClientException' ||
        'SocketException' ||
        'HttpException' ||
        'HandshakeException' ||
        'TlsException' => NetworkFailure(cause),
        _ => cause,
      };
    }
    if (code == 401 || code == 403) return UnauthorizedFailure(cause);
    if (code >= 500 && code <= 599) return ServerFailure(cause);
    return cause;
  }

  /// The path of a photo in the bucket. The caller's own folder only; the id
  /// must be a UUID (nothing else ever becomes a path).
  Future<String> _path(String id) async {
    if (!_uuid.hasMatch(id)) throw const FormatException('photo id');
    return '${await _me()}/$id.jpg';
  }

  @override
  Future<Result<void>> uploadPhoto(String id, Uint8List bytes) =>
      guard(() async {
        final path = await _path(id);
        await storageCall(() async {
          try {
            await (putFile ?? _putFile)(path, bytes);
          } on StorageException catch (e) {
            // Already there (a retry after the answer was lost): done.
            if (e.statusCode == '409' || e.error == 'Duplicate') return;
            rethrow;
          }
        });
      }, retries: retries);

  Future<void> _putFile(String path, Uint8List bytes) async {
    await _client.storage
        .from(bucket)
        .uploadBinary(
          path,
          bytes,
          fileOptions: const FileOptions(contentType: 'image/jpeg'),
        );
  }

  @override
  Future<Result<void>> deletePhotoFile(String id) => guard(() async {
    final path = await _path(id);
    await storageCall(() => (removeFiles ?? _removeFiles)([path]));
  }, retries: retries);

  Future<void> _removeFiles(List<String> paths) async {
    await _client.storage.from(bucket).remove(paths);
  }

  @override
  Future<Result<Uint8List?>> downloadPhoto(String id) => guard(() async {
    final path = await _path(id);
    return await storageCall(() async {
      try {
        return await (getFile ?? _getFile)(path);
      } on StorageException catch (e) {
        if (e.statusCode == '404') return null;
        rethrow;
      }
    });
  }, retries: retries);

  Future<Uint8List> _getFile(String path) =>
      _client.storage.from(bucket).download(path);

  @override
  Future<Result<BodyPhotoPage>> pullPhotos(int afterSeq, {int limit = 200}) =>
      guard(() async {
        final person = await _me();
        final rows = await (readPhotoRows ?? _readPhotoRows)(
          person,
          afterSeq,
          limit,
        );
        return parsePhotoPage(rows, afterSeq);
      }, retries: retries);

  Future<List<Map<String, Object?>>> _readPhotoRows(
    String person,
    int afterSeq,
    int limit,
  ) async {
    final rows = await _client
        .from('body_photos')
        .select(_photoColumns)
        .eq('person_id', person)
        .gt('server_seq', afterSeq)
        .order('server_seq')
        .limit(limit);
    return [for (final r in rows) Map<String, Object?>.from(r)];
  }

  /// A page of photo rows as the app reads them; a row it can't read still
  /// moves the position on.
  static BodyPhotoPage parsePhotoPage(
    List<Map<String, Object?>> rows,
    int afterSeq,
  ) {
    final parsed = <RemoteBodyPhotoRow>[];
    var last = afterSeq;
    for (final row in rows) {
      final seq = _int(row['server_seq']);
      if (seq == null) throw const FormatException('row without a position');
      if (seq > last) last = seq;
      if (parsePhotoRow(row) case final item?) parsed.add(item);
    }
    return BodyPhotoPage(rows: parsed, lastSeq: last, received: rows.length);
  }

  /// One `body_photos` row, or null when it breaks the rules.
  static RemoteBodyPhotoRow? parsePhotoRow(Map<String, Object?> row) {
    try {
      final id = row['id'];
      final seq = _int(row['server_seq']);
      if (id is! String || !_uuid.hasMatch(id) || seq == null) return null;
      if (row['deleted_at'] != null) {
        return RemoteBodyPhotoRow(id: id, seq: seq);
      }
      final entry = row['entry_id'];
      final pose = BodyPose.fromName(row['pose']);
      if (entry is! String || !_uuid.hasMatch(entry) || pose == null) {
        return null;
      }
      return RemoteBodyPhotoRow(
        id: id,
        seq: seq,
        entryId: entry,
        pose: pose,
        createdAt: _date(row['created_at']),
      );
    } on Object {
      return null;
    }
  }

  @override
  Future<Result<void>> removeAllPhotoFiles() =>
      guard(_removeAllFiles, retries: retries);

  /// Lists the member's folder and removes what is in it, a page of 100 at a
  /// time. Only names that look like our files are removed.
  Future<void> _removeAllFiles() async {
    final person = await _me();
    for (var page = 0; page < maxFilePages; page++) {
      // Removed files drop out of the listing: always read from the start.
      final names = await storageCall(
        () => (listFiles ?? _listFiles)(person, 0),
      );
      final paths = [
        for (final n in names)
          if (_jpgName.hasMatch(n)) '$person/$n',
      ];
      if (paths.isEmpty) return;
      await storageCall(() => (removeFiles ?? _removeFiles)(paths));
      if (names.length < filePage) return;
    }
    // A folder this big means something is wrong: don't say it was erased.
    throw const FormatException('too many files');
  }

  Future<List<String>> _listFiles(String folder, int offset) async {
    final files = await _client.storage
        .from(bucket)
        .list(
          path: folder,
          searchOptions: SearchOptions(offset: offset),
        );
    return [for (final f in files) f.name];
  }
}

/// No account to talk to (no Supabase configured): everything stays local.
class UnconfiguredBodyRemote implements BodyRemote {
  const new();

  static const _no = Failed<Never>(UnauthorizedFailure());

  @override
  Future<Result<BodySaved>> saveEntries(List<BodyEntry> entries) async => _no;

  @override
  Future<Result<BodyPage>> pull(int afterSeq, {int limit = 200}) async => _no;

  @override
  Future<Result<List<BodyShare>>> myShares() async => _no;

  @override
  Future<Result<void>> setShare(
    String membershipId, {
    required bool on,
    required bool photos,
  }) async => _no;

  @override
  Future<Result<void>> deleteAll() async => _no;

  @override
  Future<Result<BodySaved>> savePhotoRows(List<BodyPhotoItem> items) async =>
      _no;

  @override
  Future<Result<void>> uploadPhoto(String id, Uint8List bytes) async => _no;

  @override
  Future<Result<void>> deletePhotoFile(String id) async => _no;

  @override
  Future<Result<Uint8List?>> downloadPhoto(String id) async => _no;

  @override
  Future<Result<BodyPhotoPage>> pullPhotos(
    int afterSeq, {
    int limit = 200,
  }) async => _no;

  @override
  Future<Result<void>> removeAllPhotoFiles() async => _no;
}

/// A Storage API error with only its status: an HTTP code or the client's
/// error type. Never a message, URL or path (see
/// [SupabaseBodyRemote.storageCall]).
@immutable
final class BodyStorageError implements Exception {
  new(String? status)
    : status = status == null || status.length <= 40
          ? status
          : status.substring(0, 40);

  final String? status;

  @override
  String toString() => 'BodyStorageError($status)';
}
