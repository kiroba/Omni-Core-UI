import 'dart:convert';

import 'package:omni_core/omni_core.dart';
import 'package:sqflite/sqflite.dart' show ConflictAlgorithm;

import 'core_db.dart';
import 'secure_storage.dart';

/// Points omni_core at this package's storage. Call once at the top of
/// main() and **await it** before inspecting/loading the identity, so the
/// legacy-seed migration below has finished first.
///
/// - [LocalEventStore.defaultStorage] becomes [SqliteEventLogStorage]
///   (same `omni_core.db` file/schema as always).
/// - [StargateIdentity.manifestStore] becomes [SqliteIdentityManifestStore]
///   unless the app set a persistent manifest store of its own. The
///   manifest is non-secret and deliberately lives outside secure storage,
///   so losing the secure seed still leaves a trace that routes to
///   recovery instead of a silent fresh mint.
/// - [StargateIdentity.seedStore] becomes [SecureSeedStore]
///   (flutter_secure_storage) unless the app already set its own store.
///   When this call installs the secure store, any legacy plaintext SQLite
///   seed is migrated into it first: copy, read-back verify exact public
///   key, then delete the SQLite copy. A migration mismatch throws and
///   preserves both copies — surface it, do not mint over it.
///
/// Apps that preset their own seed store keep it and are responsible for
/// their own legacy migration (or call [migrateLegacySqliteSeed] against
/// their store) and for setting a persistent manifest store.
Future<void> useSecureCoreStorage({bool migrateLegacySeed = true}) async {
  if (LocalEventStore.defaultStorage is UnconfiguredEventLogStorage) {
    LocalEventStore.defaultStorage = SqliteEventLogStorage();
  }
  if (StargateIdentity.manifestStore is MemoryIdentityManifestStore) {
    StargateIdentity.manifestStore = SqliteIdentityManifestStore();
  }
  if (StargateIdentity.seedStore is UnconfiguredSeedStore) {
    StargateIdentity.seedStore = SecureSeedStore();
    if (migrateLegacySeed) {
      await migrateLegacySqliteSeed();
    }
  }
}

/// Pre-Slice-1 name. It no longer installs the plaintext SQLite seed store:
/// secure storage is the default and SQLite seed storage is legacy
/// migration-only. Existing un-awaited call sites keep compiling, but they
/// should move to `await useSecureCoreStorage()` so migration finishes
/// before the identity is inspected.
@Deprecated('Use await useSecureCoreStorage(). SQLite seed storage is '
    'legacy migration-only; secure storage is the default.')
Future<void> useSqliteCoreStorage() => useSecureCoreStorage();

/// Migrates a legacy plaintext SQLite seed into the configured
/// [StargateIdentity.seedStore], preserving the exact public key and
/// deleting the SQLite copy only after a verified read-back. No-op when no
/// legacy seed exists. Throws (preserving both copies) on corruption or
/// mismatch.
Future<LegacySeedMigrationOutcome> migrateLegacySqliteSeed() {
  return StargateIdentity.bootstrap.migrateLegacySeed(SqliteSeedStore());
}

/// The non-secret identity manifest in the app-private SQLite file (`kv`
/// table). Separate from the secure seed store on purpose: if the seed
/// vanishes, this trace is what makes the next launch a recovery state
/// instead of a silent fresh mint.
class SqliteIdentityManifestStore implements IdentityManifestStore {
  static const String key = 'identity_manifest_v1';

  @override
  Future<IdentityManifest?> read() async {
    final db = await OmniCoreDb.open();
    final rows = await db.query('kv', where: 'k = ?', whereArgs: [key]);
    if (rows.isEmpty) return null;
    // Throws FormatException on a corrupt value: a recovery trace,
    // never a fresh install.
    return IdentityManifest.decode(rows.first['v'] as String);
  }

