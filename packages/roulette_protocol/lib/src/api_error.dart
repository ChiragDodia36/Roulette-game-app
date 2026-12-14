import 'json_reader.dart';

/// Error codes of the API. Wire strings are the `wire` values; an
/// unrecognised string from a newer server decodes to [unknown].
enum ApiErrorCode {
  /// Missing or invalid device token.
  unauthenticated('unauthenticated'),

  /// The commitment the client sent is no longer the live one.
  staleCommitment('stale_commitment'),

  /// The ruleset id is not the current one.
  rulesetChanged('ruleset_changed'),

  /// The bets are malformed or illegal.
  invalidBet('invalid_bet'),

  /// A stack exceeds the limit of its spot.
  spotLimit('spot_limit'),

  /// The table total exceeds the table limit.
  tableLimit('table_limit'),

  /// The stake is more than the balance.
  insufficientBalance('insufficient_balance'),

  /// Another round is already being settled for this device.
  roundInProgress('round_in_progress'),

  /// A top-up is not allowed now.
  topupNotEligible('topup_not_eligible'),

  /// Too many requests.
  rateLimited('rate_limited'),

  /// The app is too old for this server.
  upgradeRequired('upgrade_required'),

  /// The server cannot serve the request right now.
  unavailable('unavailable'),

  /// A code this client does not know (forward compatibility).
  unknown('unknown');

  const ApiErrorCode(this.wire);

  /// The string sent over the wire.
  final String wire;

  /// The code for a wire string; anything unrecognised is [unknown].
  static ApiErrorCode fromWire(String wire) => values.firstWhere(
    (c) => c.wire == wire && c != unknown,
    orElse: () => unknown,
  );
}

/// The body of every non-2xx response: `{code, message, details?}`.
final class ApiError {
  /// Creates an error.
  const ApiError({required this.code, required this.message, this.details});

  /// Machine-readable code.
  final ApiErrorCode code;

  /// Human-readable message, safe to show.
  final String message;

  /// Optional extra data (for example the limit that was hit).
  final Map<String, Object?>? details;

  /// Plain JSON data.
  Map<String, Object?> toJson() => {
    'code': code.wire,
    'message': message,
    if (details != null) 'details': details,
  };

  /// Parses [json]. Throws [FormatException] if it is not an error body.
  /// Unknown codes become [ApiErrorCode.unknown]; unknown fields are ignored.
  static ApiError fromJson(Object? json) {
    final r = JsonReader(json, 'ApiError');
    final details = r.optional('details');
    if (details != null && details is! Map) {
      throw const FormatException('ApiError.details must be an object');
    }
    return ApiError(
      code: ApiErrorCode.fromWire(r.string('code', maxLength: 64)),
      message: r.string('message', minLength: 0, maxLength: 1024),
      details: details == null
          ? null
          : Map<String, Object?>.unmodifiable(
              (details as Map).map((k, v) => MapEntry('$k', v as Object?)),
            ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ApiError &&
      other.code == code &&
      other.message == message &&
      _mapEq(other.details, details);

  @override
  int get hashCode => Object.hash(code, message, details?.length);

  @override
  String toString() => 'ApiError(${code.wire}: $message)';
}

bool _mapEq(Map<String, Object?>? a, Map<String, Object?>? b) => _deepEq(a, b);

/// Type-preserving JSON equality: `1 == 1` but `1 != '1'`.
bool _deepEq(Object? a, Object? b) {
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final e in a.entries) {
      if (!b.containsKey(e.key) || !_deepEq(e.value, b[e.key])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_deepEq(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is Map || b is Map || a is List || b is List) return false;
  return a.runtimeType == b.runtimeType && a == b;
}
