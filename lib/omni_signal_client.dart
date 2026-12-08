/// Compatibility shim: the OmniCast signaling client now lives in omni_core.
///
/// Separate entry point, not re-exported from omni_core_ui.dart, so apps that
/// still keep their own copy of this client don't get ambiguous imports.
library omni_signal_client;

export 'package:omni_core/omni_signal_client.dart';
