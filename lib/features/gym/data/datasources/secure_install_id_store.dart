import 'dart:math';

import 'package:gym_tracker/core/ids/uuid.dart';
import 'package:gym_tracker/features/gym/data/datasources/secret_store.dart';
import 'package:gym_tracker/features/gym/domain/repositories/install_id_store.dart';

/// Makes a random version-4 UUID at first use and keeps it in the secret
/// store. Not a hardware id: reinstalling makes a new one.
class SecureInstallIdStore implements InstallIdStore {
  new(this._store, {Random? random}) : _random = random ?? Random.secure();

  static const storeKey = 'azm.install_id';

  final SecretStore _store;
  final Random _random;
  String? _cached;

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );

  @override
  Future<String> get() async {
    final cached = _cached;
    if (cached != null) return cached;
    String? stored;
    try {
      stored = await _store.read(storeKey);
    } on Object {
      stored = null;
    }
    if (stored != null && _uuid.hasMatch(stored)) return _cached = stored;
    final fresh = _newUuid();
    try {
      await _store.write(storeKey, fresh);
    } on Object {
      // Not saved: this launch still has an id; the next one makes another.
    }
    return _cached = fresh;
  }

  String _newUuid() => Uuid.v4(_random);
}
