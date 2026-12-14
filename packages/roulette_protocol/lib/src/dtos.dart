import 'package:roulette_engine/roulette_engine.dart';

import 'json_reader.dart';

/// Version of this wire format. Bumped only for a breaking change.
const int protocolSchemaVersion = 1;

/// Most distinct spots on the table.
const int _maxSpots = 157;

/// Most results the session reports.
const int _maxLastResults = 20;

/// One stake on one spot, as sent to the server.
final class BetDto {
  /// Creates a bet DTO. [fromJson] is the validating entry point.
  const BetDto({required this.spot, required this.amount});

  /// [BetSpot.id], e.g. `split:17-20`.
  final String spot;

  /// Chips staked, positive.
  final int amount;

  /// Plain JSON data.
  Map<String, Object?> toJson() => {'spot': spot, 'amount': amount};

  /// Parses [json]; throws [FormatException] on any invalid input.
  static BetDto fromJson(Object? json) => _bet(json, 'BetDto');

  @override
  bool operator ==(Object other) =>
      other is BetDto && other.spot == spot && other.amount == amount;

  @override
  int get hashCode => Object.hash(spot, amount);
}

BetDto _bet(Object? json, String path) {
  final r = JsonReader(json, path);
  final spot = r.string('spot', maxLength: 64);
  parseSpot(spot, '$path.spot');
  return BetDto(
    spot: spot,
    amount: r.integer('amount', min: 1, max: Ruleset.maxBalance),
  );
}

/// Response to `POST /v1/devices`.
final class DeviceCreated {
  /// Creates the DTO.
  const DeviceCreated({required this.deviceId, required this.token});

  /// Account id, a lowercase UUID.
  final String deviceId;

  /// Bearer token: 32 random bytes as unpadded base64url (43 characters).
  final String token;

  /// Plain JSON data.
  Map<String, Object?> toJson() => {'deviceId': deviceId, 'token': token};

  /// Parses [json]; throws [FormatException] on any invalid input.
  static DeviceCreated fromJson(Object? json) {
    final r = JsonReader(json, 'DeviceCreated');
    return DeviceCreated(deviceId: r.uuid('deviceId'), token: r.token('token'));
  }

  @override
  bool operator ==(Object other) =>
      other is DeviceCreated &&
      other.deviceId == deviceId &&
      other.token == token;

  @override
  int get hashCode => Object.hash(deviceId, token);
}

/// One bet's result inside a [RoundResponse].
final class OutcomeDto {
  /// Creates the DTO.
  const OutcomeDto({
    required this.spot,
    required this.amount,
    required this.won,
    required this.partage,
    required this.returned,
  });

  /// [BetSpot.id] of the bet.
  final String spot;

  /// Chips staked.
  final int amount;

  /// Whether the spot covered the pocket.
  final bool won;

  /// Whether La Partage applied.
  final bool partage;

  /// Chips handed back (stake plus winnings, half the stake, or 0).
  final int returned;

  /// Plain JSON data.
  Map<String, Object?> toJson() => {
    'spot': spot,
    'amount': amount,
    'won': won,
    'partage': partage,
    'returned': returned,
  };

  /// Parses [json]; throws [FormatException] on any invalid input.
  static OutcomeDto fromJson(Object? json) => _outcome(json, 'OutcomeDto');

  @override
  bool operator ==(Object other) =>
      other is OutcomeDto &&
      other.spot == spot &&
      other.amount == amount &&
      other.won == won &&
      other.partage == partage &&
      other.returned == returned;

  @override
  int get hashCode => Object.hash(spot, amount, won, partage, returned);
}

OutcomeDto _outcome(Object? json, String path) {
  final r = JsonReader(json, path);
  final spot = r.string('spot', maxLength: 64);
  parseSpot(spot, '$path.spot');
  final won = r.boolean('won');
  final partage = r.boolean('partage');
  if (won && partage) {
    throw FormatException('$path cannot be both won and partage');
  }
  return OutcomeDto(
    spot: spot,
    amount: r.integer('amount', min: 1, max: Ruleset.maxBalance),
    won: won,
    partage: partage,
    returned: r.integer('returned'),
  );
}

