import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import 'canonical_json.dart';
import 'identity_bootstrap.dart';

/// This app install's Ed25519 identity, plus signature checks for any event.
///
/// Signing format is identical to the daemon's omni_signing.py: the signature
/// covers the canonical JSON of {action, author_pubkey, payload, previous_hash,
/// timestamp}, and author_pubkey is the raw public key as 64 hex chars.
///
/// Where the 32-byte seed lives is pluggable ([seedStore]). This pure-Dart
/// package ships no persistent store: the default is [UnconfiguredSeedStore],
/// which throws on use. Flutter apps call `useSecureCoreStorage()` from
/// omni_core_flutter (re-exported by omni_core_ui), which puts the seed in
/// flutter_secure_storage (Keystore-encrypted on Android), migrates any
/// legacy plaintext SQLite seed into it, and keeps the non-secret identity
/// manifest in SQLite. Apps with their own store set [seedStore] and a
/// persistent [manifestStore] before first use.
///
/// **No silent mint (Slice 1): loading never creates an identity.** First
/// launch is an explicit choice — [createIdentity] or [importIdentity] —
/// made after [inspectIdentity] reports the fresh state. A missing/corrupt
/// seed with a manifest trace reports recovery instead of minting over the
/// person who was here. See [IdentityBootstrap].
class StargateIdentity {
  static final Ed25519 _algo = Ed25519();
  static StargateIdentity? _instance;

  /// Seed storage used by the bootstrap calls. Set once, before first use.
  static IdentitySeedStore seedStore = const UnconfiguredSeedStore();

  /// Non-secret identity-manifest storage. The in-memory default keeps
  /// existing call sites compiling but forgets the trace at process end;
  /// `useSecureCoreStorage()` installs the persistent SQLite manifest store,
  /// and apps with their own seed store must set a persistent one.
  static IdentityManifestStore manifestStore = MemoryIdentityManifestStore();

  final SimpleKeyPair _keyPair;
  final String pubkeyHex;

  StargateIdentity._(this._keyPair, this.pubkeyHex);

  /// The state machine over the configured stores.
  static IdentityBootstrap get bootstrap => IdentityBootstrap(
        seedStore: seedStore,
        manifestStore: manifestStore,
      );

  /// Current identity state (fresh / ready / recovery). Writes nothing and
  /// mints nothing; route first-launch and recovery UI from this.
  static Future<IdentityBootstrapInspection> inspectIdentity() =>
      bootstrap.inspect();

  /// Loads the existing identity. Never creates one: fresh and recovery
  /// states throw [IdentityNotReadyException].
  static Future<StargateIdentity> loadExistingIdentity() async {
    if (_instance != null) return _instance!;
    _instance = await bootstrap.loadExisting();
    return _instance!;
  }

  /// Explicitly creates a new identity (first-launch Create choice).
  /// [replaceExisting] is the break-glass "different identity anyway"
  /// choice and must be worded as such in the UI.
  static Future<StargateIdentity> createIdentity({
    bool replaceExisting = false,
  }) async {
    _instance = await bootstrap.create(replaceExisting: replaceExisting);
    return _instance!;
  }

  /// Explicitly imports an existing 32-byte seed (first-launch Import
  /// choice / recovery). Same overwrite guard as [createIdentity].
  static Future<StargateIdentity> importIdentity(
    List<int> seed, {
    bool replaceExisting = false,
  }) async {
    _instance = await bootstrap.importSeed(
      seed,
      replaceExisting: replaceExisting,
    );
    return _instance!;
  }

  /// Compatibility shim for pre-Slice-1 call sites. Semantics changed on
  /// purpose: this now loads the existing identity only and throws
  /// [IdentityNotReadyException] on fresh/recovery states instead of
  /// silently minting. Migrate call sites to [inspectIdentity] +
  /// [loadExistingIdentity] / [createIdentity] / [importIdentity].
  @Deprecated(
    'load() no longer creates an identity. Use inspectIdentity() and then '
    'loadExistingIdentity(), createIdentity(), or importIdentity().',
  )
  static Future<StargateIdentity> load() => loadExistingIdentity();

  /// Drops the cached instance (tests, and after an explicit identity
  /// replacement outside the calls above). Does not touch stored seed or
  /// manifest.
  static void resetInstanceForTest() => _instance = null;

  /// Builds an identity from a raw 32-byte Ed25519 seed (no storage). Used by
  /// the bootstrap and by the interop tests.
  static Future<StargateIdentity> fromSeed(List<int> seed) async {
    if (seed.length != 32) throw ArgumentError('Ed25519 seed must be 32 bytes');
    final kp = await _algo.newKeyPairFromSeed(seed);
    final pub = await kp.extractPublicKey();
    return StargateIdentity._(kp, _hex(pub.bytes));
  }

