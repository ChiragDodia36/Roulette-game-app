import 'dart:convert';

import 'package:cryptography/dart.dart' show DartSha256;
import 'package:postgres/postgres.dart';
import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_protocol/roulette_protocol.dart';

import '../crypto/seed_vault.dart';
import '../crypto/tokens.dart';
import '../db/database.dart';
import 'game_api.dart';
import 'repository.dart';

const int _startBalance = 10000;
const Duration _lastSeenEvery = Duration(hours: 1);
const Duration _topupCooldown = Duration(minutes: 10);
const int _topupsPerDay = 5;

const _unauthenticated = ApiFailure(
  ApiErrorCode.unauthenticated,
  'Missing or invalid token.',
  status: 401,
);

const _staleRound = ApiFailure(
  ApiErrorCode.staleCommitment,
  'This round id was already used. Refresh and try again.',
  status: 409,
);

String _hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

String _day(DateTime t) => t.toUtc().toIso8601String().substring(0, 10);

/// The Postgres-backed game: accounts, seeds, settlement and top-ups.
final class PgGameApi implements GameApi {
  /// Creates the service. [now] and [seeds] are injectable for tests.
  PgGameApi({
    required this.db,
    required this.vault,
    this._now = DateTime.now,
    SeedSource? seeds,
  }) : _seeds = seeds ?? FairRng.secureSource();

  /// The database.
  final Database db;

  /// Encrypts seeds at rest.
  final SeedVault vault;

  final DateTime Function() _now;
  final SeedSource _seeds;

  DateTime get _utc => _now().toUtc();

  Future<({String id, String commitment, List<int> ct, List<int> iv})>
  _newSeed() async {
    final seed = _seeds();
    final box = await vault.encrypt(seed);
    return (
      id: uuidV4(),
      commitment: FairRng.commitment(seed),
      ct: box.ciphertext,
      iv: box.iv,
    );
  }

  @override
  Future<({DeviceCreated device, String recoveryPhrase})> createDevice() async {
    final id = uuidV4();
    final token = newToken();
    final phrase = newRecoveryPhrase();
    final seed = await _newSeed();
    final now = _utc;
    await db.withTx((tx) async {
      await Repo.insertAccount(
        tx,
        id: id,
        recoveryHash: hashPhrase(phrase),
        clientSeed: _hex(_seeds().sublist(0, 4)),
        balance: _startBalance,
        now: now,
      );
      await Repo.addToken(tx, id, hashToken(token), now);
      await Repo.insertSeed(
        tx,
        id: seed.id,
        accountId: id,
        commitment: seed.commitment,
        ciphertext: seed.ct,
        iv: seed.iv,
        now: now,
      );
      await Repo.audit(tx, 'device_created', id, const {}, now);
    });
    return (
      device: DeviceCreated(deviceId: id, token: token),
      recoveryPhrase: phrase,
    );
  }

  @override
  Future<Caller?> authenticate(String token) async {
    final id = await db.withTx(
      (tx) => Repo.authenticate(tx, hashToken(token), _utc, _lastSeenEvery),
    );
    return id == null ? null : Caller(id);
  }

  @override
  Future<DeviceCreated> recover(String phrase) async {
    if (!isValidPhrase(phrase)) throw _unauthenticated;
    final token = newToken();
    final id = await db.withTx((tx) async {
      final id = await Repo.accountByRecovery(tx, hashPhrase(phrase));
      if (id != null) await Repo.addToken(tx, id, hashToken(token), _utc);
      return id;
    });
    if (id == null) throw _unauthenticated;
    return DeviceCreated(deviceId: id, token: token);
  }

