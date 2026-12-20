import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:omni_core/omni_core.dart';

/// The reviewed secure seed store for every Omniverse app (Slice 1): the
/// identity seed in flutter_secure_storage — Android Keystore-encrypted,
/// iOS Keychain — instead of each app copying its own version, and instead
/// of the legacy plaintext SQLite store, which is migration-only now.
///
/// The seed is stored base64 under [SecureSeedStore.key]. A stored value
/// that does not decode throws [FormatException] on read, which the
/// bootstrap treats as a corrupt-seed recovery state — never as a fresh
/// install and never as permission to overwrite.

/// Minimal key/value seam over the platform secure store, so tests can
/// substitute a fake without a platform channel.
abstract class SecureKeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// [SecureKeyValueStore] backed by flutter_secure_storage.
class FlutterSecureKeyValueStore implements SecureKeyValueStore {
  final FlutterSecureStorage _storage;

  const FlutterSecureKeyValueStore([this._storage = const FlutterSecureStorage()]);

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Identity seed in platform secure storage. This is the default seed store
/// installed by `useSecureCoreStorage()`.
class SecureSeedStore implements IdentitySeedStore {
  static const String key = 'omni_identity_seed_v1';

  final SecureKeyValueStore _backend;

  SecureSeedStore({SecureKeyValueStore? backend})
      : _backend = backend ?? const FlutterSecureKeyValueStore();

  @override
  Future<List<int>?> read() async {
    final encoded = await _backend.read(key);
    if (encoded == null) return null;
    // Throws FormatException on a corrupt value: recovery, not fresh.
    return base64Decode(encoded);
  }

  @override
  Future<void> write(List<int> seed) async {
    if (seed.length != 32) {
      throw ArgumentError('Ed25519 seed must be 32 bytes');
    }
    await _backend.write(key, base64Encode(seed));
  }

  /// Removes the secure copy. Only for an explicit identity reset flow;
  /// the manifest trace must be handled by that flow too, or the next
  /// launch correctly reports recovery instead of fresh.
  Future<void> delete() => _backend.delete(key);
}