  /// Short, human-friendly handle for the badge (first 4 + last 4 hex).
  String get shortId => '${pubkeyHex.substring(0, 4)}…${pubkeyHex.substring(pubkeyHex.length - 4)}';

  Future<String> sign(Map<String, dynamic> unsignedEvent) async {
    final msg = utf8.encode(canonicalJson(_struct(unsignedEvent)));
    final sig = await _algo.sign(msg, keyPair: _keyPair);
    return _hex(sig.bytes);
  }

  /// Signs exact bytes with this identity's key; returns a 128-char hex
  /// signature. For protocols with their own canonical form, e.g. the OmniCast
  /// signaling mailbox (mobile/lib/omni_signal_client.dart), so they reuse this
  /// one identity instead of keeping a second key.
  Future<String> signBytes(List<int> message) async {
    final sig = await _algo.sign(message, keyPair: _keyPair);
    return _hex(sig.bytes);
  }

  /// True only if `signature` was made by the key behind `author_pubkey`.
  /// Works for events from this app, the local daemon, or any peer.
  static Future<bool> verify(Map<String, dynamic> event) async {
    try {
      final pub = _unhex(event['author_pubkey'] as String);
      final sig = _unhex(event['signature'] as String);
      if (pub.length != 32 || sig.length != 64) return false;
      final msg = utf8.encode(canonicalJson(_struct(event)));
      return await _algo.verify(
        msg,
        signature: Signature(sig, publicKey: SimplePublicKey(pub, type: KeyPairType.ed25519)),
      );
    } catch (_) {
      return false;
    }
  }

  /// Verifies raw bytes against a hex public key (used for OTA manifests).
  static Future<bool> verifyBytes(List<int> message, String signatureHex, String pubkeyHex) async {
    try {
      final pub = _unhex(pubkeyHex);
      final sig = _unhex(signatureHex);
      if (pub.length != 32 || sig.length != 64) return false;
      return await _algo.verify(
        message,
        signature: Signature(sig, publicKey: SimplePublicKey(pub, type: KeyPairType.ed25519)),
      );
    } catch (_) {
      return false;
    }
  }

  /// Same rules as omni_signing.canonical_event_struct: an event carries
  /// either int-ms "ts" or float-seconds "timestamp", never both.
  static Map<String, dynamic> _struct(Map<String, dynamic> e) {
    final hasTs = e.containsKey('ts');
    final hasLegacy = e.containsKey('timestamp');
    if (hasTs == hasLegacy) {
      throw ArgumentError("event must carry exactly one of 'ts' or 'timestamp'");
    }
    final ts = e['ts'];
    if (hasTs && ts is! int) {
      throw ArgumentError("'ts' must be an integer (milliseconds since epoch)");
    }
    return eventStruct(
      action: e['action'] as String,
      authorPubkey: e['author_pubkey'] as String,
      payload: Map<String, dynamic>.from(e['payload'] as Map),
      previousHash: e['previous_hash'] as String,
      timestamp: hasLegacy ? (e['timestamp'] as num).toDouble() : null,
      tsMs: hasTs ? ts as int : null,
    );
  }

  static String _hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

  static List<int> _unhex(String h) {
    if (h.length.isOdd) throw const FormatException('odd hex');
    return [for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)];
  }
}

/// Where an app keeps its identity seed.
abstract class IdentitySeedStore {
  /// The stored 32-byte seed, or null if none is stored.
  Future<List<int>?> read();
  Future<void> write(List<int> seed);
}

/// The default [StargateIdentity.seedStore] in pure Dart: no storage at all.
///
/// It throws on use so an app can never silently get a fresh identity on
/// every launch. Flutter apps call `useSecureCoreStorage()` (omni_core_flutter)
/// or set their own [IdentitySeedStore] before first use.
class UnconfiguredSeedStore implements IdentitySeedStore {
  const UnconfiguredSeedStore();

  static const String message =
      'StargateIdentity.seedStore is not set. In a Flutter app await '
      'useSecureCoreStorage() from omni_core_flutter (or omni_core_ui) at the '
      'top of main(), or set StargateIdentity.seedStore to your own store.';

  @override
  Future<List<int>?> read() async => throw StateError(message);

  @override
  Future<void> write(List<int> seed) async => throw StateError(message);
}

/// Keeps the seed in memory only. For tests and short-lived tools: the
/// identity is lost when the process ends.
class MemorySeedStore implements IdentitySeedStore {
  List<int>? _seed;

  MemorySeedStore([List<int>? seed]) : _seed = seed == null ? null : List<int>.of(seed);

  @override
  Future<List<int>?> read() async => _seed == null ? null : List<int>.of(_seed!);

  @override
  Future<void> write(List<int> seed) async => _seed = List<int>.of(seed);

  /// Test/recovery helper: simulates the seed vanishing from storage.
  Future<void> delete() async => _seed = null;
}
