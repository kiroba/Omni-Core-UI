// No-silent-mint state machine (Identity Survives Updates, Slice 1).
// The properties under test are the safety ones: inspecting/loading never
// creates a seed, a vanished or corrupt seed with a manifest trace opens
// recovery without overwriting anything, and legacy migration preserves the
// exact public key, deleting the legacy copy only after verified read-back.
import 'package:test/test.dart';
import 'package:omni_core/omni_core.dart';

class FakeLegacySeedStore implements LegacyIdentitySeedStore {
  List<int>? seed;
  bool deleted = false;
  FakeLegacySeedStore(this.seed);

  @override
  Future<List<int>?> read() async => seed == null ? null : List<int>.of(seed!);

  @override
  Future<void> write(List<int> value) async => seed = List<int>.of(value);

  @override
  Future<void> delete() async {
    deleted = true;
    seed = null;
  }
}

/// Destination store whose read-back lies, to prove migration keeps legacy.
class LyingSeedStore implements IdentitySeedStore {
  List<int>? stored;
  @override
  Future<List<int>?> read() async =>
      stored == null ? null : List<int>.generate(32, (i) => 255 - i);
  @override
  Future<void> write(List<int> seed) async => stored = List<int>.of(seed);
}

void main() {
  final seedA = List<int>.generate(32, (i) => i);
  final seedB = List<int>.generate(32, (i) => 100 + i);

  Future<IdentityManifest> manifestFor(List<int> seed) async {
    final id = await StargateIdentity.fromSeed(seed);
    return IdentityManifest(
      pubkeyHex: id.pubkeyHex,
      origin: IdentityOrigin.created,
    );
  }

  group('inspect / loadExisting never mint', () {
    test('fresh install: inspect is fresh and creates nothing', () async {
      final seeds = MemorySeedStore();
      final manifests = MemoryIdentityManifestStore();
      final boot = IdentityBootstrap(seedStore: seeds, manifestStore: manifests);

      final inspection = await boot.inspect();
      expect(inspection.isFresh, isTrue);
      expect(await seeds.read(), isNull);
      expect(await manifests.read(), isNull);

      await expectLater(
        boot.loadExisting(),
        throwsA(isA<IdentityNotReadyException>()),
      );
      expect(await seeds.read(), isNull, reason: 'load must not mint');
      expect(await manifests.read(), isNull);
    });

    test('missing seed + manifest => recovery, store unchanged', () async {
      final manifest = await manifestFor(seedA);
      final seeds = MemorySeedStore();
      final manifests = MemoryIdentityManifestStore(manifest);
      final boot = IdentityBootstrap(seedStore: seeds, manifestStore: manifests);

      final inspection = await boot.inspect();
      expect(inspection.needsRecovery, isTrue);
      expect(inspection.recoveryReason, IdentityRecoveryReason.missingSeed);
      expect(inspection.manifest!.pubkeyHex, manifest.pubkeyHex);

      await expectLater(
        boot.loadExisting(),
        throwsA(isA<IdentityNotReadyException>()),
      );
      expect(await seeds.read(), isNull, reason: 'no mint over a trace');
      expect((await manifests.read())!.pubkeyHex, manifest.pubkeyHex);

      // Create/import also refuse without the explicit replace choice.
      await expectLater(
        boot.create(),
        throwsA(isA<IdentityNotReadyException>()),
      );
      await expectLater(
        boot.importSeed(seedB),
        throwsA(isA<IdentityNotReadyException>()),
      );
      expect(await seeds.read(), isNull);
    });

    test('corrupt seed + manifest => recovery, no overwrite', () async {
      final manifest = await manifestFor(seedA);
      final corrupt = <int>[1, 2, 3];
      final seeds = MemorySeedStore(corrupt);
      final manifests = MemoryIdentityManifestStore(manifest);
      final boot = IdentityBootstrap(seedStore: seeds, manifestStore: manifests);

      final inspection = await boot.inspect();
      expect(inspection.needsRecovery, isTrue);
      expect(inspection.recoveryReason, IdentityRecoveryReason.corruptSeed);

      await expectLater(
        boot.loadExisting(),
        throwsA(isA<IdentityNotReadyException>()),
      );
      expect(await seeds.read(), corrupt, reason: 'corrupt seed preserved');
      expect((await manifests.read())!.pubkeyHex, manifest.pubkeyHex);
    });

    test('seed deriving a different pubkey than manifest => recovery',
        () async {
      final manifest = await manifestFor(seedA);
      final seeds = MemorySeedStore(seedB);
      final boot = IdentityBootstrap(
        seedStore: seeds,
        manifestStore: MemoryIdentityManifestStore(manifest),
      );
      final inspection = await boot.inspect();
      expect(inspection.needsRecovery, isTrue);
      expect(
        inspection.recoveryReason,
        IdentityRecoveryReason.pubkeyMismatch,
      );
      expect(await seeds.read(), seedB, reason: 'nothing overwritten');
    });
  });

  group('explicit create / import', () {
    test('explicit create mints once and records a created manifest',
        () async {
      final seeds = MemorySeedStore();
      final manifests = MemoryIdentityManifestStore();
      final boot = IdentityBootstrap(seedStore: seeds, manifestStore: manifests);

      final identity = await boot.create();
      expect(await seeds.read(), isNotNull);
      final manifest = await manifests.read();
      expect(manifest!.pubkeyHex, identity.pubkeyHex);
      expect(manifest.origin, IdentityOrigin.created);
      expect(manifest.backupAcknowledged, isFalse);

      final loaded = await boot.loadExisting();
      expect(loaded.pubkeyHex, identity.pubkeyHex);

      // A second create without replace is refused.
      await expectLater(
        boot.create(),
        throwsA(isA<IdentityNotReadyException>()),
      );
    });

    test('explicit import preserves the imported public key', () async {
      final expected = await StargateIdentity.fromSeed(seedA);
      final seeds = MemorySeedStore();
      final manifests = MemoryIdentityManifestStore();
      final boot = IdentityBootstrap(seedStore: seeds, manifestStore: manifests);

      final identity = await boot.importSeed(seedA);
      expect(identity.pubkeyHex, expected.pubkeyHex);
      expect((await manifests.read())!.origin, IdentityOrigin.imported);
      expect((await boot.loadExisting()).pubkeyHex, expected.pubkeyHex);
    });

    test('import into recovery state needs the explicit replace choice',
        () async {
      final manifest = await manifestFor(seedA);
      final seeds = MemorySeedStore();
      final manifests = MemoryIdentityManifestStore(manifest);
      final boot = IdentityBootstrap(seedStore: seeds, manifestStore: manifests);

      // Recovery by importing the original seed back, explicitly.
      final identity = await boot.importSeed(seedA, replaceExisting: true);
      expect(identity.pubkeyHex, manifest.pubkeyHex);
      expect((await boot.inspect()).isReady, isTrue);
    });

    test('legacy seed without manifest backfills on loadExisting', () async {
      final expected = await StargateIdentity.fromSeed(seedA);
      final manifests = MemoryIdentityManifestStore();
      final boot = IdentityBootstrap(
        seedStore: MemorySeedStore(seedA),
        manifestStore: manifests,
      );
      expect((await boot.inspect()).isReady, isTrue);
      expect(await manifests.read(), isNull, reason: 'inspect writes nothing');

      final identity = await boot.loadExisting();
      expect(identity.pubkeyHex, expected.pubkeyHex);
      final manifest = await manifests.read();
      expect(manifest!.pubkeyHex, expected.pubkeyHex);
      expect(manifest.origin, IdentityOrigin.existing);
    });

    test('backup acknowledgement flips only the manifest flag', () async {
      final manifests = MemoryIdentityManifestStore();
      final boot = IdentityBootstrap(
        seedStore: MemorySeedStore(seedA),
        manifestStore: manifests,
      );
      await boot.loadExisting();
      final manifest = await boot.acknowledgeBackup();
      expect(manifest.backupAcknowledged, isTrue);
      expect((await manifests.read())!.backupAcknowledged, isTrue);
    });
  });

  group('legacy migration', () {
    test('preserves exact public key, deletes legacy after verified write',
        () async {
      final expected = await StargateIdentity.fromSeed(seedA);
      final legacy = FakeLegacySeedStore(seedA);
      final destination = MemorySeedStore();
      final manifests = MemoryIdentityManifestStore();
      final boot = IdentityBootstrap(
        seedStore: destination,
        manifestStore: manifests,
      );

      final outcome = await boot.migrateLegacySeed(legacy);
      expect(outcome, LegacySeedMigrationOutcome.migrated);
      expect(await destination.read(), seedA);
      expect(
        (await StargateIdentity.fromSeed((await destination.read())!))
            .pubkeyHex,
        expected.pubkeyHex,
      );
      expect(legacy.deleted, isTrue);
      expect(await legacy.read(), isNull);
      expect((await manifests.read())!.pubkeyHex, expected.pubkeyHex);
      expect((await boot.loadExisting()).pubkeyHex, expected.pubkeyHex);
    });

    test('no legacy seed is a no-op and mints nothing', () async {
      final destination = MemorySeedStore();
      final boot = IdentityBootstrap(
        seedStore: destination,
        manifestStore: MemoryIdentityManifestStore(),
      );
      expect(
        await boot.migrateLegacySeed(FakeLegacySeedStore(null)),
        LegacySeedMigrationOutcome.noLegacySeed,
      );
      expect(await destination.read(), isNull);
      expect((await boot.inspect()).isFresh, isTrue);
    });

    test('read-back mismatch preserves the legacy copy', () async {
      final legacy = FakeLegacySeedStore(seedA);
      final boot = IdentityBootstrap(
        seedStore: LyingSeedStore(),
        manifestStore: MemoryIdentityManifestStore(),
      );
      await expectLater(boot.migrateLegacySeed(legacy), throwsStateError);
      expect(legacy.deleted, isFalse);
      expect(await legacy.read(), seedA);
    });

    test('different destination identity preserves both copies', () async {
      final legacy = FakeLegacySeedStore(seedA);
      final destination = MemorySeedStore(seedB);
      final boot = IdentityBootstrap(
        seedStore: destination,
        manifestStore: MemoryIdentityManifestStore(),
      );
      await expectLater(boot.migrateLegacySeed(legacy), throwsStateError);
      expect(legacy.deleted, isFalse);
      expect(await legacy.read(), seedA);
      expect(await destination.read(), seedB);
    });

    test('corrupt legacy seed is preserved untouched', () async {
      final legacy = FakeLegacySeedStore(<int>[9, 9]);
      final destination = MemorySeedStore();
      final boot = IdentityBootstrap(
        seedStore: destination,
        manifestStore: MemoryIdentityManifestStore(),
      );
      await expectLater(boot.migrateLegacySeed(legacy), throwsStateError);
      expect(legacy.deleted, isFalse);
      expect(await destination.read(), isNull);
    });
  });

  group('manifest encoding', () {
    test('round-trips and carries no seed material', () async {
      final manifest = await manifestFor(seedA);
      final decoded = IdentityManifest.decode(manifest.encode());
      expect(decoded.pubkeyHex, manifest.pubkeyHex);
      expect(decoded.origin, IdentityOrigin.created);
      expect(manifest.encode(), isNot(contains('seed')));
    });

    test('corrupt manifest value is a recovery trace, not a fresh install',
        () async {
      final boot = IdentityBootstrap(
        seedStore: MemorySeedStore(),
        manifestStore: _CorruptManifestStore(),
      );
      final inspection = await boot.inspect();
      expect(inspection.needsRecovery, isTrue);
      expect(
        inspection.recoveryReason,
        IdentityRecoveryReason.corruptManifest,
      );
    });
  });

  group('StargateIdentity compatibility shim', () {
    tearDown(() {
      StargateIdentity.resetInstanceForTest();
      StargateIdentity.seedStore = const UnconfiguredSeedStore();
      StargateIdentity.manifestStore = MemoryIdentityManifestStore();
    });

    test('load() no longer mints on a fresh install', () async {
      final seeds = MemorySeedStore();
      StargateIdentity.seedStore = seeds;
      StargateIdentity.manifestStore = MemoryIdentityManifestStore();
      // ignore: deprecated_member_use
      await expectLater(
        StargateIdentity.load(),
        throwsA(isA<IdentityNotReadyException>()),
      );
      expect(await seeds.read(), isNull);
    });

    test('explicit create then loadExistingIdentity round-trips', () async {
      StargateIdentity.seedStore = MemorySeedStore();
      StargateIdentity.manifestStore = MemoryIdentityManifestStore();
      expect((await StargateIdentity.inspectIdentity()).isFresh, isTrue);
      final created = await StargateIdentity.createIdentity();
      StargateIdentity.resetInstanceForTest();
      final loaded = await StargateIdentity.loadExistingIdentity();
      expect(loaded.pubkeyHex, created.pubkeyHex);
    });
  });
}

class _CorruptManifestStore implements IdentityManifestStore {
  @override
  Future<IdentityManifest?> read() async =>
      throw const FormatException('bad manifest');
  @override
  Future<void> write(IdentityManifest manifest) async {}
}
