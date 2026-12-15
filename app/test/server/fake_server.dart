import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_protocol/roulette_protocol.dart';

// A small in-memory stand-in for the Tableside server, following its HTTP
// contract. It keeps a real 32-byte
// server seed per round and settles with the engine, so `verifyRound` passes
// on its responses unless a test asks it to tamper.

/// One request as the fake received it.
final class Recorded {
  Recorded(this.method, this.path, this.body, this.auth, this.headers);

  final String method;
  final String path;
  final String body;
  final String? auth;
  final Map<String, String> headers;

  Object? get json => body.isEmpty ? null : jsonDecode(body);
}

bool isSpin(Recorded r) => r.method == 'POST' && r.path == '/v1/rounds';
bool isAck(Recorded r) => r.method == 'POST' && r.path.endsWith('/ack');
bool isSession(Recorded r) => r.method == 'GET' && r.path == '/v1/session';
bool isTopup(Recorded r) => r.method == 'POST' && r.path == '/v1/topup';
bool isCreateDevice(Recorded r) =>
    r.method == 'POST' && r.path == '/v1/devices';

/// How the next spin responses are corrupted.
enum Tamper { pocket, seed }

/// One account on the fake server.
final class FakeAccount {
  FakeAccount(this.deviceId, this.token, this.phrase, this.balance, this.seed);

  final String deviceId;
  final String token;
  final String phrase;
  int balance;
  int nonce = 0;
  String clientSeed = 'lucky1234';
  List<int> seed;
  final List<int> results = [];
  final List<int> pocketCounts = List.filled(37, 0);
  int totalStaked = 0;
  int totalReturned = 0;
  int biggestWin = 0;
  int rounds = 0;
  RoundResponse? unacked;
  final Map<String, RoundResponse> settled = {};
  final Map<String, String> fingerprints = {};
  final Map<String, TopupResponse> topups = {};

  String get commitment => FairRng.commitment(seed);
}

final class _Err implements Exception {
  _Err(this.status, this.code, this.message, {this.details});
  final int status;
  final ApiErrorCode code;
  final String message;
  final Map<String, Object?>? details;
}

final class _Inj {
  _Inj(this.when, this.times, this.make);
  final bool Function(Recorded)? when;
  int times;
  final Future<http.Response> Function() make;
}

String _hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

/// In-memory server for `MockClient`.
final class FakeServer {
  FakeServer({this.startingBalance = 10000, int rngSeed = 7})
    : _rng = Random(rngSeed);

  /// Balance of accounts created through `POST /v1/devices`.
  final int startingBalance;
  final Random _rng;
  final Ruleset ruleset = Ruleset.standard;
  final Map<String, FakeAccount> _accounts = {};
  final List<_Inj> _injections = [];

  /// Every request received, in order.
  final List<Recorded> requests = [];

  /// Called when a request arrives, before anything else happens.
  FutureOr<void> Function(Recorded)? onRequest;

  /// Every request fails with a socket error while true.
  bool networkDown = false;

  /// Corrupts the next spin deliveries when set.
  Tamper? tamper;

  /// Count of accounts created over HTTP.
  int devicesCreated = 0;

  /// Count of rounds actually settled (a replay does not count).
  int roundsSettled = 0;

  /// Round ids acknowledged over HTTP.
  final List<String> acks = [];

  int _loseSpin = 0;

  late final MockClient client = MockClient(_handle);

  /// The most recently created account.
  FakeAccount get account => _accounts.values.last;

  /// Drops every account: all tokens now answer 401.
  void wipeAccounts() => _accounts.clear();

  /// Creates an account without HTTP, as if the device was created earlier.
  FakeAccount createAccount({int? balance}) => _create(balance);

  /// The pocket the account's next round produces for [clientSeed].
  int nextPocket(FakeAccount a, {String? clientSeed}) => FairRng.pocket(
    serverSeed: a.seed,
    clientSeed: clientSeed ?? a.clientSeed,
    nonce: a.nonce,
  );

