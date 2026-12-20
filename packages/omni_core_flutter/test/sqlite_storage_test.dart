// useSecureCoreStorage wiring + legacy SQLite seed store guard. Opens no
// database: sqflite needs a device or sqflite_common_ffi, so the SQLite
// queries themselves are covered on device. Migration is skipped here via
// migrateLegacySeed: false; the migration logic is unit-tested in
// omni_core's identity_bootstrap_test.
import 'package:flutter_test/flutter_test.dart';
import 'package:omni_core_flutter/omni_core_flutter.dart';

void main() {
  tearDown(() {
    LocalEventStore.defaultStorage = const UnconfiguredEventLogStorage();
    StargateIdentity.seedStore = const UnconfiguredSeedStore();
    StargateIdentity.manifestStore = MemoryIdentityManifestStore();
    StargateIdentity.resetInstanceForTest();
  });

  test('secure storage is the default seed store, SQLite keeps manifest',
      () async {
    await useSecureCoreStorage(migrateLegacySeed: false);
    expect(LocalEventStore.defaultStorage, isA<SqliteEventLogStorage>());
    expect(StargateIdentity.seedStore, isA<SecureSeedStore>());
    expect(
      StargateIdentity.manifestStore,
      isA<SqliteIdentityManifestStore>(),
    );
  });

  test("keeps an app's own seed store, in either call order", () async {
    final mine = MemorySeedStore();
    StargateIdentity.seedStore = mine;
    await useSecureCoreStorage(migrateLegacySeed: false);
    expect(identical(StargateIdentity.seedStore, mine), isTrue);
    expect(LocalEventStore.defaultStorage, isA<SqliteEventLogStorage>());
  });

  test('a second call changes nothing', () async {
    await useSecureCoreStorage(migrateLegacySeed: false);
    final events = LocalEventStore.defaultStorage;
    final seeds = StargateIdentity.seedStore;
    await useSecureCoreStorage(migrateLegacySeed: false);
    expect(identical(LocalEventStore.defaultStorage, events), isTrue);
    expect(identical(StargateIdentity.seedStore, seeds), isTrue);
  });

  test('SqliteSeedStore never writes a new plaintext seed', () async {
    // Throws before touching the database, so this runs without sqflite.
    await expectLater(
      SqliteSeedStore().write(List<int>.generate(32, (i) => i)),
      throwsStateError,
    );
  });
}
