// Credits data types: results, balances, history, receipts.
// Pure Dart: no transport, no Flutter. Safe to reuse from any client.

/// How a credits call went.
enum CreditsState {
  /// The hub answered 200.
  ok,

  /// Nothing answered (Omni Node off, network unavailable, wrong address).
  unreachable,

  /// The hub refused the token (401 "local token" / "bearer token").
  unauthorized,

  /// The hub refused the call (403: remote mode off, or a loopback-only path).
  forbidden,

  /// The hub's ledger failed its integrity check (409 with integrity FAILED).
  integrity,

  /// The hub refused this request: bad input (400), bad signature or stale ts
  /// (401 without a token problem), overdraft or nonce reuse (409).
  rejected,

  /// The hub is too old to have the credits ledger (404).
  unsupported,

  /// Anything else.
  error,
}

class CreditsResult<T> {
  final CreditsState state;
  final T? value;
  final int? statusCode;
  final String? message;
  final Map<String, dynamic>? raw;

  const CreditsResult(this.state, {this.value, this.statusCode, this.message, this.raw});

  bool get ok => state == CreditsState.ok && value != null;

  /// The hub could not be used at all (as opposed to refusing one request).
  bool get hubProblem =>
      state == CreditsState.unreachable ||
      state == CreditsState.unauthorized ||
      state == CreditsState.forbidden ||
      state == CreditsState.unsupported ||
      state == CreditsState.integrity;

  factory CreditsResult.fromHttp(int code, Map<String, dynamic>? json) {
    final msg = json?['message']?.toString();
    switch (code) {
      case 200:
        if (json == null) {
          return CreditsResult(CreditsState.error, statusCode: code, message: 'unexpected reply');
        }
        return CreditsResult(CreditsState.ok, value: json as T?, statusCode: code, raw: json);
      case 401:
        // remote_gate: "missing or invalid local token" / "missing or invalid bearer token".
        // credits_send: "bad signature ..." / "stale or future 'ts' ...".
        final tokenProblem = (msg ?? '').contains('token');
        return CreditsResult(tokenProblem ? CreditsState.unauthorized : CreditsState.rejected,
            statusCode: code, message: msg ?? 'HTTP 401', raw: json);
      case 403:
        return CreditsResult(CreditsState.forbidden, statusCode: code, message: msg ?? 'HTTP 403', raw: json);
      case 404:
        return CreditsResult(CreditsState.unsupported,
            statusCode: code, message: 'this hub has no credits ledger (daemon older than v8.10.0)', raw: json);
      case 409:
        final integrity = json?['integrity'] == 'FAILED';
        return CreditsResult(integrity ? CreditsState.integrity : CreditsState.rejected,
            statusCode: code, message: msg ?? 'HTTP 409', raw: json);
      case 400:
        return CreditsResult(CreditsState.rejected, statusCode: code, message: msg ?? 'HTTP 400', raw: json);
      default:
        return CreditsResult(CreditsState.error, statusCode: code, message: msg ?? 'HTTP $code', raw: json);
    }
  }

  CreditsResult<R> map<R>(R Function(Map<String, dynamic>) f) {
    if (state != CreditsState.ok || raw == null) {
      return CreditsResult<R>(state, statusCode: statusCode, message: message, raw: raw);
    }
    try {
      return CreditsResult<R>(CreditsState.ok, value: f(raw!), statusCode: statusCode, raw: raw);
    } catch (e) {
      return CreditsResult<R>(CreditsState.error, statusCode: statusCode, message: 'unexpected reply: $e', raw: raw);
    }
  }
}

int _int(Object? v) => v is int ? v : (v is num ? v.toInt() : int.tryParse('$v') ?? 0);

/// GET /api/credits/balance.
class CreditBalance {
  final String pubkey;
  final int balance;

  /// What the key can spend: [balance] plus an unclaimed welcome grant
  /// (remote-hub lookups only). Show this one.
  final int available;
  final bool welcomePending;