  /// A valid request for the account's live commitment, as a client builds it.
  RoundRequest requestFor(
    FakeAccount a,
    List<Bet> bets, {
    bool laPartage = true,
    String appVersion = '0.1.0',
    String? roundId,
  }) => RoundRequest(
    roundId: roundId ?? _uuid4(),
    expectedCommitment: a.commitment,
    expectedNonce: a.nonce,
    clientSeed: a.clientSeed,
    rulesetId: ruleset.id,
    laPartage: laPartage,
    bets: [for (final b in bets) BetDto(spot: b.spot.id, amount: b.amount)],
    appVersion: appVersion,
  );

  /// Settles a round without HTTP (another tab, or a request whose response
  /// was lost). Leaves it unacked.
  RoundResponse settleDirect(FakeAccount a, List<Bet> bets) =>
      _settle(a, requestFor(a, bets));

  /// Settles [req] without HTTP, as if the server got it but the client
  /// never saw the answer.
  RoundResponse settleRequest(FakeAccount a, RoundRequest req) =>
      _settle(a, req);

  /// Fails the next [times] matching requests with a flat ApiError body.
  void injectError(
    ApiErrorCode code,
    int status, {
    String message = 'Injected failure.',
    Map<String, Object?>? details,
    Duration? retryAfter,
    int times = 1,
    bool Function(Recorded)? when,
  }) => _injections.add(
    _Inj(
      when,
      times,
      () async => _json(
        status,
        ApiError(code: code, message: message, details: details).toJson(),
        retryAfter: retryAfter,
      ),
    ),
  );

  /// Answers the next [times] matching requests with a raw body.
  void injectRaw(
    int status,
    String body, {
    int times = 1,
    bool Function(Recorded)? when,
  }) => _injections.add(
    _Inj(when, times, () async => http.Response(body, status)),
  );

  /// The next [times] matching requests die with a socket error before the
  /// server sees them.
  void injectNetworkErrors(int times, {bool Function(Recorded)? when}) =>
      _injections.add(
        _Inj(when, times, () async => throw const SocketException('injected')),
      );

  /// The next matching request never gets an answer.
  void injectHang({bool Function(Recorded)? when}) =>
      _injections.add(_Inj(when, 1, () => Completer<http.Response>().future));

  /// The next [n] spins are settled, then the response is lost.
  void loseSpinResponses(int n) => _loseSpin = n;

  // ---- internals ----

  http.Response _json(int status, Object? body, {Duration? retryAfter}) =>
      http.Response(
        jsonEncode(body),
        status,
        headers: {
          'content-type': 'application/json; charset=utf-8',
          if (retryAfter != null) 'retry-after': '${retryAfter.inSeconds}',
        },
      );

  List<int> _newSeed() => List<int>.generate(32, (_) => _rng.nextInt(256));

  String _uuid4() {
    final b = List<int>.generate(16, (_) => _rng.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = _hex(b);
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}'
        '-${h.substring(16, 20)}-${h.substring(20)}';
  }

  FakeAccount _create(int? balance) {
    final token = base64Url
        .encode(List<int>.generate(32, (_) => _rng.nextInt(256)))
        .replaceAll('=', '');
    const words = ['apple', 'brave', 'cedar', 'delta', 'ember', 'fable'];
    final phrase = List.generate(12, (i) => words[_rng.nextInt(6)]).join(' ');
    final a = FakeAccount(
      _uuid4(),
      token,
      phrase,
      balance ?? startingBalance,
      _newSeed(),
    );
    _accounts[token] = a;
    return a;
  }