  @override
  Future<SessionResponse> session(Caller caller) => db.withTx((tx) async {
    final x = await Repo.sessionSnapshot(tx, caller.accountId);
    if (x == null) throw _unauthenticated;
    return SessionResponse(
      balance: x.balance,
      ruleset: Ruleset.standard,
      commitment: x.commitment,
      nonce: x.nonce,
      clientSeed: x.clientSeed ?? '',
      lastResults: x.lastResults,
      unacked: x.unacked == null ? null : RoundResponse.fromJson(x.unacked),
      serverTime: _now().millisecondsSinceEpoch,
      schemaVersion: protocolSchemaVersion,
    );
  });

  @override
  Future<RoundResponse> spin(Caller caller, RoundRequest request) async {
    final hash = _hex(
      const DartSha256()
          .hashSync(utf8.encode(jsonEncode(request.toJson())))
          .bytes,
    );
    try {
      return await db.withTx((tx) => _spin(tx, caller, request, hash));
    } on UniqueViolationException catch (_) {
      // Another transaction inserted this round id first.
      final stored = await db.withTx(
        (tx) => _replay(tx, caller, request.roundId, hash),
      );
      if (stored == null) rethrow;
      return stored;
    }
  }

  /// The stored response for [roundId], null if there is none. A foreign
  /// round or a different request body is a 409 that leaks nothing.
  Future<RoundResponse?> _replay(
    TxSession tx,
    Caller caller,
    String roundId,
    String hash,
  ) async {
    final s = await Repo.storedRound(tx, roundId);
    if (s == null) return null;
    if (s.accountId != caller.accountId ||
        s.requestHash != hash ||
        s.responseJson == null) {
      throw _staleRound;
    }
    return RoundResponse.fromJson(s.responseJson);
  }

  Future<RoundResponse> _spin(
    TxSession tx,
    Caller caller,
    RoundRequest request,
    String hash,
  ) async {
    // Lock first so a concurrent duplicate waits and then sees the replay.
    final account = await Repo.lockAccount(tx, caller.accountId);
    if (account == null) throw _unauthenticated;
    final replay = await _replay(tx, caller, request.roundId, hash);
    if (replay != null) return replay;

    final seed = await Repo.lockOpenSeed(tx, caller.accountId);
    if (seed == null) throw StateError('account has no open seed');
    if (request.expectedCommitment != seed.commitment ||
        request.expectedNonce != account.nonce) {
      throw const ApiFailure(
        ApiErrorCode.staleCommitment,
        'The table moved on. Refresh and try again.',
        status: 409,
      );
    }
    final ruleset = Ruleset.byId(request.rulesetId);
    if (ruleset == null || !await Repo.rulesetActive(tx, ruleset.id)) {
      throw const ApiFailure(
        ApiErrorCode.rulesetChanged,
        'The table rules changed. Refresh and try again.',
        status: 409,
      );
    }
    final bets = [
      for (final b in request.bets) Bet(BetSpot.fromId(b.spot), b.amount),
    ];
    _checkBets(bets, account.balance, ruleset);

    // Decided before the RNG runs, from the bets alone, so a refusal can
    // never depend on the outcome.
    var maxReturn = 0;
    for (var p = 0; p <= 36; p++) {
      final r = settle(bets, p, laPartage: request.laPartage).totalReturned;
      if (r > maxReturn) maxReturn = r;
    }
    final stake = bets.fold(0, (a, b) => a + b.amount);
    if (account.balance - stake + maxReturn > Ruleset.maxBalance) {
      throw const ApiFailure(
        ApiErrorCode.tableLimit,
        'Balance limit reached. Lower your bets.',
        status: 422,
        details: {'maxBalance': Ruleset.maxBalance},
      );
    }

    final seedBytes = await vault.decrypt(
      ciphertext: seed.ciphertext,
      iv: seed.iv,
    );
    final pocket = FairRng.pocket(
      serverSeed: seedBytes,
      clientSeed: request.clientSeed,
      nonce: account.nonce,
    );
    final s = settle(bets, pocket, laPartage: request.laPartage);
    final balance = account.balance - s.totalStaked + s.totalReturned;
    final next = await _newSeed();
    final now = _utc;

    final response = RoundResponse(
      roundId: request.roundId,
      rulesetId: ruleset.id,
      laPartage: request.laPartage,
      clientSeed: request.clientSeed,
      nonce: account.nonce,
      commitment: seed.commitment,
      revealedServerSeed: _hex(seedBytes),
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
      balance: balance,
      nextCommitment: next.commitment,
      settledAt: now.millisecondsSinceEpoch,
    );

    await Repo.insertRound(
      tx,
      id: request.roundId,
      accountId: caller.accountId,
      rulesetId: ruleset.id,
      seedId: seed.id,
      clientSeed: request.clientSeed,
      nonce: account.nonce,
      pocket: pocket,
      stake: s.totalStaked,
      payout: s.totalReturned,
      now: now,
      requestHash: hash,
      responseJson: response.toJson(),
      bets: [
        for (final o in s.outcomes)
          (
            spot: o.bet.spot.id,
            amount: o.bet.amount,
            returned: o.returned,
            partage: o.partage,
          ),
      ],
    );
    await Repo.consumeSeed(
      tx,
      seedId: seed.id,
      roundId: request.roundId,
      revealedHex: response.revealedServerSeed,
    );
    await Repo.insertSeed(
      tx,
      id: next.id,
      accountId: caller.accountId,
      commitment: next.commitment,
      ciphertext: next.ct,
      iv: next.iv,
      now: now,
    );
    await Repo.advanceAccount(
      tx,
      accountId: caller.accountId,
      balance: balance,
      now: now,
    );
    await Repo.audit(tx, 'round_settled', caller.accountId, {
      'roundId': request.roundId,
      'nonce': account.nonce,
      'pocket': pocket,
      'rulesetId': ruleset.id,
      'stake': s.totalStaked,
      'payout': s.totalReturned,
    }, now);
    return response;
  }

