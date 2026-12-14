import 'dart:convert';
import 'dart:io';

import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_protocol/roulette_protocol.dart';

/// Fixtures are small subsets of packages/roulette_engine/test/golden
/// (fair_rng_vectors.json and settlement_vectors.json), copied here so this
/// package's tests do not depend on another package's working directory.
List<Map<String, Object?>> _load(String name) =>
    (jsonDecode(File('test/fixtures/$name').readAsStringSync()) as List)
        .cast<Map<String, Object?>>();

/// Fair RNG vectors: serverSeedHex, commitment, clientSeed, nonce, pocket.
final List<Map<String, Object?>> fairVectors = _load('fair_rng_subset.json');

/// Settlement vectors: bets, pocket, laPartage, outcomes, totals.
final List<Map<String, Object?>> settlementVectors = _load(
  'settlement_subset.json',
);

const String uuidA = '123e4567-e89b-42d3-a456-426614174000';
const String uuidB = '9b2d1c3e-5f4a-4b6c-8d7e-0123456789ab';
final String hexA = 'ab' * 32;
final String hexB = 'cd' * 32;

/// A valid request and its honestly settled response, built from fair vector
/// [i] and the bets of settlement vector [j], settled with the engine.
({RoundRequest request, RoundResponse response}) buildRound(
  int i, {
  int j = 0,
  bool laPartage = true,
}) {
  final f = fairVectors[i];
  final bets = <BetDto>[];
  final seen = <String>{};
  for (final b
      in (settlementVectors[j]['bets']! as List).cast<Map<String, Object?>>()) {
    if (seen.add(b['spot']! as String)) {
      bets.add(BetDto(spot: b['spot']! as String, amount: b['amount']! as int));
    }
  }
  final request = RoundRequest(
    roundId: uuidA,
    expectedCommitment: f['commitment']! as String,
    expectedNonce: f['nonce']! as int,
    clientSeed: f['clientSeed']! as String,
    rulesetId: Ruleset.standardId,
    laPartage: laPartage,
    bets: bets,
    appVersion: '1.0.0+1',
  );
  final pocket = f['pocket']! as int;
  final settlement = settle(
    [for (final b in bets) Bet(BetSpot.fromId(b.spot), b.amount)],
    pocket,
    laPartage: laPartage,
  );
  final response = RoundResponse(
    roundId: uuidA,
    rulesetId: Ruleset.standardId,
    laPartage: laPartage,
    clientSeed: request.clientSeed,
    nonce: f['nonce']! as int,
    commitment: f['commitment']! as String,
    revealedServerSeed: f['serverSeedHex']! as String,
    pocket: pocket,
    outcomes: [
      for (final o in settlement.outcomes)
        OutcomeDto(
          spot: o.bet.spot.id,
          amount: o.bet.amount,
          won: o.won,
          partage: o.partage,
          returned: o.returned,
        ),
    ],
    totalStaked: settlement.totalStaked,
    totalReturned: settlement.totalReturned,
    net: settlement.net,
    balance: 10000,
    nextCommitment: hexB,
    settledAt: 1700000000000,
  );
  return (request: request, response: response);
}

SessionResponse sampleSession({bool withUnacked = true}) => SessionResponse(
  balance: 10000,
  ruleset: Ruleset.standard,
  commitment: hexA,
  nonce: 7,
  clientSeed: 'lucky',
  lastResults: const [0, 36, 17],
  unacked: withUnacked ? buildRound(0).response : null,
  serverTime: 1700000000000,
  schemaVersion: protocolSchemaVersion,
);

/// Deep copy of JSON so tests can mutate freely.
Map<String, Object?> clone(Map<String, Object?> m) =>
    jsonDecode(jsonEncode(m)) as Map<String, Object?>;