  RoundResponse _settle(FakeAccount a, RoundRequest r) {
    final bets = [
      for (final b in r.bets) Bet(BetSpot.fromId(b.spot), b.amount),
    ];
    final pocket = FairRng.pocket(
      serverSeed: a.seed,
      clientSeed: r.clientSeed,
      nonce: a.nonce,
    );
    final s = settle(bets, pocket, laPartage: r.laPartage);
    final revealed = _hex(a.seed);
    final commitment = a.commitment;
    final used = a.nonce;
    a.balance = a.balance - s.totalStaked + s.totalReturned;
    a.nonce++;
    a.seed = _newSeed();
    a.results.insert(0, pocket);
    a.pocketCounts[pocket]++;
    a.rounds++;
    a.totalStaked += s.totalStaked;
    a.totalReturned += s.totalReturned;
    if (s.net > a.biggestWin) a.biggestWin = s.net;
    if (a.results.length > 20) a.results.removeLast();
    roundsSettled++;
    final res = RoundResponse(
      roundId: r.roundId,
      rulesetId: r.rulesetId,
      laPartage: r.laPartage,
      clientSeed: r.clientSeed,
      nonce: used,
      commitment: commitment,
      revealedServerSeed: revealed,
      pocket: pocket,
      outcomes: [
        for (final o in s.outcomes)
          OutcomeDto(
            spot: o.bet.spot.id,
            amount: o.bet.amount,
            won: o.won,
            partage: o.partage,
            returned: o.returned,
          ),
      ],
      totalStaked: s.totalStaked,
      totalReturned: s.totalReturned,
      net: s.net,
      balance: a.balance,
      nextCommitment: a.commitment,
      settledAt: DateTime.now().millisecondsSinceEpoch,
    );
    a.unacked = res;
    a.settled[r.roundId] = res;
    a.fingerprints[r.roundId] = jsonEncode(r.toJson());
    return res;
  }

  RoundResponse _tampered(RoundResponse x) {
    final t = tamper;
    if (t == null) return x;
    return RoundResponse(
      roundId: x.roundId,
      rulesetId: x.rulesetId,
      laPartage: x.laPartage,
      clientSeed: x.clientSeed,
      nonce: x.nonce,
      commitment: x.commitment,
      revealedServerSeed: t == Tamper.seed
          ? '${x.revealedServerSeed.startsWith('0') ? '1' : '0'}'
                '${x.revealedServerSeed.substring(1)}'
          : x.revealedServerSeed,
      pocket: t == Tamper.pocket ? (x.pocket + 1) % 37 : x.pocket,
      outcomes: x.outcomes,
      totalStaked: x.totalStaked,
      totalReturned: x.totalReturned,
      net: x.net,
      balance: x.balance,
      nextCommitment: x.nextCommitment,
      settledAt: x.settledAt,
    );
  }

  Future<http.Response> _handle(http.Request req) async {
    final rec = Recorded(
      req.method,
      req.url.path,
      req.body,
      req.headers['authorization'],
      Map.of(req.headers),
    );
    requests.add(rec);
    await onRequest?.call(rec);
    if (networkDown) throw const SocketException('network down');
    for (final inj in _injections) {
      if (inj.times > 0 && (inj.when?.call(rec) ?? true)) {
        inj.times--;
        return inj.make();
      }
    }
    try {
      return await _route(rec);
    } on _Err catch (e) {
      return _json(
        e.status,
        ApiError(code: e.code, message: e.message, details: e.details).toJson(),
      );
    }
  }

  FakeAccount _auth(Recorded rec) {
    final m = RegExp(r'^Bearer (.+)$').firstMatch(rec.auth ?? '');
    final a = m == null ? null : _accounts[m[1]];
    if (a == null) {
      throw _Err(
        401,
        ApiErrorCode.unauthenticated,
        'Missing or invalid token.',
      );
    }
    return a;
  }