  void _checkBets(List<Bet> bets, int balance, Ruleset ruleset) {
    for (final b in bets) {
      if (b.amount % ruleset.limits.minChip != 0) {
        throw ApiFailure(
          ApiErrorCode.invalidBet,
          'Bets must be multiples of ${ruleset.limits.minChip}.',
          status: 422,
        );
      }
    }
    try {
      TableBets.empty.placeAll(
        bets,
        available: balance,
        limits: ruleset.limits,
      );
    } on RoundException catch (e) {
      throw switch (e.error) {
        RoundError.insufficientBalance => ApiFailure(
          ApiErrorCode.insufficientBalance,
          'Not enough chips.',
          status: 422,
          details: {'available': balance},
        ),
        RoundError.spotLimit => ApiFailure(
          ApiErrorCode.spotLimit,
          'That stack is over the limit for its spot.',
          status: 422,
          details: {'limit': e.limit},
        ),
        RoundError.tableLimit => ApiFailure(
          ApiErrorCode.tableLimit,
          'The table total is over the limit.',
          status: 422,
          details: {'limit': e.limit},
        ),
        _ => const ApiFailure(
          ApiErrorCode.invalidBet,
          'Those bets are not allowed.',
          status: 422,
        ),
      };
    }
  }

  @override
  Future<void> ack(Caller caller, String roundId) =>
      db.withTx((tx) => Repo.ack(tx, caller.accountId, roundId, _utc));

