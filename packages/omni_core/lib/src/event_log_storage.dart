import 'local_event_store.dart';

/// Where [LocalEventStore] keeps its rows: the storage seam that keeps
/// omni_core free of Flutter and sqflite.
///
/// Rows are kept in insertion order (the hash chain's order). omni_core_flutter
/// ships `SqliteEventLogStorage`, the SQLite log the package always used; this
/// package ships [MemoryEventLogStorage] for tests and pure-Dart tools.
abstract class EventLogStorage {
  /// The event id of the newest row, or null when the log is empty.
  Future<String?> lastEventId();

  /// Appends one new, not-yet-synced event.
  Future<void> insert(OmniEvent event);

  /// Newest first, at most [limit] rows, only [action] when given.
  Future<List<OmniEvent>> recent({int limit = 50, String? action});

  /// How many rows the hub has not accepted yet.
  Future<int> pendingCount();

  /// Every row the hub has not accepted yet, oldest first.
  Future<List<OmniEvent>> pending();

  /// Marks one row as accepted by the hub, recording the hub's event id.
  Future<void> markSynced(String eventId, String? hubEventId);
}

/// The default [LocalEventStore.defaultStorage] in pure Dart: no storage.
///
/// It throws on use so events are never silently kept only in memory. Flutter
/// apps call `useSqliteCoreStorage()` from omni_core_flutter (or
/// omni_core_ui) at the top of main(), or pass a storage to [LocalEventStore].
class UnconfiguredEventLogStorage implements EventLogStorage {
  const UnconfiguredEventLogStorage();

  static const String message =
      'LocalEventStore has no storage. In a Flutter app call '
      'useSqliteCoreStorage() from omni_core_flutter (or omni_core_ui) at the '
      'top of main(), or pass LocalEventStore(storage: ...).';

  Never _fail() => throw StateError(message);

  @override
  Future<String?> lastEventId() async => _fail();

  @override
  Future<void> insert(OmniEvent event) async => _fail();

  @override
  Future<List<OmniEvent>> recent({int limit = 50, String? action}) async => _fail();

  @override
  Future<int> pendingCount() async => _fail();

  @override
  Future<List<OmniEvent>> pending() async => _fail();

  @override
  Future<void> markSynced(String eventId, String? hubEventId) async => _fail();
}

/// Keeps the log in memory only. For tests and short-lived tools: the log is
/// lost when the process ends.
class MemoryEventLogStorage implements EventLogStorage {
  final List<OmniEvent> _rows = [];

  @override
  Future<String?> lastEventId() async => _rows.isEmpty ? null : _rows.last.eventId;

  @override
  Future<void> insert(OmniEvent event) async {
    if (_rows.any((r) => r.eventId == event.eventId)) {
      throw StateError('duplicate event_id ${event.eventId}');
    }
    _rows.add(_copy(event, synced: false, hubEventId: null));
  }

  @override
  Future<List<OmniEvent>> recent({int limit = 50, String? action}) async => _rows.reversed
      .where((r) => action == null || r.action == action)
      .take(limit)
      .toList();

  @override
  Future<int> pendingCount() async => _rows.where((r) => !r.synced).length;

  @override
  Future<List<OmniEvent>> pending() async => _rows.where((r) => !r.synced).toList();

  @override
  Future<void> markSynced(String eventId, String? hubEventId) async {
    final i = _rows.indexWhere((r) => r.eventId == eventId);
    if (i >= 0) _rows[i] = _copy(_rows[i], synced: true, hubEventId: hubEventId);
  }

  static OmniEvent _copy(OmniEvent e, {required bool synced, required String? hubEventId}) => OmniEvent(
        eventId: e.eventId,
        action: e.action,
        authorPubkey: e.authorPubkey,
        previousHash: e.previousHash,
        timestamp: e.timestamp,
        tsMs: e.tsMs,
        payload: e.payload,
        signature: e.signature,
        synced: synced,
        hubEventId: hubEventId,
      );
}
