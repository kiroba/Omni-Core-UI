/// Compatibility shim for apps that still import `package:omni_core_ui`.
///
/// Since 0.3.0 the shared core lives in two packages in this repo:
/// `packages/omni_core` (pure Dart) and `packages/omni_core_flutter` (the
/// Flutter layer). This library re-exports the Flutter layer, which
/// re-exports omni_core, so every name the old barrel exported is still here.
///
/// One behavior change: storage is no longer implicit. Call
/// `useSqliteCoreStorage()` at the top of main() to keep the SQLite identity
/// and event log the old package used. The shim goes away once no app pins
/// it (Omni-Core-UI issue #12, rollout step 4).
library omni_core_ui;

export 'package:omni_core_flutter/omni_core_flutter.dart';