/// A settled round, with the server seed revealed.
final class RoundResponse {
  /// Creates the DTO. [fromJson] checks that the totals add up.
  const RoundResponse({
    required this.roundId,
    required this.rulesetId,
    required this.laPartage,
    required this.clientSeed,
    required this.nonce,
    required this.commitment,
    required this.revealedServerSeed,
    required this.pocket,
    required this.outcomes,
    required this.totalStaked,
    required this.totalReturned,
    required this.net,
    required this.balance,
    required this.nextCommitment,
    required this.settledAt,
  });

  /// Client-generated round id (UUID v4).
  final String roundId;

  /// Ruleset the round was played under.
  final String rulesetId;

  /// Whether La Partage applied.
  final bool laPartage;

  /// The lucky phrase used.
  final String clientSeed;

  /// The nonce used for this round.
  final int nonce;

  /// SHA-256 commitment (64 hex) the round was locked under.
  final String commitment;

  /// The now-revealed server seed (64 hex).
  final String revealedServerSeed;

  /// The winning pocket, 0..36.
  final int pocket;

  /// One outcome per bet, in request order.
  final List<OutcomeDto> outcomes;

  /// Sum of stakes.
  final int totalStaked;

  /// Sum of chips returned.
  final int totalReturned;

  /// [totalReturned] minus [totalStaked].
  final int net;

  /// Balance after settlement.
  final int balance;

  /// Commitment for the next round.
  final String nextCommitment;

  /// Settlement time, ms since epoch.
  final int settledAt;

  /// Plain JSON data.
  Map<String, Object?> toJson() => {
    'roundId': roundId,
    'rulesetId': rulesetId,
    'laPartage': laPartage,
    'clientSeed': clientSeed,
    'nonce': nonce,
    'commitment': commitment,
    'revealedServerSeed': revealedServerSeed,
    'pocket': pocket,
    'outcomes': [for (final o in outcomes) o.toJson()],
    'totalStaked': totalStaked,
    'totalReturned': totalReturned,
    'net': net,
    'balance': balance,
    'nextCommitment': nextCommitment,
    'settledAt': settledAt,
  };

  /// Parses [json]; throws [FormatException] on any invalid input, including
  /// totals or net that do not match the outcomes.
  static RoundResponse fromJson(Object? json) => _round(json, 'RoundResponse');

  @override
  bool operator ==(Object other) =>
      other is RoundResponse &&
      other.roundId == roundId &&
      other.rulesetId == rulesetId &&
      other.laPartage == laPartage &&
      other.clientSeed == clientSeed &&
      other.nonce == nonce &&
      other.commitment == commitment &&
      other.revealedServerSeed == revealedServerSeed &&
      other.pocket == pocket &&
      listEquals(other.outcomes, outcomes) &&
      other.totalStaked == totalStaked &&
      other.totalReturned == totalReturned &&
      other.net == net &&
      other.balance == balance &&
      other.nextCommitment == nextCommitment &&
      other.settledAt == settledAt;

  @override
  int get hashCode => Object.hash(
    roundId,
    rulesetId,
    laPartage,
    clientSeed,
    nonce,
    commitment,
    revealedServerSeed,
    pocket,
    Object.hashAll(outcomes),
    totalStaked,
    totalReturned,
    net,
    balance,
    nextCommitment,
    settledAt,
  );
}

RoundResponse _round(Object? json, String path) {
  final r = JsonReader(json, path);
  final outcomes = r.list(
    'outcomes',
    _outcome,
    minLength: 1,
    maxLength: _maxSpots,
  );
  final totalStaked = r.integer('totalStaked');
  final totalReturned = r.integer('totalReturned');
  final net = r.integer('net', min: -maxSafeInt);
  final staked = outcomes.fold<int>(0, (s, o) => s + o.amount);
  final returned = outcomes.fold<int>(0, (s, o) => s + o.returned);
  if (totalStaked != staked) {
    throw FormatException('$path.totalStaked does not match the outcomes');
  }
  if (totalReturned != returned) {
    throw FormatException('$path.totalReturned does not match the outcomes');
  }
  if (net != totalReturned - totalStaked) {
    throw FormatException('$path.net is not totalReturned - totalStaked');
  }
  return RoundResponse(
    roundId: r.uuid4('roundId'),
    rulesetId: r.string('rulesetId', maxLength: 64),
    laPartage: r.boolean('laPartage'),
    clientSeed: r.clientSeed('clientSeed'),
    nonce: r.integer('nonce'),
    commitment: r.hex64('commitment'),
    revealedServerSeed: r.hex64('revealedServerSeed'),
    pocket: r.integer('pocket', max: 36),
    outcomes: outcomes,
    totalStaked: totalStaked,
    totalReturned: totalReturned,
    net: net,
    balance: r.integer('balance', max: Ruleset.maxBalance),
    nextCommitment: r.hex64('nextCommitment'),
    settledAt: r.integer('settledAt'),
  );
}

