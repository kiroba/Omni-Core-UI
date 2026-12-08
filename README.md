# Omni-Core-UI

Shared core for every Omniverse app, in two packages (since 0.3.0, issue #12):

| Package | Path | What it is |
|---|---|---|
| `omni_core` | `packages/omni_core` | Pure Dart, no Flutter: identity, signed local event log, Omni-Hub client, hub feed, credits, OTA sources/download, signaling and mesh telemetry clients. Storage is an interface (`IdentitySeedStore`, `EventLogStorage`). |
| `omni_core_flutter` | `packages/omni_core_flutter` | Thin Flutter layer that re-exports `omni_core`: SQLite storage (`useSqliteCoreStorage()`, `SqliteSeedStore`, `SqliteEventLogStorage`), the OTA installer (`OmniOta`), `OmniNodeWiring`, status badges. |
| `omni_core_ui` | repo root | Compatibility shim: re-exports `omni_core_flutter`, so `import 'package:omni_core_ui/omni_core_ui.dart'` keeps compiling. Removed once no app pins it. |

### Moving an app to 0.3.0
Keep the same git dependency (`url: https://github.com/kiroba/Omni-Core-UI.git`) and bump `ref`. Then add one line at the top of `main()`:

```dart
useSqliteCoreStorage(); // same omni_core.db file and schema as before
```

Without it, the first `StargateIdentity.load()` (when the app set no seed store) or `LocalEventStore` call throws a `StateError` that says this. Apps that set `StargateIdentity.seedStore` keep their store; the call order doesn't matter.

Built from the Gemini "Omni-Hub bundling" blueprint (NotebookLM, Oct 27 2026), with the parts made real.

| Module | What it really does |
|---|---|
| `OmniHubClient` | The app's **only** door out. Talks to the Omni-Hub (local daemon) over loopback: `:9100` telemetry, `:5000` IPC gateway. The daemon alone talks to peers (`:5005` P2P sync, `:9101` UDP discovery). |
| `StargateIdentity` | Per-install Ed25519 key (seed in app-private SQLite). Signs and verifies events in the exact format of `Admin/omni_signing.py`. |
| `LocalEventStore` | Offline-first, signed, hash-chained local log (SQLite). Writes are instant; `syncToHub()` pushes pending events to the hub in order. |
| `OmniOta` | OTA updates. Since 0.1.3 the local Omni Node (daemon v8.30.0+, `127.0.0.1:5000/api/updates/*`) is asked first and GitHub Releases at the same time: the Node's manifest is used only if its Ed25519 signature verifies against the pinned key and it isn't older than GitHub's; the APK comes from the Node by SHA-256, falling back to GitHub on any failure. SHA-256 checked download, Android install prompt. Apps pass the Omni Node local token with `OmniOta.localTokenProvider` (default none: the Node answers 401 and GitHub is used). |
| `MeshStatusBadge`, `HumanVerifiedBadge` | Human-first status: "Mesh online · 1 connected" / "Offline mode", and a HUMAN badge only when a signature truly verifies. |

## Honest limits
- The identity seed isn't in the Android hardware keystore yet.
- `LocalEventStore` is a per-device hash chain, not a Merkle DAG. Merging across devices is the daemon's job.
- Android always shows the install prompt for sideloaded updates. Flutter release builds can't hot-swap Dart code, so a "patch without restart" can only change assets or config.
- Signed manifests turn on when the repo secret `OMNI_OTA_SIGNING_KEY` (64-hex Ed25519 private seed) is set. Until then, manifests rely on HTTPS + SHA-256.

## Roadmap (Nov 30, 2026 cycle)

Two finalized tracks start here, in this order: (1) the **split-package migration** — Omni-Core-UI migrates first, then the apps, one CI-verified PR each (shelved until Nov 30 by design; Flutter 3.50 formalised the deprecations); (2) **envelope encryption S1**, which builds on the migrated package.

## Tests
CI (`tests.yml`, one job "analyze + test (Flutter 3.47.9)") covers all three packages:
- `packages/omni_core`: `dart analyze` + `dart test` (package:test, no Flutter), plus a guard that fails on any Flutter or plugin import. The interop vectors come from the daemon's Python signer, so passing proves byte-for-byte interop (canonical JSON, event ids, signatures).
- `packages/omni_core_flutter`: `flutter analyze` + `flutter test` (widgets, OTA prompt, node wiring, storage wiring).
- repo root (`omni_core_ui` shim): `flutter analyze lib test` + `flutter test` (old names still resolve).

Run the pure-Dart tests locally with `cd packages/omni_core && dart pub get && dart test` (loopback tests need `NO_PROXY=127.0.0.1,localhost` behind a proxy).

---
Split out of kiroba/The-Omniverse (packages/omni_core_ui) with history, Oct 30 2026. Apps depend on it by git tag.