  @override
  Future<HistoryPage> history(
    Caller caller, {
    String? before,
    int limit = 20,
  }) async {
    DateTime? t;
    String? id;
    if (before != null) {
      try {
        final parts = utf8
            .decode(base64Url.decode(base64Url.normalize(before)))
            .split(':');
        t = DateTime.fromMicrosecondsSinceEpoch(
          int.parse(parts[0]),
          isUtc: true,
        );
        id = parts[1];
        if (parts.length != 2 || !RegExp(r'^[0-9a-f-]{36}$').hasMatch(id)) {
          throw const FormatException();
        }
      } on Object {
        throw const ApiFailure(
          ApiErrorCode.unknown,
          'Invalid cursor.',
          status: 400,
        );
      }
    }
    final rows = await db.withTx(
      (tx) => Repo.history(
        tx,
        caller.accountId,
        limit: limit + 1,
        beforeTime: t,
        beforeId: id,
      ),
    );
    final page = rows.take(limit).toList();
    final cursor = rows.length > limit
        ? base64Url
              .encode(
                utf8.encode(
                  '${page.last.createdAt.microsecondsSinceEpoch}:${page.last.id}',
                ),
              )
              .replaceAll('=', '')
        : null;
    return HistoryPage(
      rounds: [for (final r in page) RoundResponse.fromJson(r.json)],
      nextCursor: cursor,
    );
  }

  @override
  Future<StatsResponse> stats(Caller caller) => db.withTx((tx) async {
    final s = await Repo.stats(tx, caller.accountId);
    final counts = await Repo.pocketCounts(tx, caller.accountId);
    return StatsResponse(
      rounds: s.rounds,
      totalStaked: s.totalStaked,
      totalReturned: s.totalReturned,
      biggestWin: s.biggestWin,
      pocketCounts: [for (var i = 0; i < 37; i++) counts[i] ?? 0],
    );
  });

  @override
  Future<void> setClientSeed(Caller caller, ClientSeedRequest request) =>
      db.withTx(
        (tx) =>
            Repo.setClientSeed(tx, caller.accountId, request.clientSeed.trim()),
      );

  @override
  Future<TopupResponse> topup(Caller caller, TopupRequest request) =>
      db.withTx((tx) async {
        final a = await Repo.lockAccount(tx, caller.accountId);
        if (a == null) throw _unauthenticated;
        final done = await Repo.storedTopup(
          tx,
          caller.accountId,
          request.topupId,
        );
        if (done != null) {
          return TopupResponse(
            granted: done.amount,
            balance: done.balanceAfter,
            nextEligibleAt: done.createdAt
                .add(_topupCooldown)
                .millisecondsSinceEpoch,
          );
        }
        final now = _utc;
        final today = _day(now);
        final count = a.topupsDay == today ? a.topupsToday : 0;
        final minChip = Ruleset.standard.limits.minChip;
        final cooldown = a.cooldownUntil;
        final cooling = cooldown != null && cooldown.isAfter(now);
        final capped = count >= _topupsPerDay;
        if (a.balance >= minChip || cooling || capped) {
          var next = now;
          if (cooling) next = cooldown;
          if (capped) {
            final midnight = DateTime.utc(now.year, now.month, now.day + 1);
            if (midnight.isAfter(next)) next = midnight;
          }
          throw ApiFailure(
            ApiErrorCode.topupNotEligible,
            'A free top-up is not available right now.',
            status: 422,
            details: {'nextEligibleAt': next.millisecondsSinceEpoch},
          );
        }
        final cooldownUntil = now.add(_topupCooldown);
        await Repo.applyTopup(
          tx,
          accountId: caller.accountId,
          clientId: request.topupId,
          amount: _startBalance - a.balance,
          balanceAfter: _startBalance,
          now: now,
          cooldownUntil: cooldownUntil,
          day: today,
          topupsToday: count + 1,
        );
        await Repo.audit(tx, 'topup', caller.accountId, {
          'granted': _startBalance - a.balance,
        }, now);
        return TopupResponse(
          granted: _startBalance - a.balance,
          balance: _startBalance,
          nextEligibleAt: cooldownUntil.millisecondsSinceEpoch,
        );
      });

  @override
  Future<void> deleteMe(Caller caller) =>
      db.withTx((tx) => Repo.deleteAccount(tx, caller.accountId));

  @override
  Ruleset? ruleset(String id) => Ruleset.byId(id);

  @override
  Future<bool> ready() => db.ping();
}
