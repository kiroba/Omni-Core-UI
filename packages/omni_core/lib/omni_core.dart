/// Omniverse shared core, pure Dart (no Flutter).
///
/// One door out: apps never talk to peers directly. Everything leaves the
/// device through the Omni-Hub (the local daemon on loopback), which signs,
/// stores and relays events to the wider OmniNet. See [OmniHubClient].
///
/// Storage is pluggable: [StargateIdentity.seedStore] and
/// [LocalEventStore.defaultStorage] throw until set. Flutter apps get the
/// secure seed store + SQLite event/manifest stores from omni_core_flutter
/// (`useSecureCoreStorage()`). Identity loading never mints: see
/// [IdentityBootstrap].
library omni_core;

export 'src/canonical_json.dart';
export 'src/stargate_identity.dart';
export 'src/identity_bootstrap.dart';
export 'src/local_event_store.dart';
export 'src/event_log_storage.dart';
export 'src/omni_hub_client.dart';
export 'src/hub_credits.dart';
export 'src/hub_feed.dart';
export 'src/ota_download.dart';
export 'src/ota_sources.dart';
