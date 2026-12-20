import 'dart:convert';
import 'dart:math';

import 'stargate_identity.dart';

/// No-silent-mint identity bootstrap (Identity Survives Updates, Slice 1).
///
/// The rule this file exists to enforce: **loading an identity never creates
/// one.** A seed is written only by an explicit [IdentityBootstrap.create] or
/// [IdentityBootstrap.importSeed] call — the calls behind the first-launch
/// "Create my Halo identity" / "Import an existing identity" choice.
///
/// States ([IdentityBootstrap.inspect], which writes nothing):
/// - [IdentityBootstrapState.fresh]: no seed and no manifest trace. Nothing
///   is minted until the person chooses create or import.
/// - [IdentityBootstrapState.ready]: a valid seed is present and, when a
///   manifest exists, it derives the manifest's public key.
/// - [IdentityBootstrapState.recoveryRequired]: someone lived here (a
///   manifest trace exists, or a seed value is present but unreadable) and
///   the seed is missing, corrupt, or derives a different public key.
///   Nothing is minted and nothing is overwritten; the app shows recovery.
///
/// The [IdentityManifest] is the non-secret trace that makes "seed vanished"
/// distinguishable from "brand-new install". Keep it somewhere that survives
/// losing the seed store (omni_core_flutter keeps it in SQLite while the seed
/// lives in secure storage).

/// How the identity on this install came to be.
enum IdentityOrigin {
  /// Minted here by an explicit create choice.
  created,

  /// Brought here by an explicit import (recovery kit / transfer code).
  imported,

  /// Already present before manifests existed (legacy install, backfilled
  /// on first load, or migrated from the legacy SQLite seed store).
  existing,
}

/// Non-secret local record that an identity lives (or lived) on this install.
/// Safe to display and to keep outside secure storage: it contains no seed.
class IdentityManifest {
  static const int currentVersion = 1;

  final int version;
  final String pubkeyHex;
  final IdentityOrigin origin;

  /// Seed-storage format generation (1 = legacy plaintext SQLite,
  /// 2 = secure storage). Recorded so migrations can tell what they moved.
  final int storageVersion;

  /// True once the person acknowledged they have a backup/recovery path.
  /// Apps gate value-bearing actions on this; play is never blocked.
  final bool backupAcknowledged;

  /// When this manifest was first written, ms since epoch (0 if unknown).
  final int recordedAtMs;

  const IdentityManifest({
    this.version = currentVersion,
    required this.pubkeyHex,
    required this.origin,
    this.storageVersion = 2,
    this.backupAcknowledged = false,
    this.recordedAtMs = 0,
  });

  String get shortId =>
      '${pubkeyHex.substring(0, 4)}…${pubkeyHex.substring(pubkeyHex.length - 4)}';

  IdentityManifest copyWith({bool? backupAcknowledged, int? storageVersion}) {
    return IdentityManifest(
      version: version,
      pubkeyHex: pubkeyHex,
      origin: origin,
      storageVersion: storageVersion ?? this.storageVersion,
      backupAcknowledged: backupAcknowledged ?? this.backupAcknowledged,
      recordedAtMs: recordedAtMs,
    );
  }

  Map<String, dynamic> toJson() => {
        'version': version,
        'pubkeyHex': pubkeyHex,
        'origin': origin.name,
        'storageVersion': storageVersion,
        'backupAcknowledged': backupAcknowledged,
        'recordedAtMs': recordedAtMs,
      };

  String encode() => jsonEncode(toJson());

  /// Throws [FormatException] on anything that is not a well-formed
  /// manifest. Callers treat that as a trace that needs recovery, never as
  /// permission to mint over it.
  factory IdentityManifest.fromJson(Map<String, dynamic> json) {
    final pubkey = json['pubkeyHex'];
    if (pubkey is! String || pubkey.length != 64) {
      throw const FormatException('identity manifest: bad pubkeyHex');
    }
    final originName = json['origin'];
    final origin = IdentityOrigin.values.where((o) => o.name == originName);
    if (origin.isEmpty) {
      throw const FormatException('identity manifest: bad origin');
    }
    return IdentityManifest(
      version: (json['version'] as num?)?.toInt() ?? currentVersion,
      pubkeyHex: pubkey,
      origin: origin.first,
      storageVersion: (json['storageVersion'] as num?)?.toInt() ?? 2,
      backupAcknowledged: json['backupAcknowledged'] == true,
      recordedAtMs: (json['recordedAtMs'] as num?)?.toInt() ?? 0,
    );
  }

