import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_protocol/roulette_protocol.dart';

/// A refusal the HTTP layer turns into `{code, message}` with a status code.
///
/// Services throw this for every expected failure (bad bet, stale
/// commitment, rate limit). Anything else is a bug and becomes a 500.
final class ApiFailure implements Exception {
  /// Creates a failure with a wire [code] and a player-facing [message].
  const ApiFailure(this.code, this.message, {this.status = 400, this.details});

  /// Stable wire code from the protocol.
  final ApiErrorCode code;

  /// Plain-English message safe to show the player. Never contains secrets.
  final String message;

  /// HTTP status to send.
  final int status;

  /// Optional machine-readable extras (for example `{'available': 120}`).
  final Map<String, Object?>? details;

  @override
  String toString() => 'ApiFailure(${code.name}, $status)';
}

/// The authenticated caller, resolved from the bearer token by the HTTP layer.
final class Caller {
  /// Creates a caller for [accountId].
  const Caller(this.accountId);

  /// The account's id (UUID).
  final String accountId;
}

/// Everything the HTTP layer needs from the game. One implementation talks to
/// Postgres; tests can supply a fake. Every method is safe to retry where the
/// protocol says it is idempotent.
abstract interface class GameApi {
  /// Creates an anonymous account with 10,000 chips and its first seed.
  /// Returns the device id, the bearer token (shown once) and the recovery
  /// phrase (12 words, shown once).
  Future<({DeviceCreated device, String recoveryPhrase})> createDevice();

  /// Resolves a bearer token to its caller, or null if unknown or deleted.
  Future<Caller?> authenticate(String token);

  /// Exchanges a recovery phrase for a fresh token (the old one stops working).
  /// Throws [ApiFailure] `unauthenticated` for an unknown phrase.
  Future<DeviceCreated> recover(String phrase);

  /// Balance, ruleset, current commitment and nonce, last results and any
  /// settled-but-unacknowledged round.
  Future<SessionResponse> session(Caller caller);

  /// Validates, settles and reveals one round in a single transaction.
  /// Idempotent by `request.roundId`: a replay returns the stored response.
  Future<RoundResponse> spin(Caller caller, RoundRequest request);

  /// Marks a settled round as shown. Unknown or foreign ids are a no-op.
  Future<void> ack(Caller caller, String roundId);

  /// Settled rounds, newest first, with revealed seeds.
  Future<HistoryPage> history(Caller caller, {String? before, int limit = 20});

  /// Aggregates over the caller's history.
  Future<StatsResponse> stats(Caller caller);

  /// Sets the lucky phrase for future rounds.
  Future<void> setClientSeed(Caller caller, ClientSeedRequest request);

  /// Free top-up when the balance is below the minimum chip. Idempotent by
  /// `request.topupId`.
  Future<TopupResponse> topup(Caller caller, TopupRequest request);

  /// Erases every row for the caller. The token stops working.
  Future<void> deleteMe(Caller caller);

  /// A published ruleset by id, or null.
  Ruleset? ruleset(String id);

  /// True when the database answers. Used only by `/readyz`, never by
  /// `/healthz` (which must not touch the database so the keep-alive ping
  /// lets Neon suspend).
  Future<bool> ready();
}