/// Request body of `POST /v1/rounds`.
final class RoundRequest {
  /// Creates the DTO. [fromJson] is the validating entry point.
  const RoundRequest({
    required this.roundId,
    required this.expectedCommitment,
    required this.expectedNonce,
    required this.clientSeed,
    required this.rulesetId,
    required this.laPartage,
    required this.bets,
    required this.appVersion,
  });

  /// Client-generated id (lowercase UUID v4); the idempotency key.
  final String roundId;

  /// The commitment the client expects to be live (64 hex).
  final String expectedCommitment;

  /// The nonce the client expects this round to use, copied from
  /// [SessionResponse.nonce]. The server must reject a mismatch with
  /// `stale_commitment` (the same "session moved on, refresh" path); without
  /// it a server could try several nonces and keep a favourable one.
  final int expectedNonce;

  /// The lucky phrase: trimmed, 1..64 runes.
  final String clientSeed;

  /// Ruleset the client believes is current.
  final String rulesetId;

  /// Whether La Partage is on.
  final bool laPartage;

  /// 1..157 bets, at most one per spot.
  final List<BetDto> bets;

  /// Client app version, e.g. `1.0.0+3`.
  final String appVersion;

  /// Plain JSON data.
  Map<String, Object?> toJson() => {
    'roundId': roundId,
    'expectedCommitment': expectedCommitment,
    'expectedNonce': expectedNonce,
    'clientSeed': clientSeed,
    'rulesetId': rulesetId,
    'laPartage': laPartage,
    'bets': [for (final b in bets) b.toJson()],
    'appVersion': appVersion,
  };

