/// Omniverse shared core, Flutter layer.
///
/// Re-exports all of omni_core (pure Dart) and adds what needs Flutter:
/// secure identity storage + SQLite event/manifest storage
/// ([useSecureCoreStorage]), the OTA installer ([OmniOta]), node wiring
/// ([OmniNodeWiring]) and the status badges.
library omni_core_flutter;

export 'package:omni_core/omni_core.dart';

export 'src/secure_storage.dart';
export 'src/sqlite_storage.dart';
export 'src/omni_node_wiring.dart';
export 'src/omni_ota_engine.dart';
export 'src/human_badges.dart';
