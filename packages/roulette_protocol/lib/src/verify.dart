import 'package:roulette_engine/roulette_engine.dart';

import 'dtos.dart';

/// What the client could check about a settled round. Every field is an
/// independent check; [ok] is true only if all pass.
final class RoundVerification {
  /// Creates a result.
  const RoundVerification({
    required this.wellFormed,
    required this.roundIdMatches,
    required this.commitmentMatchesRequest,
    required this.nonceMatchesRequest,
    required this.requestEchoMatches,
    required this.seedHashMatches,
    required this.pocketMatches,
    required this.outcomesMatch,
    required this.totalsMatch,
  });

  /// A result with every check failed.
  static const RoundVerification failed = RoundVerification(
    wellFormed: false,
    roundIdMatches: false,
    commitmentMatchesRequest: false,
    nonceMatchesRequest: false,
    requestEchoMatches: false,
    seedHashMatches: false,
    pocketMatches: false,
    outcomesMatch: false,
    totalsMatch: false,
  );

  /// Both objects satisfy every invariant the JSON parsers enforce (bet
  /// counts, ranges, totals, formats), even if built by constructors.
  final bool wellFormed;

  /// The response answers the request's round id.
  final bool roundIdMatches;

  /// The response was locked under the commitment the request expected.
  final bool commitmentMatchesRequest;

  /// The response used the nonce the request expected. Without this a server
  /// could try nonces after seeing the client seed and keep a favourable one.
  final bool nonceMatchesRequest;

  /// The response repeats the request's client seed, ruleset id and La
  /// Partage setting.
  final bool requestEchoMatches;

  /// SHA-256 of the revealed server seed equals the commitment.
  final bool seedHashMatches;

  /// The pocket recomputed from the seeds and nonce equals the response's.
  final bool pocketMatches;

  /// Settling the request's bets on that pocket reproduces every outcome.
  final bool outcomesMatch;

  /// Total staked, total returned and net match the recomputed settlement.
  final bool totalsMatch;

  /// True when every check passes.
  bool get ok =>
      wellFormed &&
      roundIdMatches &&
      commitmentMatchesRequest &&
      nonceMatchesRequest &&
      requestEchoMatches &&
      seedHashMatches &&
      pocketMatches &&
      outcomesMatch &&
      totalsMatch;
}

/// Recomputes everything a client can check about [response] from the
/// revealed seed, with the same engine code the server uses. Pure; never
/// throws (malformed input yields failed checks).
RoundVerification verifyRound(RoundRequest request, RoundResponse response) {
  try {
    // Reuse the parsers as the single definition of "well formed".
    var wellFormed = true;
    try {
      RoundRequest.fromJson(request.toJson());
      RoundResponse.fromJson(response.toJson());
    } on FormatException {
      wellFormed = false;
    }
    final proof = FairRng.verify(
      serverSeedHex: response.revealedServerSeed,
      commitmentHex: response.commitment,
      clientSeed: request.clientSeed,
      nonce: response.nonce,
      claimedPocket: response.pocket,
    );
    final settlement = settle(
      [for (final b in request.bets) Bet(BetSpot.fromId(b.spot), b.amount)],
      response.pocket,
      laPartage: response.laPartage,
    );
    var outcomes = settlement.outcomes.length == response.outcomes.length;
    for (var i = 0; outcomes && i < settlement.outcomes.length; i++) {
      final want = settlement.outcomes[i];
      final got = response.outcomes[i];
      outcomes =
          got.spot == want.bet.spot.id &&
          got.amount == want.bet.amount &&
          got.won == want.won &&
          got.partage == want.partage &&
          got.returned == want.returned;
    }
    return RoundVerification(
      wellFormed: wellFormed,
      nonceMatchesRequest: response.nonce == request.expectedNonce,
      roundIdMatches: response.roundId == request.roundId,
      commitmentMatchesRequest:
          response.commitment == request.expectedCommitment,
      requestEchoMatches:
          response.clientSeed == request.clientSeed &&
          response.rulesetId == request.rulesetId &&
          response.laPartage == request.laPartage,
      seedHashMatches: proof.hashMatches,
      pocketMatches: proof.pocketMatches,
      outcomesMatch: outcomes,
      totalsMatch:
          response.totalStaked == settlement.totalStaked &&
          response.totalReturned == settlement.totalReturned &&
          response.net == settlement.net,
    );
  } on Object {
    return RoundVerification.failed;
  }
}
