import 'dart:async';

import 'omni_hub_client.dart';
import 'credits/credits_models.dart';
import 'credits/credits_transport.dart';

export 'credits/credits_models.dart';
export 'credits/credits_transfer.dart';
export 'credits/credits_transport.dart';

/// Client for the hub daemon's TEST credits ledger (daemon v8.10.0+, signed
/// sends v8.15.0+). Test credits only: no cash value, not redeemable.
///
/// The ledger lives on the hub (Admin/docs/CREDITS_LEDGER.md in
/// kiroba/Omni-Daemon). Apps never keep their own balance: they read it with
/// [balance] / [history] and move credits with [send], a transfer signed by the
/// sender's own key (StargateIdentity.signBytes).
///
///   GET  :5000/api/credits/balance?pubkey=<64 hex>
///   GET  :5000/api/credits/history?pubkey=<64 hex>&limit=1..200
///   POST :5000/api/credits/send   {type, from, to, amount, kind, memo, [ref], nonce, ts, sig}
///
/// Which hub and which token come from the [OmniHubClient] the app already
/// builds from its Hub setting: on loopback the token is Omni Node's local
/// token (Omni Node > Connect apps), sent as "Authorization: Bearer <token>"
/// (daemon v8.20.0+); for a remote hub it is that hub's bearer token.
///
/// Nothing here ever falls back to a local number: when the hub can't be
/// reached the result says so ([CreditsState.unreachable]).
class HubCreditsClient {
  final CreditsTransport transport;

  /// Talks to [hub] over HTTP (the usual case).
  HubCreditsClient(OmniHubClient hub) : transport = HubHttpCreditsTransport(hub);

  /// Talks through any [CreditsTransport]: a relay, a fake in tests, a new link.
  const HubCreditsClient.withTransport(this.transport);

  /// Balance for [pubkey]. On loopback the hub issues the one-time 1,000
  /// welcome grant on first lookup; over a remote hub it reports it as
  /// [CreditBalance.welcomePending] and counts it in [CreditBalance.available].
  Future<CreditsResult<CreditBalance>> balance(String pubkey) async {
    final r = await transport.request('GET', '/api/credits/balance', query: {'pubkey': pubkey});
    return r.map(CreditBalance.fromJson);
  }

  /// Ledger entries touching [pubkey], newest first.
  Future<CreditsResult<CreditHistory>> history(String pubkey, {int limit = 50}) async {
    final r = await transport.request('GET', '/api/credits/history',
        query: {'pubkey': pubkey, 'limit': '${limit.clamp(1, 200)}'});
    return r.map(CreditHistory.fromJson);
  }

  /// Sends a transfer built by [buildSignedCreditTransfer]. An unreachable hub
  /// is retried once with the identical body: the hub applies a (from, nonce)
  /// pair at most once and answers ALREADY_APPLIED to an identical retry, so
  /// re-sending never spends twice.
  Future<CreditsResult<CreditSendReceipt>> send(Map<String, dynamic> signedTransfer) async {
    var r = await transport.request('POST', '/api/credits/send', body: signedTransfer);
    if (r.state == CreditsState.unreachable) {
      r = await transport.request('POST', '/api/credits/send', body: signedTransfer);
    }
    return r.map(CreditSendReceipt.fromJson);
  }
}