  factory IdentityManifest.decode(String encoded) {
    final decoded = jsonDecode(encoded);
    if (decoded is! Map) {
      throw const FormatException('identity manifest: not an object');
    }
    return IdentityManifest.fromJson(Map<String, dynamic>.from(decoded));
  }
}

/// Where the non-secret [IdentityManifest] lives.
abstract class IdentityManifestStore {
  /// The stored manifest, or null if none was ever written.
  /// Throws if a stored value exists but cannot be decoded.
  Future<IdentityManifest?> read();
  Future<void> write(IdentityManifest manifest);
}

/// In-memory manifest store. This is the pure-Dart default so existing call
/// sites keep compiling, but it forgets the trace when the process ends —
/// Flutter apps get the persistent SQLite manifest store from
/// `useSecureCoreStorage()` (omni_core_flutter), and apps with their own
/// seed store must set a persistent manifest store during adoption.
class MemoryIdentityManifestStore implements IdentityManifestStore {
  IdentityManifest? _manifest;

  MemoryIdentityManifestStore([this._manifest]);

  @override
  Future<IdentityManifest?> read() async => _manifest;

  @override
  Future<void> write(IdentityManifest manifest) async => _manifest = manifest;
}

enum IdentityBootstrapState { fresh, ready, recoveryRequired }

enum IdentityRecoveryReason {
  /// Manifest trace exists but the seed is gone.
  missingSeed,

  /// A seed value exists but is unreadable or not a 32-byte seed.
  corruptSeed,

  /// The seed derives a different public key than the manifest records.
  pubkeyMismatch,

  /// A manifest value exists but cannot be decoded.
  corruptManifest,
}

/// Result of [IdentityBootstrap.inspect]. Inspecting writes nothing.
class IdentityBootstrapInspection {
  final IdentityBootstrapState state;
  final IdentityManifest? manifest;

  /// The loaded identity; non-null only when [state] is ready.
  final StargateIdentity? identity;

  /// Why recovery is required; non-null only in the recovery state.
  final IdentityRecoveryReason? recoveryReason;

  const IdentityBootstrapInspection._(
    this.state, {
    this.manifest,
    this.identity,
    this.recoveryReason,
  });

  bool get isFresh => state == IdentityBootstrapState.fresh;
  bool get isReady => state == IdentityBootstrapState.ready;
  bool get needsRecovery => state == IdentityBootstrapState.recoveryRequired;
}

/// Thrown by load-existing/create/import when the current state does not
/// allow the operation. Carries the [inspection] so the UI can route to
/// first-launch choice or recovery without re-inspecting.
class IdentityNotReadyException implements Exception {
  final IdentityBootstrapInspection inspection;
  final String message;

  const IdentityNotReadyException(this.inspection, this.message);

  @override
  String toString() => 'IdentityNotReadyException: $message '
      '(state: ${inspection.state.name}'
      '${inspection.recoveryReason == null ? '' : ', reason: ${inspection.recoveryReason!.name}'})';
}

/// A seed store that also holds a legacy copy which migration may delete
/// after a verified move (the plaintext SQLite store in omni_core_flutter).
abstract class LegacyIdentitySeedStore implements IdentitySeedStore {
  Future<void> delete();
}

enum LegacySeedMigrationOutcome {
  /// No legacy seed existed; nothing moved.
  noLegacySeed,

  /// Legacy seed moved to the destination, verified, legacy copy deleted.
  migrated,

  /// Destination already held the same seed; legacy copy deleted.
  alreadyMigrated,
}

/// The identity state machine over a seed store + manifest store.
class IdentityBootstrap {
  final IdentitySeedStore seedStore;
  final IdentityManifestStore manifestStore;

  /// Storage generation recorded in manifests this bootstrap writes.
  final int storageVersion;

  const IdentityBootstrap({
    required this.seedStore,
    required this.manifestStore,
    this.storageVersion = 2,
  });