  /// Parses [json]; throws [FormatException] on any invalid input.
  static RoundRequest fromJson(Object? json) {
    final r = JsonReader(json, 'RoundRequest');
    final bets = r.list('bets', _bet, minLength: 1, maxLength: _maxSpots);
    final seen = <String>{};
    for (final b in bets) {
      if (!seen.add(b.spot)) {
        throw const FormatException('RoundRequest.bets has a duplicate spot');
      }
    }
    return RoundRequest(
      roundId: r.uuid4('roundId'),
      expectedCommitment: r.hex64('expectedCommitment'),
      expectedNonce: r.integer('expectedNonce'),
      clientSeed: r.clientSeed('clientSeed'),
      rulesetId: r.string('rulesetId', maxLength: 64),
      laPartage: r.boolean('laPartage'),
      bets: bets,
      appVersion: r.string('appVersion', maxLength: 64),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is RoundRequest &&
      other.roundId == roundId &&
      other.expectedCommitment == expectedCommitment &&
      other.expectedNonce == expectedNonce &&
      other.clientSeed == clientSeed &&
      other.rulesetId == rulesetId &&
      other.laPartage == laPartage &&
      listEquals(other.bets, bets) &&
      other.appVersion == appVersion;

  @override
  int get hashCode => Object.hash(
    roundId,
    expectedCommitment,
    expectedNonce,
    clientSeed,
    rulesetId,
    laPartage,
    Object.hashAll(bets),
    appVersion,
  );
}

/// Response to `GET /v1/session`.
final class SessionResponse {
  /// Creates the DTO. [fromJson] is the validating entry point.
  const SessionResponse({
    required this.balance,
    required this.ruleset,
    required this.commitment,
    required this.nonce,
    required this.clientSeed,
    required this.lastResults,
    required this.unacked,
    required this.serverTime,
    required this.schemaVersion,
  });

  /// Chips available.
  final int balance;

  /// The current ruleset.
  final Ruleset ruleset;

  /// Live commitment (64 hex); the seed itself stays on the server.
  final String commitment;

  /// Nonce the next round will use.
  final int nonce;

  /// The stored lucky phrase.
  final String clientSeed;

  /// Up to 20 latest pockets, newest first.
  final List<int> lastResults;

  /// A settled round the client has not acknowledged yet, if any.
  final RoundResponse? unacked;

  /// Server clock, ms since epoch.
  final int serverTime;

  /// Wire format version the server speaks.
  final int schemaVersion;

  /// Plain JSON data.
  Map<String, Object?> toJson() => {
    'balance': balance,
    'ruleset': ruleset.toJson(),
    'commitment': commitment,
    'nonce': nonce,
    'clientSeed': clientSeed,
    'lastResults': lastResults,
    'unacked': unacked?.toJson(),
    'serverTime': serverTime,
    'schemaVersion': schemaVersion,
  };

  /// Parses [json]; throws [FormatException] on any invalid input. `unacked`
  /// may be missing or null.
  static SessionResponse fromJson(Object? json) {
    final r = JsonReader(json, 'SessionResponse');
    final unacked = r.optional('unacked');
    return SessionResponse(
      balance: r.integer('balance', max: Ruleset.maxBalance),
      ruleset: r.object('ruleset', (j, _) => Ruleset.fromJson(j)),
      commitment: r.hex64('commitment'),
      nonce: r.integer('nonce'),
      clientSeed: r.clientSeed('clientSeed'),
      lastResults: r.ints(
        'lastResults',
        min: 0,
        max: 36,
        maxLength: _maxLastResults,
      ),
      unacked: unacked == null
          ? null
          : _round(unacked, 'SessionResponse.unacked'),
      serverTime: r.integer('serverTime'),
      schemaVersion: r.integer('schemaVersion', min: 1),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SessionResponse &&
      other.balance == balance &&
      other.ruleset == ruleset &&
      other.commitment == commitment &&
      other.nonce == nonce &&
      other.clientSeed == clientSeed &&
      listEquals(other.lastResults, lastResults) &&
      other.unacked == unacked &&
      other.serverTime == serverTime &&
      other.schemaVersion == schemaVersion;

  @override
  int get hashCode => Object.hash(
    balance,
    ruleset,
    commitment,
    nonce,
    clientSeed,
    Object.hashAll(lastResults),
    unacked,
    serverTime,
    schemaVersion,
  );
}

/// Response to `GET /v1/rounds`.
final class HistoryPage {
  /// Creates the DTO.
  const HistoryPage({required this.rounds, required this.nextCursor});

  /// Up to 100 settled rounds, newest first.
  final List<RoundResponse> rounds;

  /// Opaque cursor for the next page, or null at the end.
  final String? nextCursor;

  /// Plain JSON data.
  Map<String, Object?> toJson() => {
    'rounds': [for (final x in rounds) x.toJson()],
    'nextCursor': nextCursor,
  };

  /// Parses [json]; throws [FormatException] on any invalid input.
  static HistoryPage fromJson(Object? json) {
    final r = JsonReader(json, 'HistoryPage');
    final cursor = r.optional('nextCursor');
    if (cursor != null &&
        (cursor is! String || cursor.isEmpty || cursor.length > 256)) {
      throw const FormatException(
        'HistoryPage.nextCursor must be a 1..256 character string or null',
      );
    }
    return HistoryPage(
      rounds: r.list('rounds', _round, maxLength: 100),
      nextCursor: cursor as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HistoryPage &&
      listEquals(other.rounds, rounds) &&
      other.nextCursor == nextCursor;

  @override
  int get hashCode => Object.hash(Object.hashAll(rounds), nextCursor);
}

/// Response to `GET /v1/stats`.
final class StatsResponse {
  /// Creates the DTO.
  const StatsResponse({
    required this.rounds,
    required this.totalStaked,
    required this.totalReturned,
    required this.biggestWin,
    required this.pocketCounts,
  });

  /// Rounds played.
  final int rounds;

  /// Chips staked over all rounds.
  final int totalStaked;

  /// Chips returned over all rounds.
  final int totalReturned;

  /// Biggest single-round net win (0 if none).
  final int biggestWin;

  /// How often each pocket 0..36 came up; always 37 entries.
  final List<int> pocketCounts;

  /// Plain JSON data.
  Map<String, Object?> toJson() => {
    'rounds': rounds,
    'totalStaked': totalStaked,
    'totalReturned': totalReturned,
    'biggestWin': biggestWin,
    'pocketCounts': pocketCounts,
  };

  /// Parses [json]; throws [FormatException] on any invalid input.
  static StatsResponse fromJson(Object? json) {
    final r = JsonReader(json, 'StatsResponse');
    return StatsResponse(
      rounds: r.integer('rounds'),
      totalStaked: r.integer('totalStaked'),
      totalReturned: r.integer('totalReturned'),
      biggestWin: r.integer('biggestWin'),
      pocketCounts: r.ints(
        'pocketCounts',
        min: 0,
        max: maxSafeInt,
        minLength: 37,
        maxLength: 37,
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is StatsResponse &&
      other.rounds == rounds &&
      other.totalStaked == totalStaked &&
      other.totalReturned == totalReturned &&
      other.biggestWin == biggestWin &&
      listEquals(other.pocketCounts, pocketCounts);

  @override
  int get hashCode => Object.hash(
    rounds,
    totalStaked,
    totalReturned,
    biggestWin,
    Object.hashAll(pocketCounts),
  );
}

/// Request body of `PUT /v1/client-seed`.
final class ClientSeedRequest {
  /// Creates the DTO.
  const ClientSeedRequest({required this.clientSeed});

  /// The lucky phrase: trimmed, 1..64 runes.
  final String clientSeed;

  /// Plain JSON data.
  Map<String, Object?> toJson() => {'clientSeed': clientSeed};

  /// Parses [json]; throws [FormatException] on any invalid input.
  static ClientSeedRequest fromJson(Object? json) => ClientSeedRequest(
    clientSeed: JsonReader(json, 'ClientSeedRequest').clientSeed('clientSeed'),
  );

  @override
  bool operator ==(Object other) =>
      other is ClientSeedRequest && other.clientSeed == clientSeed;

  @override
  int get hashCode => clientSeed.hashCode;
}

/// Request body of `POST /v1/devices/recover`.
final class RecoverRequest {
  /// Creates the DTO.
  const RecoverRequest({required this.phrase});

  /// The recovery phrase as typed, at most 256 characters. Normalising and
  /// checking the words is the server's job.
  final String phrase;

  /// Plain JSON data.
  Map<String, Object?> toJson() => {'phrase': phrase};

  /// Parses [json]; throws [FormatException] on any invalid input.
  static RecoverRequest fromJson(Object? json) => RecoverRequest(
    phrase: JsonReader(json, 'RecoverRequest').string('phrase'),
  );

  @override
  bool operator ==(Object other) =>
      other is RecoverRequest && other.phrase == phrase;

  @override
  int get hashCode => phrase.hashCode;
}

/// Request body of `POST /v1/topup`.
final class TopupRequest {
  /// Creates the DTO.
  const TopupRequest({required this.topupId});

  /// Client-generated idempotency key (lowercase UUID v4).
  final String topupId;

  /// Plain JSON data.
  Map<String, Object?> toJson() => {'topupId': topupId};

  /// Parses [json]; throws [FormatException] on any invalid input.
  static TopupRequest fromJson(Object? json) =>
      TopupRequest(topupId: JsonReader(json, 'TopupRequest').uuid4('topupId'));

  @override
  bool operator ==(Object other) =>
      other is TopupRequest && other.topupId == topupId;

  @override
  int get hashCode => topupId.hashCode;
}

/// Response to `POST /v1/topup`.
final class TopupResponse {
  /// Creates the DTO.
  const TopupResponse({
    required this.granted,
    required this.balance,
    required this.nextEligibleAt,
  });

  /// Chips granted.
  final int granted;

  /// Balance after the top-up.
  final int balance;

  /// When another top-up becomes possible, ms since epoch.
  final int nextEligibleAt;

  /// Plain JSON data.
  Map<String, Object?> toJson() => {
    'granted': granted,
    'balance': balance,
    'nextEligibleAt': nextEligibleAt,
  };

  /// Parses [json]; throws [FormatException] on any invalid input.
  static TopupResponse fromJson(Object? json) {
    final r = JsonReader(json, 'TopupResponse');
    return TopupResponse(
      granted: r.integer('granted', max: Ruleset.maxBalance),
      balance: r.integer('balance', max: Ruleset.maxBalance),
      nextEligibleAt: r.integer('nextEligibleAt'),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TopupResponse &&
      other.granted == granted &&
      other.balance == balance &&
      other.nextEligibleAt == nextEligibleAt;

  @override
  int get hashCode => Object.hash(granted, balance, nextEligibleAt);
}