  /// Treasury fee in basis points the hub takes from what a recipient gets.
  final int feeBps;
  final String? hubVersion;

  const CreditBalance({
    required this.pubkey,
    required this.balance,
    required this.available,
    this.welcomePending = false,
    this.feeBps = 0,
    this.hubVersion,
  });

  factory CreditBalance.fromJson(Map<String, dynamic> j) {
    if (j['balance'] == null) throw const FormatException('no balance');
    final bal = _int(j['balance']);
    return CreditBalance(
      pubkey: '${j['pubkey'] ?? ''}',
      balance: bal,
      available: j.containsKey('available') ? _int(j['available']) : bal,
      welcomePending: j['welcome_pending'] == true,
      feeBps: _int(j['fee_bps']),
      hubVersion: j['version']?.toString(),
    );
  }
}

/// One ledger entry as /api/credits/history returns it, from the caller's side.
class CreditEntry {
  final String eventId;
  final String kind; // grant | transfer | purchase | tip | reset
  final String from;
  final String to;
  final int amount;
  final int fee;
  final String memo;
  final String? ref;

  /// Change to the asked-about key's balance (negative = spent).
  final int delta;
  final int balanceAfter;
  final int tsMs;

  /// True when the entry carries the sender's own signature (signed send).
  final bool signedBySender;

  const CreditEntry({
    required this.eventId,
    required this.kind,
    required this.from,
    required this.to,
    required this.amount,
    required this.fee,
    required this.memo,
    this.ref,
    required this.delta,
    required this.balanceAfter,
    required this.tsMs,
    this.signedBySender = false,
  });

  DateTime get time => DateTime.fromMillisecondsSinceEpoch(tsMs);

  factory CreditEntry.fromJson(Map<String, dynamic> j) => CreditEntry(
        eventId: '${j['event_id'] ?? ''}',
        kind: '${j['kind'] ?? ''}',
        from: '${j['from'] ?? ''}',
        to: '${j['to'] ?? ''}',
        amount: _int(j['amount']),
        fee: _int(j['fee']),
        memo: '${j['memo'] ?? ''}',
        ref: j['ref']?.toString(),
        delta: _int(j['delta']),
        balanceAfter: _int(j['balance_after']),
        tsMs: _int(j['ts_ms']),
        signedBySender: j['auth'] is Map,
      );
}

/// GET /api/credits/history.
class CreditHistory {
  final int balance;
  final List<CreditEntry> entries;
  final bool hasMore;

  const CreditHistory({required this.balance, required this.entries, this.hasMore = false});

  factory CreditHistory.fromJson(Map<String, dynamic> j) {
    final list = j['entries'];
    if (list is! List) throw const FormatException('no entries');
    return CreditHistory(
      balance: _int(j['balance']),
      entries: [for (final e in list) if (e is Map<String, dynamic>) CreditEntry.fromJson(e)],
      hasMore: j['has_more'] == true,
    );
  }
}

/// POST /api/credits/send answer (200).
class CreditSendReceipt {
  final String eventId;

  /// The sender's balance after the send.
  final int? balance;

  /// Treasury fee the hub took from what the recipient got (not signed: the
  /// hub sets it from OMNI_TREASURY_FEE_BPS). Null on an ALREADY_APPLIED retry.
  final int? fee;
  final int? amount;

  /// The hub had already applied this exact signed transfer (a safe retry).
  final bool alreadyApplied;

  const CreditSendReceipt({required this.eventId, this.balance, this.fee, this.amount, this.alreadyApplied = false});

  factory CreditSendReceipt.fromJson(Map<String, dynamic> j) {
    final entry = j['entry'];
    return CreditSendReceipt(
      eventId: '${j['event_id'] ?? ''}',
      balance: j['balance'] == null ? null : _int(j['balance']),
      fee: entry is Map ? _int(entry['fee']) : null,
      amount: entry is Map ? _int(entry['amount']) : null,
      alreadyApplied: j['result'] == 'ALREADY_APPLIED',
    );
  }
}