  /// Reads the current state. **Writes nothing, mints nothing.**
  Future<IdentityBootstrapInspection> inspect() async {
    IdentityManifest? manifest;
    try {
      manifest = await manifestStore.read();
    } catch (_) {
      return const IdentityBootstrapInspection._(
        IdentityBootstrapState.recoveryRequired,
        recoveryReason: IdentityRecoveryReason.corruptManifest,
      );
    }

    List<int>? seed;
    try {
      seed = await seedStore.read();
    } on StateError {
      // An unconfigured store is a wiring bug, not a recovery state:
      // surface its message instead of masking it as corruption.
      if (seedStore is UnconfiguredSeedStore) rethrow;
      return IdentityBootstrapInspection._(
        IdentityBootstrapState.recoveryRequired,
        manifest: manifest,
        recoveryReason: IdentityRecoveryReason.corruptSeed,
      );
    } catch (_) {
      // A storage error is not permission to become a new person.
      return IdentityBootstrapInspection._(
        IdentityBootstrapState.recoveryRequired,
        manifest: manifest,
        recoveryReason: IdentityRecoveryReason.corruptSeed,
      );
    }

    if (seed == null) {
      if (manifest == null) {
        return const IdentityBootstrapInspection._(IdentityBootstrapState.fresh);
      }
      return IdentityBootstrapInspection._(
        IdentityBootstrapState.recoveryRequired,
        manifest: manifest,
        recoveryReason: IdentityRecoveryReason.missingSeed,
      );
    }
    if (seed.length != 32) {
      return IdentityBootstrapInspection._(
        IdentityBootstrapState.recoveryRequired,
        manifest: manifest,
        recoveryReason: IdentityRecoveryReason.corruptSeed,
      );
    }

    final identity = await StargateIdentity.fromSeed(seed);
    if (manifest != null && manifest.pubkeyHex != identity.pubkeyHex) {
      return IdentityBootstrapInspection._(
        IdentityBootstrapState.recoveryRequired,
        manifest: manifest,
        recoveryReason: IdentityRecoveryReason.pubkeyMismatch,
      );
    }
    return IdentityBootstrapInspection._(
      IdentityBootstrapState.ready,
      manifest: manifest,
      identity: identity,
    );
  }

  /// Loads the existing identity. Never creates one: fresh and recovery
  /// states throw [IdentityNotReadyException].
  ///
  /// A valid legacy seed with no manifest yet gets its manifest backfilled
  /// here (origin [IdentityOrigin.existing]) so a later seed loss is
  /// detectable. That is the only write load-existing ever makes.
  Future<StargateIdentity> loadExisting() async {
    final inspection = await inspect();
    if (!inspection.isReady) {
      throw IdentityNotReadyException(
        inspection,
        inspection.isFresh
            ? 'No identity yet. Offer Create / Import; nothing is minted '
                'until the person chooses.'
            : 'Identity needs recovery. Do not mint over it.',
      );
    }
    final identity = inspection.identity!;
    if (inspection.manifest == null) {
      await manifestStore.write(_manifestFor(identity, IdentityOrigin.existing));
    }
    return identity;
  }

  /// Explicitly creates a brand-new identity (the first-launch Create
  /// choice). Refuses to overwrite a ready or recovery state unless
  /// [replaceExisting] is true — the break-glass "create a different
  /// identity anyway" choice, which the UI must word plainly.
  Future<StargateIdentity> create({bool replaceExisting = false}) async {
    final inspection = await inspect();
    if (!inspection.isFresh && !replaceExisting) {
      throw IdentityNotReadyException(
        inspection,
        'Refusing to create over an existing identity state without an '
            'explicit replace choice.',
      );
    }
    final rnd = Random.secure();
    final seed = List<int>.generate(32, (_) => rnd.nextInt(256));
    return _install(seed, IdentityOrigin.created);
  }

