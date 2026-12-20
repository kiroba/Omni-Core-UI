// The storage seam added in the omni_core / omni_core_flutter split
// (Omni-Core-UI #12): LocalEventStore and StargateIdentity run in pure Dart
// on in-memory storage, and refuse to run with no storage at all.
import 'dart:convert';
import 'dart:io';

import 'package:omni_core/omni_core.dart';
import 'package:test/test.dart';

class _FakeHub {
  HttpServer? server;
  final List<Map<String, dynamic>> appended = [];
  bool refuse = false;

  Future<int> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server!.listen((req) async {
      req.response.headers.contentType = ContentType.json;
      if (req.uri.path == '/api/events/append') {
        final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
        if (refuse) {
          req.response.write(jsonEncode({'status': 'ERROR', 'message': 'nope'}));
        } else {
          appended.add(body);
          req.response.write(jsonEncode({'status': 'SUCCESS', 'event_id': '0xhub${appended.length}'}));
        }
      } else {
        req.response.statusCode = 404;
        req.response.write('{}');
      }
      await req.response.close();
    });
    return server!.port;
  }

  Future<void> stop() async => server?.close(force: true);
}

void main() {
  // Order matters: StargateIdentity caches the first identity it loads/creates.
  test('no storage configured: identity and log throw a StateError that says how to fix it', () async {
    expect(StargateIdentity.seedStore, isA<UnconfiguredSeedStore>());
    expect(LocalEventStore.defaultStorage, isA<UnconfiguredEventLogStorage>());
    await expectLater(
        StargateIdentity.loadExistingIdentity(),
        throwsA(isA<StateError>().having((e) => e.message, 'message', contains('useSecureCoreStorage()'))));
    final store = LocalEventStore(); // building one is fine; using it is not
    await expectLater(store.pendingCount(), throwsA(isA<StateError>()));
  });

  test('MemorySeedStore: explicit create mints once, load reuses it', () async {
    final seeds = MemorySeedStore();
    StargateIdentity.seedStore = seeds;
    StargateIdentity.manifestStore = MemoryIdentityManifestStore();
    // Loading alone must not mint (no silent mint, Slice 1).
    await expectLater(StargateIdentity.loadExistingIdentity(),
        throwsA(isA<IdentityNotReadyException>()));
    expect(await seeds.read(), isNull);
    final id = await StargateIdentity.createIdentity();
    final seed = await seeds.read();
    expect(seed, hasLength(32));
    expect((await StargateIdentity.fromSeed(seed!)).pubkeyHex, id.pubkeyHex);
    expect(identical(await StargateIdentity.loadExistingIdentity(), id), isTrue);
  });

  test('append signs and hash-chains events in memory', () async {
    final store = LocalEventStore(storage: MemoryEventLogStorage());
    final a = await store.append('NOTE', {'n': 1});
    final b = await store.append('NOTE', {'n': 2});
    final c = await store.append('OTHER', {'n': 3}, intMs: false);

    expect(a.previousHash, LocalEventStore.genesisHash);
    expect(b.previousHash, a.eventId);
    expect(c.previousHash, b.eventId);
    expect(a.tsMs, isNotNull);
    expect(c.tsMs, isNull);
    for (final e in [a, b, c]) {
      expect(await StargateIdentity.verify(e.toEnvelope()), isTrue);
    }
    expect(await StargateIdentity.verify({...a.toEnvelope(), 'payload': {'n': 9}}), isFalse);

    expect((await store.recent()).map((e) => e.eventId), [c.eventId, b.eventId, a.eventId]);
    expect((await store.recent(action: 'NOTE', limit: 1)).single.eventId, b.eventId);
    expect(await store.pendingCount(), 3);
  });

  test('syncToHubDetailed sends oldest first with the app envelope, stops on refusal', () async {
    final hub = _FakeHub();
    final port = await hub.start();
    addTearDown(hub.stop);
    final client = OmniHubClient(host: '127.0.0.1', ipcPort: port, telemetryPort: port);
    final store = LocalEventStore(storage: MemoryEventLogStorage());
    final a = await store.append('NOTE', {'n': 1});
    final b = await store.append('NOTE', {'n': 2});

    hub.refuse = true;
    final refused = await store.syncToHubDetailed(client);
    expect(refused.sent, 0);
    expect(refused.pending, 2);
    expect(refused.hubReachable, isTrue);
    expect(refused.error, 'nope');

    hub.refuse = false;
    final ok = await store.syncToHubDetailed(client);
    expect(ok.sent, 2);
    expect(ok.pending, 0);
    expect(await store.pendingCount(), 0);
    expect(hub.appended.map((x) => (x['payload'] as Map)['app_event_id']), [a.eventId, b.eventId]);
    final p = hub.appended.first['payload'] as Map;
    expect(p['n'], 1);
    expect(p['app_author_pubkey'], a.authorPubkey);
    expect(p['app_signature'], a.signature);
    expect(p['app_previous_hash'], LocalEventStore.genesisHash);
    expect(p['app_ts'], a.tsMs);
    expect(hub.appended.first['ts'], a.tsMs);

    final rows = await store.recent();
    expect(rows.every((e) => e.synced), isTrue);
    expect(rows.map((e) => e.hubEventId), ['0xhub2', '0xhub1']);
    expect(await store.syncToHub(client), 0);
  });

  test('unreachable hub: nothing marked synced', () async {
    final store = LocalEventStore(storage: MemoryEventLogStorage());
    await store.append('NOTE', {'n': 1});
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final deadPort = probe.port;
    await probe.close();
    final r = await store.syncToHubDetailed(OmniHubClient(host: '127.0.0.1', ipcPort: deadPort, telemetryPort: deadPort));
    expect(r.hubReachable, isFalse);
    expect(r.sent, 0);
    expect(await store.pendingCount(), 1);
  });

  test('defaultStorage is read on every call', () async {
    final store = LocalEventStore();
    final mem = MemoryEventLogStorage();
    LocalEventStore.defaultStorage = mem;
    addTearDown(() => LocalEventStore.defaultStorage = const UnconfiguredEventLogStorage());
    await store.append('NOTE', {'n': 1});
    expect(await mem.pendingCount(), 1);
    expect(identical(store.storage, mem), isTrue);
  });
}
