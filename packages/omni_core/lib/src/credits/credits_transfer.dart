// Signed credit transfers: the bytes a sender signs and the body the hub
// accepts on POST /api/credits/send. Pure Dart: no transport, no Flutter.
import 'dart:convert';
import 'dart:math';

/// The type string the hub expects on a signed send.
const String kCreditTransferType = 'omni.credits.transfer.v1';

/// Kinds a person may sign. A tip needs [ref] and a pubkey recipient.
const Set<String> kSignedCreditKinds = {'transfer', 'purchase', 'tip'};

/// What the hub calls its own account (fees, credits sent to the platform).
const String kCreditTreasury = 'treasury';

final RegExp _pubkeyRe = RegExp(r'^[0-9a-f]{64}$');
final RegExp _refRe = RegExp(r'^[A-Za-z0-9_.:\-]{1,80}$');
final RegExp _nonceRe = RegExp(r'^[0-9a-f]{16,64}$');

/// The exact bytes the sender signs: every field except "sig", keys sorted,
/// compact, raw UTF-8. Mirrors the daemon's credit_signing_bytes
/// (json.dumps(sort_keys=True, separators=(",", ":"), ensure_ascii=False)).
/// Dart's jsonEncode writes the same bytes for these scalar fields once the
/// keys are inserted in sorted order (same rule as omni_signal_client.dart).
List<int> creditTransferSigningBytes(Map<String, dynamic> transfer) {
  final keys = transfer.keys.where((k) => k != 'sig').toList()..sort();
  final sorted = <String, dynamic>{for (final k in keys) k: transfer[k]};
  return utf8.encode(jsonEncode(sorted));
}

/// A random 32-hex nonce for one transfer.
String newCreditNonce([Random? rnd]) {
  final r = rnd ?? Random.secure();
  return List<int>.generate(16, (_) => r.nextInt(256)).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

bool _hasLoneSurrogate(String s) {
  final u = s.codeUnits;
  for (var i = 0; i < u.length; i++) {
    final c = u[i];
    if (c >= 0xD800 && c <= 0xDBFF) {
      if (i + 1 < u.length && u[i + 1] >= 0xDC00 && u[i + 1] <= 0xDFFF) {
        i++;
        continue;
      }
      return true;
    }
    if (c >= 0xDC00 && c <= 0xDFFF) return true;
  }
  return false;
}

/// Builds and signs a POST /api/credits/send body. [sign] is the sender's
/// StargateIdentity.signBytes. Throws [ArgumentError] for anything the hub
/// would refuse (so the user sees it before a round trip).
Future<Map<String, dynamic>> buildSignedCreditTransfer({
  required String from,
  required String to,
  required int amount,
  required String kind,
  required Future<String> Function(List<int> message) sign,
  String memo = '',
  String? ref,
  String? nonce,
  int? tsMs,
}) async {
  if (!_pubkeyRe.hasMatch(from)) throw ArgumentError('from must be a lowercase 64-hex pubkey');
  if (to != kCreditTreasury && !_pubkeyRe.hasMatch(to)) {
    throw ArgumentError('to must be a lowercase 64-hex pubkey or "treasury"');
  }
  if (from == to) throw ArgumentError('from and to are the same account');
  if (amount < 1 || amount > 1000000) throw ArgumentError('amount must be 1 to 1,000,000 credits');
  if (!kSignedCreditKinds.contains(kind)) throw ArgumentError('kind must be transfer, purchase or tip');
  final m = memo.split('').where((c) => c.codeUnitAt(0) >= 0x20).join().trim();
  if (m.length > 200) throw ArgumentError('memo is longer than 200 characters');
  if (_hasLoneSurrogate(m)) throw ArgumentError('memo has an unpaired surrogate');
  if (ref != null && !_refRe.hasMatch(ref)) throw ArgumentError("ref must be 1-80 chars of A-Z a-z 0-9 _ . : -");
  if (kind == 'tip' && (ref == null || to == kCreditTreasury)) {
    throw ArgumentError('a tip goes to a pubkey and names what it tips (ref)');
  }
  final n = nonce ?? newCreditNonce();
  if (!_nonceRe.hasMatch(n)) throw ArgumentError('nonce must be 16-64 lowercase hex chars');
  final body = <String, dynamic>{
    'type': kCreditTransferType,
    'from': from,
    'to': to,
    'amount': amount,
    'kind': kind,
    'memo': m,
    if (ref != null) 'ref': ref,
    'nonce': n,
    'ts': tsMs ?? DateTime.now().millisecondsSinceEpoch,
  };
  body['sig'] = await sign(creditTransferSigningBytes(body));
  return body;
}
