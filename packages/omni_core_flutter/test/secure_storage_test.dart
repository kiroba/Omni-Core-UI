// SecureSeedStore over a fake backend (no platform channel), plus the
// end-to-end legacy migration shape apps will run: plaintext legacy store
// -> secure store, exact public key preserved, legacy deleted only after
// verified read-back. The state-machine properties themselves are covered
// in omni_core's identity_bootstrap_test.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:omni_core_flutter/omni_core_flutter.dart';

class FakeSecureBackend implements SecureKeyValueStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

class FakeLegacySeedStore implements LegacyIdentitySeedStore {
  List<int>? seed;
  FakeLegacySeedStore(this.seed);

  @override
  Future<List<int>?> read() async => seed == null ? null : List<int>.of(seed!);

  @override
  Future<void> write(List<int> value) async => seed = List<int>.of(value);

  @override
  Future<void> delete() async => seed = null;
}

void main() {
  final seed = List<int>.generate(32, (i) => i);

  test('round-trips a seed through the secure backend', () async {
    final backend = FakeSecureBackend();
    final store = SecureSeedStore(backend: backend);
    expect(await store.read(), isNull);
    await store.write(seed);
    expect(backend.values[SecureSeedStore.key], base64Encode(seed));
    expect(await store.read(), seed);
    await store.delete();
    expect(await store.read(), isNull);
  });

  test('rejects non-32-byte seeds and surfaces corrupt values', () async {
    final backend = FakeSecureBackend();
    final store = SecureSeedStore(backend: backend);
    await expectLater(store.write(<int>[1, 2]), throwsArgumentError);
    backend.values[SecureSeedStore.key] = '!!!not-base64!!!';
    await expectLater(store.read(), throwsFormatException);
  });

  test('legacy SQLite seed migrates into secure store, pubkey preserved',
      () async {
    final expected = await StargateIdentity.fromSeed(seed);
    final legacy = FakeLegacySeedStore(seed);
    final secure = SecureSeedStore(backend: FakeSecureBackend());
    final manifests = MemoryIdentityManifestStore();
    final boot = IdentityBootstrap(
      seedStore: secure,
      manifestStore: manifests,
    );

    final outcome = await boot.migrateLegacySeed(legacy);
    expect(outcome, LegacySeedMigrationOutcome.migrated);
    expect(await legacy.read(), isNull, reason: 'legacy copy deleted');
    expect((await boot.loadExisting()).pubkeyHex, expected.pubkeyHex);
    expect((await manifests.read())!.pubkeyHex, expected.pubkeyHex);
  });

  test('missing secure seed with manifest trace is recovery, not fresh',
      () async {
    final backend = FakeSecureBackend();
    final secure = SecureSeedStore(backend: backend);
    final manifests = MemoryIdentityManifestStore();
    final boot = IdentityBootstrap(
      seedStore: secure,
      manifestStore: manifests,
    );
    final created = await boot.create();

    // Seed vanishes (keystore reset / partial wipe); manifest trace remains.
    await secure.delete();
    final inspection = await boot.inspect();
    expect(inspection.needsRecovery, isTrue);
    expect(inspection.recoveryReason, IdentityRecoveryReason.missingSeed);
    expect(inspection.manifest!.pubkeyHex, created.pubkeyHex);
    expect(await secure.read(), isNull, reason: 'nothing re-minted');
  });
}
