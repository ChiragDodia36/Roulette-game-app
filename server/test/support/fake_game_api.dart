import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_protocol/roulette_protocol.dart';
import 'package:roulette_server/src/game/game_api.dart';

/// The one token the fake accepts.
final String validToken = 'A' * 43;

/// Another well-formed token the fake does not know.
final String unknownToken = 'B' * 43;

const String accountId = '123e4567-e89b-42d3-a456-426614174000';
const String roundId = '9b2d1c3e-5f4a-4b6c-8d7e-0123456789ab';
final String hexSeed = 'ab' * 32;
const String phrase =
    'abandon ability able about above absent absorb abstract absurd abuse access accident';

final RoundResponse sampleRound = RoundResponse(
  roundId: roundId,
  rulesetId: Ruleset.standardId,
  laPartage: true,
  clientSeed: 'lucky',
  nonce: 7,
  commitment: 'cd' * 32,
  revealedServerSeed: hexSeed,
  pocket: 5,
  outcomes: const [
    OutcomeDto(
      spot: 'straight:17',
      amount: 10,
      won: false,
      partage: false,
      returned: 0,
    ),
  ],
  totalStaked: 10,
  totalReturned: 0,
  net: -10,
  balance: 9990,
  nextCommitment: 'ef' * 32,
  settledAt: 1700000000000,
);

final RoundRequest sampleRequest = RoundRequest(
  roundId: roundId,
  expectedCommitment: 'cd' * 32,
  expectedNonce: 7,
  clientSeed: 'lucky',
  rulesetId: Ruleset.standardId,
  laPartage: true,
  bets: const [BetDto(spot: 'straight:17', amount: 10)],
  appVersion: '1.0.0+1',
);

/// In-memory [GameApi]. Counts every call; throws [failWith] / [crashWith]
/// from the next call that touches the game when set.
final class FakeGameApi implements GameApi {
  /// Calls per method name.
  final Map<String, int> calls = {};

  /// Thrown by every authenticated-route method when set.
  Object? failWith;

  /// Thrown by [createDevice] when set (simulates a bug).
  Object? crashWith;

  /// Result of [ready].
  bool isReady = true;

  /// Last arguments, for assertions.
  RoundRequest? lastRequest;
  String? lastAckId;
  String? lastBefore;
  int? lastLimit;
  String? lastPhrase;

  int get totalCalls => calls.values.fold(0, (a, b) => a + b);

  T _hit<T>(String name, T value) {
    calls[name] = (calls[name] ?? 0) + 1;
    final f = failWith;
    if (f != null) throw f;
    return value;
  }

  @override
  Future<({DeviceCreated device, String recoveryPhrase})> createDevice() async {
    calls['createDevice'] = (calls['createDevice'] ?? 0) + 1;
    final c = crashWith;
    if (c != null) throw c;
    return (
      device: DeviceCreated(deviceId: accountId, token: validToken),
      recoveryPhrase: phrase,
    );
  }

  @override
  Future<Caller?> authenticate(String token) async {
    calls['authenticate'] = (calls['authenticate'] ?? 0) + 1;
    return token == validToken ? const Caller(accountId) : null;
  }

  @override
  Future<DeviceCreated> recover(String p) async {
    lastPhrase = p;
    return _hit(
      'recover',
      DeviceCreated(deviceId: accountId, token: validToken),
    );
  }

  @override
  Future<SessionResponse> session(Caller caller) async => _hit(
    'session',
    SessionResponse(
      balance: 9990,
      ruleset: Ruleset.standard,
      commitment: 'cd' * 32,
      nonce: 7,
      clientSeed: 'lucky',
      lastResults: const [5],
      unacked: sampleRound,
      serverTime: 1700000000000,
      schemaVersion: protocolSchemaVersion,
    ),
  );

  @override
  Future<RoundResponse> spin(Caller caller, RoundRequest request) async {
    lastRequest = request;
    return _hit('spin', sampleRound);
  }

  @override
  Future<void> ack(Caller caller, String id) async {
    lastAckId = id;
    _hit('ack', null);
  }

  @override
  Future<HistoryPage> history(
    Caller caller, {
    String? before,
    int limit = 20,
  }) async {
    lastBefore = before;
    lastLimit = limit;
    return _hit(
      'history',
      HistoryPage(rounds: [sampleRound], nextCursor: 'c1'),
    );
  }

  @override
  Future<StatsResponse> stats(Caller caller) async => _hit(
    'stats',
    StatsResponse(
      rounds: 1,
      totalStaked: 10,
      totalReturned: 0,
      biggestWin: 0,
      pocketCounts: List.filled(37, 0),
    ),
  );

  @override
  Future<void> setClientSeed(Caller caller, ClientSeedRequest request) async =>
      _hit('setClientSeed', null);

  @override
  Future<TopupResponse> topup(Caller caller, TopupRequest request) async =>
      _hit(
        'topup',
        const TopupResponse(
          granted: 1000,
          balance: 1000,
          nextEligibleAt: 1700000600000,
        ),
      );

  @override
  Future<void> deleteMe(Caller caller) async => _hit('deleteMe', null);

  @override
  Ruleset? ruleset(String id) {
    calls['ruleset'] = (calls['ruleset'] ?? 0) + 1;
    return Ruleset.byId(id);
  }

  @override
  Future<bool> ready() async {
    calls['ready'] = (calls['ready'] ?? 0) + 1;
    return isReady;
  }
}