  @override
  Future<void> write(IdentityManifest manifest) async {
    final db = await OmniCoreDb.open();
    await db.insert(
      'kv',
      {'k': key, 'v': manifest.encode()},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}

/// Legacy plaintext seed location in the app-private SQLite file (`kv`
/// table). **Migration-only since Slice 1:** [read] and [delete] exist so
/// [migrateLegacySqliteSeed] can move an old install's seed into secure
/// storage; [write] refuses, so no new plaintext seed is ever written here.
class SqliteSeedStore implements LegacyIdentitySeedStore {
  static const String key = 'ed25519_seed';

  @override
  Future<List<int>?> read() async {
    final db = await OmniCoreDb.open();
    final rows = await db.query('kv', where: 'k = ?', whereArgs: [key]);
    if (rows.isEmpty) return null;
    return base64Decode(rows.first['v'] as String);
  }

  @override
  Future<void> write(List<int> seed) async {
    throw StateError(
      'SqliteSeedStore is legacy migration-only and never writes a seed. '
      'Use SecureSeedStore (useSecureCoreStorage) for identity storage.',
    );
  }

  /// Removes the SQLite copy (after a verified migration to secure
  /// storage, or an explicit identity reset).
  @override
  Future<void> delete() async {
    final db = await OmniCoreDb.open();
    await db.delete('kv', where: 'k = ?', whereArgs: [key]);
  }
}

/// The signed event log in the app-private SQLite file (`events` table).
/// Same file, schema and queries as LocalEventStore used before the split,
/// so existing installs keep their log and their sync state.
class SqliteEventLogStorage implements EventLogStorage {
  @override
  Future<String?> lastEventId() async {
    final db = await OmniCoreDb.open();
    final last = await db.query('events', columns: ['event_id'], orderBy: 'id DESC', limit: 1);
    return last.isEmpty ? null : last.first['event_id'] as String;
  }

  @override
  Future<void> insert(OmniEvent event) async {
    final db = await OmniCoreDb.open();
    await db.insert('events', {
      'event_id': event.eventId,
      'action': event.action,
      'author_pubkey': event.authorPubkey,
      'previous_hash': event.previousHash,
      'timestamp': event.timestamp,
      'ts_ms': event.tsMs,
      'payload_json': jsonEncode(event.payload),
      'signature': event.signature,
    });
  }

  @override
  Future<List<OmniEvent>> recent({int limit = 50, String? action}) async {
    final db = await OmniCoreDb.open();
    final rows = await db.query('events',
        where: action == null ? null : 'action = ?',
        whereArgs: action == null ? null : [action],
        orderBy: 'id DESC',
        limit: limit);
    return rows.map(_fromRow).toList();
  }

  @override
  Future<int> pendingCount() async {
    final db = await OmniCoreDb.open();
    final r = await db.rawQuery('SELECT COUNT(*) AS n FROM events WHERE synced = 0');
    return (r.first['n'] as int?) ?? 0;
  }

  @override
  Future<List<OmniEvent>> pending() async {
    final db = await OmniCoreDb.open();
    final rows = await db.query('events', where: 'synced = 0', orderBy: 'id ASC');
    return rows.map(_fromRow).toList();
  }

  @override
  Future<void> markSynced(String eventId, String? hubEventId) async {
    final db = await OmniCoreDb.open();
    await db.update('events', {'synced': 1, 'hub_event_id': hubEventId},
        where: 'event_id = ?', whereArgs: [eventId]);
  }

  static OmniEvent _fromRow(Map<String, Object?> r) => OmniEvent(
        eventId: r['event_id'] as String,
        action: r['action'] as String,
        authorPubkey: r['author_pubkey'] as String,
        previousHash: r['previous_hash'] as String,
        timestamp: (r['timestamp'] as num).toDouble(),
        tsMs: (r['ts_ms'] as num?)?.toInt(),
        payload: Map<String, dynamic>.from(jsonDecode(r['payload_json'] as String) as Map),
        signature: r['signature'] as String,
        synced: (r['synced'] as int) == 1,
        hubEventId: r['hub_event_id'] as String?,
      );
}