  /// Explicitly imports an existing 32-byte seed (recovery kit / transfer
  /// code). Same overwrite guard as [create].
  Future<StargateIdentity> importSeed(
    List<int> seed, {
    bool replaceExisting = false,
  }) async {
    if (seed.length != 32) {
      throw ArgumentError('Ed25519 seed must be 32 bytes');
    }
    final inspection = await inspect();
    if (!inspection.isFresh && !replaceExisting) {
      throw IdentityNotReadyException(
        inspection,
        'Refusing to import over an existing identity state without an '
            'explicit replace choice.',
      );
    }
    return _install(List<int>.of(seed), IdentityOrigin.imported);
  }

  /// Records that the person acknowledged their backup/recovery path.
  /// Apps require this before value-bearing actions, never before play.
  Future<IdentityManifest> acknowledgeBackup() async {
    final inspection = await inspect();
    if (!inspection.isReady) {
      throw IdentityNotReadyException(
        inspection,
        'No ready identity to acknowledge a backup for.',
      );
    }
    final manifest = (inspection.manifest ??
            _manifestFor(inspection.identity!, IdentityOrigin.existing))
        .copyWith(backupAcknowledged: true);
    await manifestStore.write(manifest);
    return manifest;
  }

  /// Moves a legacy seed (plaintext SQLite) into [seedStore], preserving the
  /// exact public key. Order is the safety property: write destination,
  /// read it back and verify byte-for-byte + public key, write the manifest
  /// if none exists, and only then delete the legacy copy. Any mismatch
  /// throws and preserves both copies for recovery.
  Future<LegacySeedMigrationOutcome> migrateLegacySeed(
    LegacyIdentitySeedStore legacy,
  ) async {
    final legacySeed = await legacy.read();
    if (legacySeed == null) return LegacySeedMigrationOutcome.noLegacySeed;
    if (legacySeed.length != 32) {
      throw StateError(
        'Legacy identity seed is corrupt (${legacySeed.length} bytes); '
        'preserving it untouched for recovery.',
      );
    }
    final legacyIdentity = await StargateIdentity.fromSeed(legacySeed);

    final manifest = await manifestStore.read();
    if (manifest != null && manifest.pubkeyHex != legacyIdentity.pubkeyHex) {
      throw StateError(
        'Legacy seed does not match the identity manifest; preserving both '
        'copies for recovery.',
      );
    }

    final existing = await seedStore.read();
    if (existing != null) {
      if (!_sameBytes(existing, legacySeed)) {
        throw StateError(
          'Secure store already holds a different identity seed; preserving '
          'both copies for recovery.',
        );
      }
      // Same identity already in the destination: finish the cleanup.
      if (manifest == null) {
        await manifestStore
            .write(_manifestFor(legacyIdentity, IdentityOrigin.existing));
      }
      await legacy.delete();
      return LegacySeedMigrationOutcome.alreadyMigrated;
    }

    await seedStore.write(List<int>.of(legacySeed));
    final readBack = await seedStore.read();
    if (readBack == null || !_sameBytes(readBack, legacySeed)) {
      throw StateError(
        'Secure seed write did not read back identical; legacy copy '
        'preserved for recovery.',
      );
    }
    final migrated = await StargateIdentity.fromSeed(readBack);
    if (migrated.pubkeyHex != legacyIdentity.pubkeyHex) {
      throw StateError(
        'Migrated seed derives a different public key; legacy copy '
        'preserved for recovery.',
      );
    }
    if (manifest == null) {
      await manifestStore
          .write(_manifestFor(legacyIdentity, IdentityOrigin.existing));
    }
    await legacy.delete();
    return LegacySeedMigrationOutcome.migrated;
  }

  Future<StargateIdentity> _install(List<int> seed, IdentityOrigin origin) async {
    await seedStore.write(seed);
    final readBack = await seedStore.read();
    if (readBack == null || !_sameBytes(readBack, seed)) {
      throw StateError(
        'Identity seed write did not read back identical; not recording a '
        'manifest for an identity that may not survive relaunch.',
      );
    }
    final identity = await StargateIdentity.fromSeed(seed);
    await manifestStore.write(_manifestFor(identity, origin));
    return identity;
  }

  IdentityManifest _manifestFor(StargateIdentity identity, IdentityOrigin origin) {
    return IdentityManifest(
      pubkeyHex: identity.pubkeyHex,
      origin: origin,
      storageVersion: storageVersion,
      recordedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  static bool _sameBytes(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