  Future<http.Response> _route(Recorded rec) async {
    final p = rec.path;
    if (rec.method == 'POST' && p == '/v1/devices') {
      devicesCreated++;
      final a = _create(null);
      return _json(201, {
        'device': DeviceCreated(deviceId: a.deviceId, token: a.token).toJson(),
        'recoveryPhrase': a.phrase,
      });
    }
    if (rec.method == 'POST' && p == '/v1/devices/recover') {
      final phrase = (rec.json! as Map)['phrase'];
      final old = _accounts.values.where((a) => a.phrase == phrase);
      if (old.isEmpty) {
        throw _Err(
          401,
          ApiErrorCode.unauthenticated,
          'No account for that phrase.',
        );
      }
      // The new token points at the SAME account state as the original.
      final a = old.first;
      final token = base64Url
          .encode(List<int>.generate(32, (_) => _rng.nextInt(256)))
          .replaceAll('=', '');
      _accounts[token] = a;
      return _json(
        200,
        DeviceCreated(deviceId: a.deviceId, token: token).toJson(),
      );
    }
    final a = _auth(rec);
    if (rec.method == 'GET' && p == '/v1/session') {
      return _json(
        200,
        SessionResponse(
          balance: a.balance,
          ruleset: ruleset,
          commitment: a.commitment,
          nonce: a.nonce,
          clientSeed: a.clientSeed,
          lastResults: List.of(a.results),
          unacked: a.unacked,
          serverTime: DateTime.now().millisecondsSinceEpoch,
          schemaVersion: protocolSchemaVersion,
        ).toJson(),
      );
    }
    if (rec.method == 'GET' && p == '/v1/stats') {
      return _json(
        200,
        StatsResponse(
          rounds: a.rounds,
          totalStaked: a.totalStaked,
          totalReturned: a.totalReturned,
          biggestWin: a.biggestWin,
          pocketCounts: List.of(a.pocketCounts),
        ).toJson(),
      );
    }
    if (rec.method == 'POST' && p == '/v1/rounds') {
      final r = RoundRequest.fromJson(rec.json);
      final prior = a.settled[r.roundId];
      final RoundResponse res;
      if (prior != null) {
        if (a.fingerprints[r.roundId] != jsonEncode(r.toJson())) {
          throw _Err(
            409,
            ApiErrorCode.roundInProgress,
            'That round id was used for a different request.',
          );
        }
        res = prior; // idempotent replay by roundId
      } else {
        if (r.rulesetId != ruleset.id) {
          throw _Err(409, ApiErrorCode.rulesetChanged, 'Ruleset changed.');
        }
        if (r.expectedNonce != a.nonce ||
            r.expectedCommitment != a.commitment) {
          throw _Err(409, ApiErrorCode.staleCommitment, 'Commitment moved on.');
        }
        final stake = r.bets.fold<int>(0, (s, b) => s + b.amount);
        if (stake > a.balance) {
          throw _Err(
            422,
            ApiErrorCode.insufficientBalance,
            'Not enough chips.',
            details: {'available': a.balance},
          );
        }
        res = _settle(a, r);
      }
      if (_loseSpin > 0) {
        _loseSpin--;
        throw const SocketException('response lost');
      }
      return _json(200, _tampered(res).toJson());
    }
    if (rec.method == 'POST' && RegExp(r'^/v1/rounds/[^/]+/ack$').hasMatch(p)) {
      final id = p.split('/')[3];
      acks.add(id);
      if (a.unacked?.roundId == id) a.unacked = null;
      return http.Response('', 204);
    }
    if (rec.method == 'POST' && p == '/v1/topup') {
      final t = TopupRequest.fromJson(rec.json);
      final prior = a.topups[t.topupId];
      if (prior != null) return _json(200, prior.toJson());
      if (a.balance >= ruleset.limits.minChip) {
        throw _Err(
          422,
          ApiErrorCode.topupNotEligible,
          'Not yet.',
          details: {
            'nextEligibleAt': DateTime.now()
                .add(const Duration(minutes: 30))
                .millisecondsSinceEpoch,
          },
        );
      }
      final granted = GameState.startingBalance - a.balance;
      a.balance = GameState.startingBalance;
      final res = TopupResponse(
        granted: granted,
        balance: a.balance,
        nextEligibleAt: DateTime.now()
            .add(const Duration(hours: 24))
            .millisecondsSinceEpoch,
      );
      a.topups[t.topupId] = res;
      return _json(200, res.toJson());
    }
    if (rec.method == 'PUT' && p == '/v1/client-seed') {
      a.clientSeed = ClientSeedRequest.fromJson(rec.json).clientSeed;
      return http.Response('', 204);
    }
    if (rec.method == 'DELETE' && p == '/v1/me') {
      _accounts.removeWhere((_, v) => identical(v, a));
      return http.Response('', 204);
    }
    throw _Err(404, ApiErrorCode.unknown, 'Not found.');
  }
}
