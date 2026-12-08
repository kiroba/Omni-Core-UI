// useSqliteCoreStorage wiring. Opens no database: sqflite needs a device or
// sqflite_common_ffi, so the SQLite queries themselves are covered on device.
import 'package:flutter_test/flutter_test.dart';
import 'package:omni_core_flutter/omni_core_flutter.dart';

void main() {
  tearDown(() {
    LocalEventStore.defaultStorage = const UnconfiguredEventLogStorage();
    StargateIdentity.seedStore = const UnconfiguredSeedStore();
  });

  test('sets SQLite event log and seed store when nothing is set', () {
    useSqliteCoreStorage();
    expect(LocalEventStore.defaultStorage, isA<SqliteEventLogStorage>());
    expect(StargateIdentity.seedStore, isA<SqliteSeedStore>());
  });

  test("keeps an app's own seed store, in either call order", () {
    final mine = MemorySeedStore();
    StargateIdentity.seedStore = mine;
    useSqliteCoreStorage();
    expect(identical(StargateIdentity.seedStore, mine), isTrue);
    expect(LocalEventStore.defaultStorage, isA<SqliteEventLogStorage>());
  });

  test('a second call changes nothing', () {
    useSqliteCoreStorage();
    final events = LocalEventStore.defaultStorage;
    useSqliteCoreStorage();
    expect(identical(LocalEventStore.defaultStorage, events), isTrue);
  });
}
