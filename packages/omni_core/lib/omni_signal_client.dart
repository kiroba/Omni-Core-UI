/// OmniCast signaling client (Ed25519-signed mailbox on the local hub).
///
/// Separate entry point, not re-exported from omni_core.dart (or omni_core_ui.dart), so apps that
/// still keep their own copy of this client don't get ambiguous imports.
library omni_signal_client;

export 'src/omni_signal_client.dart';
