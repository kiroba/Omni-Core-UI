import 'dart:convert';

import 'package:omni_core/omni_core.dart';
import 'package:sqflite/sqflite.dart' show ConflictAlgorithm;

import 'core_db.dart';

/// Points omni_core at the app-private SQLite file (`omni_core.db`), the
/// storage this package always used. Call once at the top of main(), before
/// the first [StargateIdentity.load] or [LocalEventStore] write.
///
/// - [LocalEventStore.defaultStorage] becomes [SqliteEventLogStorage].
/// - [StargateIdentity.seedStore] becomes [SqliteSeedStore] only if the app
///   has not set its own store yet (KickBack, OmniCast and Plaza Brawler set
///   theirs), so the call order does not matter.
void useSqliteCoreStorage() {
  if (LocalEventStore.defaultStorage is UnconfiguredEventLogStorage) {
    LocalEventStore.defaultStorage = SqliteEventLogStorage();
  }
  if (StargateIdentity.seedStore is UnconfiguredSeedStore) {
    StargateIdentity.seedStore = SqliteSeedStore();
  }
}

/// The seed in the app-private SQLite file (`kv` table).
/// Not hardware-backed; anyone with root or a backup of app data can read it.
class SqliteSeedStore implements IdentitySeedStore {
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
    final db = await OmniCoreDb.open();
    await db.insert('kv', {'k': key, 'v': base64Encode(seed)}, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Removes the SQLite copy (used after migrating to a stronger store).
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
