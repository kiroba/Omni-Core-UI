// The omni_core_ui shim keeps the old imports compiling: every name the
// 0.2.0 barrel exported is still reachable from package:omni_core_ui.
import 'package:flutter_test/flutter_test.dart';
import 'package:omni_core_ui/omni_core_ui.dart';
import 'package:omni_core_ui/omni_mesh_telemetry.dart' as mesh;
import 'package:omni_core_ui/omni_signal_client.dart' as signal;

void main() {
  test('0.2.0 barrel names still resolve through the shim', () {
    final types = <Type>[
      StargateIdentity, IdentitySeedStore, SqliteSeedStore, // stargate_identity
      LocalEventStore, OmniEvent, HubSyncResult, // local_event_store
      OmniHubClient, HubCreditsClient, CreditsTransport, // hub client + credits
      HubFeedEvent, FeedEntry, // hub_feed
      OmniNodeWiring, OmniUiStatus, // omni_node_wiring
      OmniOta, OtaSourceResolver, // OTA
      MeshStatusBadge, HumanVerifiedBadge, // widgets
    ];
    expect(types, hasLength(17));
    expect(canonicalJson({'b': 1, 'a': 2}), isA<String>());
    expect(useSqliteCoreStorage, isA<Function>());
  });

  test('separate entry points still resolve', () {
    expect(signal.OmniSignalClient, isNotNull);
    expect(mesh.TelemetryClient, isNotNull);
  });
}
