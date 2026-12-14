import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/net/account_store.dart';
import 'package:roulette_app/net/api_client.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_protocol/roulette_protocol.dart';

import 'fake_server.dart';

// Checks ServerGameController's round flow: launch, spin, reload, offline,
// top-up and lucky phrase.

const _failedCheck = 'This spin failed its fairness check.';
const _movedOn = 'The table moved on in another tab. Your bets are still here.';
const _expired =
    "Your table expired, so you're starting fresh with 10,000 chips.";
const _upgrade = 'A new version is ready. Reload to update.';
final _uuid4 = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

/// A store that wraps another and can hold back savePending.
final class _GatedStore implements AccountStore {
  _GatedStore(this.inner);
  final AccountStore inner;
  Completer<void>? gate;

  @override
  Future<({String token, String phrase})?> loadAccount() => inner.loadAccount();
  @override
  Future<void> saveAccount(String t, String p) => inner.saveAccount(t, p);
  @override
  Future<void> clearAccount() => inner.clearAccount();
  @override
  Future<RoundRequest?> loadPending() => inner.loadPending();
  @override
  Future<void> savePending(RoundRequest r) async {
    await gate?.future;
    await inner.savePending(r);
  }

  @override
  Future<void> clearPending() => inner.clearPending();
  @override
  Future<bool> loadLaPartage() => inner.loadLaPartage();
  @override
  Future<void> saveLaPartage(bool on) => inner.saveLaPartage(on);
  @override
  Future<({int balance, List<int> lastResults})?> loadSnapshot() =>
      inner.loadSnapshot();
  @override
  Future<void> saveSnapshot(int balance, List<int> lastResults) =>
      inner.saveSnapshot(balance, lastResults);
  @override
  Future<void> clearSnapshot() => inner.clearSnapshot();
}

typedef _Seen = ({Duration d, bool waking, bool offline});

final class _Rig {
  _Rig(this.server, this.store);
  final FakeServer server;
  final AccountStore store;
  final List<Duration> sleeps = [];
  final List<_Seen> seen = [];
  String appVersion = '0.1.0';

  /// A new controller on the same store and server (a relaunch).
  ServerGameController open() {
    final api = TablesideApi(
      Uri.parse('https://tableside.test'),
      client: server.client,
    );
    late final ServerGameController c;
    c = ServerGameController(
      api: api,
      accounts: store,
      appVersion: appVersion,
      sleep: (d) async {
        sleeps.add(d);
        seen.add((d: d, waking: c.waking, offline: c.offline));
        await Future<void>.delayed(Duration.zero);
      },
    );
    addTearDown(c.dispose);
    return c;
  }

  Iterable<Recorded> get spins => server.requests.where(isSpin);
  Iterable<Recorded> get sessions => server.requests.where(isSession);
}

/// [signedIn] stores an account that already exists on the server.
Future<_Rig> _rig({
  FakeServer? server,
  AccountStore? store,
  bool signedIn = false,
  int? balance,
}) async {
  final s = server ?? FakeServer();
  final st = store ?? MemoryAccountStore();
  if (signedIn) {
    final a = s.createAccount(balance: balance);
    await st.saveAccount(a.token, a.phrase);
  }
  return _Rig(s, st);
}

Future<void> _pump([int n = 20]) async {
  for (var i = 0; i < n; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// 100 on straight 17 and 50 on red: 150 staked.
List<Bet> _placeTwo(GameController c) {
  c.selectChip(100);
  c.place(BetSpot.straight(17));
  c.selectChip(50);
  c.place(BetSpot.even(BetKind.red));
  return [Bet(BetSpot.straight(17), 100), Bet(BetSpot.even(BetKind.red), 50)];
}

List<int> _bytes(String hex) => [
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
];

List<Bet> _betsOf(RoundResponse r) => [
  for (final o in r.outcomes) Bet(BetSpot.fromId(o.spot), o.amount),
];

Future<ServerGameController> _ready(_Rig r) async {
  final c = r.open();
  await c.init();
  return c;
}

void main() {
  group('init', () {
    test(
      'fresh install creates one device, stores token and phrase, reads the session (balance 10000)',
      () async {
        final r = await _rig();
        final c = r.open();
        await c.init();

        expect(c.ready, isTrue);
        expect(c.isServer, isTrue);
        expect(c.offline, isFalse);
        expect(r.server.devicesCreated, 1);
        final a = r.server.account;
        final stored = await r.store.loadAccount();
        expect(stored!.token, a.token);
        expect(stored.phrase, a.phrase);

        final create = r.server.requests.firstWhere(isCreateDevice);
        expect(create.auth, isNull);
        expect(r.sessions, hasLength(1));
        expect(r.sessions.single.auth, 'Bearer ${a.token}');

        final s = c.state;
        expect(s.phase, Phase.betting);
        expect(s.balance, 10000);
        expect(s.rulesetId, Ruleset.standardId);
        expect(s.fairness.commitment, a.commitment);
        expect(s.fairness.clientSeed, a.clientSeed);
        expect(s.fairness.nonce, 0);
        expect(s.fairness.serverSeed, isEmpty);
        expect(c.needsResume, isFalse);
        expect(c.message, isNull);
      },
    );

    test(
      'a relaunch with a stored account does not create another device',
      () async {
        final r = await _rig();
        await (await _ready(r)).init();
        await _ready(r);
        expect(r.server.devicesCreated, 1);
      },
    );

    test(
      'the session supplies balance, history and the stored La Partage flag',
      () async {
        final r = await _rig(signedIn: true, balance: 7777);
        r.server.account.results.addAll([5, 0, 36]);
        await r.store.saveLaPartage(false);
        final c = await _ready(r);
        expect(c.state.balance, 7777);
        expect(c.state.history, [5, 0, 36]);
        expect(c.state.laPartage, isFalse);
      },
    );

    test('La Partage defaults to on', () async {
      final c = await _ready(await _rig());
      expect(c.state.laPartage, isTrue);
    });

    test(
      'transient session failures at launch are retried with Retry-After honoured',
      () async {
        final r = await _rig(signedIn: true);
        r.server.injectError(
          ApiErrorCode.unavailable,
          503,
          retryAfter: const Duration(seconds: 3),
          times: 2,
          when: isSession,
        );
        final c = await _ready(r);
        expect(c.offline, isFalse);
        expect(c.ready, isTrue);
        expect(c.state.balance, 10000);
        expect(
          r.sleeps.first,
          greaterThanOrEqualTo(const Duration(seconds: 3)),
        );
      },
    );

    test(
      'unauthenticated on session creates a new device and says the table expired',
      () async {
        final r = await _rig(signedIn: true);
        final old = r.server.account.token;
        r.server.wipeAccounts();
        final c = await _ready(r);

        expect(r.server.devicesCreated, 1);
        expect(c.message, _expired);
        expect(c.ready, isTrue);
        expect(c.state.balance, 10000);
        final stored = await r.store.loadAccount();
        expect(stored!.token, isNot(old));
        expect(stored.token, r.server.account.token);
      },
    );

    test(
      'an unacked round in the session resumes: locked state from the verified response, needsResume',
      () async {
        final r = await _rig(signedIn: true);
        final a = r.server.account;
        final res = r.server.settleDirect(a, [
          Bet(BetSpot.straight(17), 100),
          Bet(BetSpot.even(BetKind.red), 50),
        ]);
        final c = await _ready(r);

        expect(c.needsResume, isTrue);
        expect(c.state.phase, anyOf(Phase.locked, Phase.spinning));
        final k = c.state.committed!;
        expect(k.pocket, res.pocket);
        expect(k.nonce, res.nonce);
        expect(k.commitment, res.commitment);
        expect(k.clientSeed, res.clientSeed);
        expect(k.serverSeed, _bytes(res.revealedServerSeed));
        expect(k.stake, 150);
        expect(k.bets, _betsOf(res));
        expect(c.state.balance, res.balance - res.totalReturned);
      },
    );
  });

  group('spin', () {
    test(
      'happy path: pending saved first, request fields right, verified, locked then settled, ack only on nextRound',
      () async {
        final r = await _rig();
        r.appVersion = '9.8.7';
        final c = await _ready(r);
        final a = r.server.account;
        final commitment = a.commitment;
        final bets = _placeTwo(c);
        final expected = r.server.nextPocket(a);

        RoundRequest? pendingAtRequest;
        r.server.onRequest = (rec) async {
          if (isSpin(rec)) pendingAtRequest = await r.store.loadPending();
        };
        final pocket = await c.spin();

        expect(pocket, expected);
        final rec = r.spins.single;
        final req = RoundRequest.fromJson(rec.json);
        expect(rec.auth, 'Bearer ${a.token}');
        expect(req.roundId, matches(_uuid4));
        expect(req.expectedNonce, 0);
        expect(req.expectedCommitment, commitment);
        expect(req.clientSeed, 'lucky1234');
        expect(req.rulesetId, Ruleset.standardId);
        expect(req.laPartage, isTrue);
        expect(req.appVersion, '9.8.7');
        expect(req.bets, [
          BetDto(spot: BetSpot.straight(17).id, amount: 100),
          BetDto(spot: BetSpot.even(BetKind.red).id, amount: 50),
        ]);
        expect(
          pendingAtRequest,
          req,
          reason: 'pending must be saved before the request',
        );
        expect(await r.store.loadPending(), isNull);

        // Locked state.
        final res = a.settled[req.roundId]!;
        expect(verifyRound(req, res).ok, isTrue);
        expect(c.state.phase, anyOf(Phase.locked, Phase.spinning));
        final k = c.state.committed!;
        expect(k.pocket, res.pocket);
        expect(k.nonce, 0);
        expect(k.clientSeed, 'lucky1234');
        expect(k.commitment, commitment);
        expect(k.serverSeed, _bytes(res.revealedServerSeed));
        expect(k.bets, bets);
        expect(k.stake, 150);
        expect(c.state.balance, 10000 - 150);
        expect(c.busy, isFalse);
        expect(c.waking, isFalse);
        expect(c.offline, isFalse);

        // Settled state.
        await c.finishSpin();
        final s = c.state;
        expect(s.phase, Phase.settled);
        expect(s.lastSettlement, settle(bets, pocket!, laPartage: true));
        expect(s.balance, res.balance);
        expect(s.balance, a.balance);
        expect(s.history.first, pocket);
        final rr = s.rounds.first;
        expect(rr.serverSeedHex, res.revealedServerSeed);
        expect(rr.commitment, commitment);
        expect(rr.nonce, 0);
        expect(rr.pocket, pocket);
        expect(rr.staked, 150);
        expect(rr.returned, res.totalReturned);
        expect(s.fairness.serverSeed, isEmpty);
        expect(s.fairness.commitment, res.nextCommitment);
        expect(s.fairness.commitment, a.commitment);
        expect(s.fairness.nonce, 1);
        expect(s.fairness.clientSeed, 'lucky1234');

        // Ack only on nextRound.
        await _pump();
        expect(r.server.requests.where(isAck), isEmpty);
        c.nextRound();
        await _pump();
        expect(r.server.acks, [req.roundId]);
        expect(r.server.requests.where(isAck).single.auth, 'Bearer ${a.token}');
        expect(a.unacked, isNull);
        expect(c.state.phase, Phase.betting);
      },
    );

    test(
      'the request carries the La Partage setting and it is stored',
      () async {
        final r = await _rig();
        final c = await _ready(r);
        c.setLaPartage(false);
        await _pump();
        _placeTwo(c);
        await c.spin();
        expect(RoundRequest.fromJson(r.spins.single.json).laPartage, isFalse);
        expect(await r.store.loadLaPartage(), isFalse);
      },
    );

    test('each round gets a fresh roundId', () async {
      final r = await _rig();
      final c = await _ready(r);
      _placeTwo(c);
      await c.spin();
      await c.finishSpin();
      c.nextRound();
      await _pump();
      c.rebet();
      await c.spin();
      final ids = [for (final s in r.spins) (s.json! as Map)['roundId']];
      expect(ids, hasLength(2));
      expect(ids[0], isNot(ids[1]));
      expect(RoundRequest.fromJson(r.spins.last.json).expectedNonce, 1);
    });

    test('no request goes out until the pending round is saved', () async {
      final r = await _rig();
      final gated = _GatedStore(r.store);
      final c = (await _rig(server: r.server, store: gated)).open();
      await c.init();
      _placeTwo(c);

      gated.gate = Completer<void>();
      final f = c.spin();
      await _pump();
      expect(r.spins, isEmpty, reason: 'savePending has not completed yet');
      gated.gate!.complete();
      final pocket = await f;
      expect(pocket, isNotNull);
      expect(r.spins, hasLength(1));
    });

    test(
      'an empty table is refused locally: no request, engine message',
      () async {
        final r = await _rig();
        final c = await _ready(r);
        final before = r.server.requests.length;
        expect(await c.spin(), isNull);
        expect(r.server.requests.length, before);
        expect(c.message, 'Place a bet first.');
        expect(await r.store.loadPending(), isNull);
        expect(c.state.phase, Phase.betting);
      },
    );

    test(
      'network failures are retried with the identical request; waking after 5 s; cleared on success',
      () async {
        final r = await _rig();
        final c = await _ready(r);
        _placeTwo(c);
        r.server.injectNetworkErrors(6, when: isSpin);
        final pocket = await c.spin();

        expect(pocket, isNotNull);
        expect(r.spins, hasLength(7));
        expect(
          {for (final s in r.spins) s.body},
          hasLength(1),
          reason: 'every retry resends the byte-identical body',
        );
        expect(r.server.roundsSettled, 1);
        expect(r.sleeps.take(5).toList(), [
          const Duration(milliseconds: 500),
          const Duration(seconds: 1),
          const Duration(seconds: 2),
          const Duration(seconds: 4),
          const Duration(seconds: 8),
        ]);
        expect(r.seen[0].waking, isFalse);
        expect(r.seen[1].waking, isFalse);
        expect(r.seen[4].waking, isTrue, reason: '7.5 s have passed');
        expect(r.seen[5].waking, isTrue);
        expect(c.waking, isFalse);
        expect(c.offline, isFalse);
        expect(await r.store.loadPending(), isNull);
        expect(c.state.balance, 10000 - 150);
      },
    );

    test(
      'a chain longer than 20 s sets offline but keeps retrying until it succeeds',
      () async {
        final r = await _rig();
        final c = await _ready(r);
        _placeTwo(c);
        r.server.injectNetworkErrors(12, when: isSpin);
        final pocket = await c.spin();

        expect(
          pocket,
          isNotNull,
          reason: 'a committed round is never abandoned',
        );
        expect(r.spins, hasLength(13));
        expect(r.seen.first.offline, isFalse);
        expect(r.seen[7].offline, isTrue);
        expect(r.sleeps.every((d) => d <= const Duration(seconds: 8)), isTrue);
        expect(c.offline, isFalse);
        expect(c.waking, isFalse);
        expect(r.server.roundsSettled, 1);
      },
    );

    test(
      'a lost response is replayed by roundId: the round settles once',
      () async {
        final r = await _rig();
        final c = await _ready(r);
        _placeTwo(c);
        r.server.loseSpinResponses(1);
        final pocket = await c.spin();

        expect(pocket, isNotNull);
        expect(r.spins, hasLength(2));
        expect(r.server.roundsSettled, 1);
        expect(c.state.balance, 10000 - 150);
        await c.finishSpin();
        expect(c.state.balance, r.server.account.balance);
      },
    );

    test(
      'a 503 with Retry-After is retried after at least that long, same body',
      () async {
        final r = await _rig();
        final c = await _ready(r);
        _placeTwo(c);
        r.server.injectError(
          ApiErrorCode.unavailable,
          503,
          retryAfter: const Duration(seconds: 5),
          when: isSpin,
        );
        expect(await c.spin(), isNotNull);
        expect(
          r.sleeps.first,
          greaterThanOrEqualTo(const Duration(seconds: 5)),
        );
        expect({for (final s in r.spins) s.body}, hasLength(1));
      },
    );

    test(
      'stale_commitment: bets kept, session refreshed, message shown, no pending left',
      () async {
        final r = await _rig();
        final c = await _ready(r);
        final a = r.server.account;
        final bets = _placeTwo(c);
        // Another tab plays a round first, so the client's nonce is stale.
        final other = r.server.settleDirect(a, [Bet(BetSpot.straight(1), 10)]);
        a.unacked = null;
        final sessionsBefore = r.sessions.length;

        expect(await c.spin(), isNull);
        expect(c.message, _movedOn);
        expect(c.state.phase, Phase.betting);
        expect(c.state.table.bets, bets);
        expect(await r.store.loadPending(), isNull);
        expect(r.sessions.length, greaterThan(sessionsBefore));
        expect(c.state.fairness.nonce, 1);
        expect(c.state.fairness.commitment, a.commitment);
        expect(c.state.balance, a.balance);
        expect(other.nonce, 0);
        expect(c.busy, isFalse);

        // The same table can now be spun against the refreshed commitment.
        expect(await c.spin(), isNotNull);
        expect(RoundRequest.fromJson(r.spins.last.json).expectedNonce, 1);
      },
    );

    test('ruleset_changed behaves like stale_commitment', () async {
      final r = await _rig();
      final c = await _ready(r);
      final bets = _placeTwo(c);
      r.server.injectError(ApiErrorCode.rulesetChanged, 409, when: isSpin);
      expect(await c.spin(), isNull);
      expect(c.message, _movedOn);
      expect(c.state.table.bets, bets);
      expect(await r.store.loadPending(), isNull);
    });

    test(
      'insufficient_balance: bets kept, wording matches the local controller, uses details.available',
      () async {
        final r = await _rig();
        final c = await _ready(r);
        final bets = _placeTwo(c);
        r.server.account.balance = 1500;
        r.server.injectError(
          ApiErrorCode.insufficientBalance,
          422,
          details: {'available': 1500},
          when: isSpin,
        );
        final sessionsBefore = r.sessions.length;
        expect(await c.spin(), isNull);
        expect(c.message, 'Not enough chips. You have 1,500 available.');
        expect(c.state.table.bets, bets);
        expect(await r.store.loadPending(), isNull);
        expect(r.sessions.length, greaterThan(sessionsBefore));
        expect(c.state.balance, 1500);
      },
    );

    for (final (code, status) in [
      (ApiErrorCode.spotLimit, 422),
      (ApiErrorCode.tableLimit, 422),
      (ApiErrorCode.invalidBet, 400),
    ]) {
      test(
        '${code.wire}: bets kept, pending cleared, a message is shown, session refreshed',
        () async {
          final r = await _rig();
          final c = await _ready(r);
          final bets = _placeTwo(c);
          r.server.injectError(
            code,
            status,
            details: {'limit': 5000},
            when: isSpin,
          );
          final sessionsBefore = r.sessions.length;
          expect(await c.spin(), isNull);
          expect(c.message, isNotNull);
          expect(c.state.table.bets, bets);
          expect(c.state.phase, Phase.betting);
          expect(await r.store.loadPending(), isNull);
          expect(r.sessions.length, greaterThan(sessionsBefore));
          expect(c.busy, isFalse);
        },
      );
    }

    test(
      'round_in_progress: pending cleared, the unacked round resumes',
      () async {
        final r = await _rig();
        final c = await _ready(r);
        final a = r.server.account;
        _placeTwo(c);
        // Another tab settled a round that is still unacked.
        final res = r.server.settleDirect(a, [Bet(BetSpot.straight(3), 10)]);
        r.server.injectError(ApiErrorCode.roundInProgress, 409, when: isSpin);

        expect(await c.spin(), isNull);
        expect(await r.store.loadPending(), isNull);
        expect(c.needsResume, isTrue);
        expect(c.state.committed!.pocket, res.pocket);
        expect(c.state.committed!.nonce, res.nonce);
      },
    );

    test(
      'upgrade_required: bets kept, pending cleared, reload message',
      () async {
        final r = await _rig();
        final c = await _ready(r);
        final bets = _placeTwo(c);
        r.server.injectError(ApiErrorCode.upgradeRequired, 426, when: isSpin);
        expect(await c.spin(), isNull);
        expect(c.message, _upgrade);
        expect(c.state.table.bets, bets);
        expect(await r.store.loadPending(), isNull);
      },
    );

    test(
      'unauthenticated during a spin: new device, message, bets kept',
      () async {
        final r = await _rig();
        final c = await _ready(r);
        final bets = _placeTwo(c);
        final old = r.server.account.token;
        r.server.wipeAccounts();

        expect(await c.spin(), isNull);
        expect(c.message, _expired);
        expect(c.state.table.bets, bets);
        expect(await r.store.loadPending(), isNull);
        expect(r.server.devicesCreated, 2);
        expect((await r.store.loadAccount())!.token, isNot(old));
        expect(c.state.balance, 10000);
      },
    );

    for (final t in Tamper.values) {
      test(
        'a response failing verifyRound (tampered ${t.name}): message shown, balance follows the server',
        () async {
          final r = await _rig();
          final c = await _ready(r);
          _placeTwo(c);
          r.server.tamper = t;
          await c.spin();

          expect(c.message, _failedCheck);
          expect(await r.store.loadPending(), isNull);
          await c.finishSpin();
          expect(c.state.balance, r.server.account.balance);
          expect(c.state.phase, Phase.settled);
        },
      );
    }

    test('a verified spin shows no fairness-check message', () async {
      final c = await _ready(await _rig());
      _placeTwo(c);
      await c.spin();
      expect(c.message, isNull);
    });
  });

  group('reload', () {
    test(
      'pending in the store at launch is resent once with the same roundId, then resumes from the session',
      () async {
        final r = await _rig(signedIn: true);
        final a = r.server.account;
        final req = r.server.requestFor(a, [
          Bet(BetSpot.straight(17), 100),
          Bet(BetSpot.even(BetKind.red), 50),
        ]);
        await r.store.savePending(req);
        final expected = r.server.nextPocket(a);

        final c = await _ready(r);

        expect(r.spins, hasLength(1));
        expect(r.spins.single.body, jsonEncode(req.toJson()));
        expect(await r.store.loadPending(), isNull);
        expect(r.server.roundsSettled, 1);
        expect(c.needsResume, isTrue);
        expect(c.state.committed!.pocket, expected);
        expect(c.state.committed!.stake, 150);
        expect(c.state.balance, 10000 - 150);
        await c.finishSpin();
        expect(c.state.balance, a.balance);
      },
    );

    test(
      'pending the server already settled is replayed, not played twice',
      () async {
        final r = await _rig(signedIn: true);
        final a = r.server.account;
        final req = r.server.requestFor(a, [Bet(BetSpot.straight(17), 100)]);
        await r.store.savePending(req);
        final settled = r.server.settleRequest(a, req);

        final c = await _ready(r);
        expect(r.server.roundsSettled, 1);
        expect(r.spins, hasLength(1));
        expect(await r.store.loadPending(), isNull);
        expect(c.needsResume, isTrue);
        expect(c.state.committed!.pocket, settled.pocket);
        expect(c.state.balance, settled.balance - settled.totalReturned);
      },
    );

    test(
      'a refused pending round is cleared and its bets stay on the table',
      () async {
        final r = await _rig(signedIn: true);
        final a = r.server.account;
        final bets = [
          Bet(BetSpot.straight(17), 100),
          Bet(BetSpot.even(BetKind.red), 50),
        ];
        final stale = r.server.requestFor(a, bets);
        await r.store.savePending(stale);
        // The table moved on since the request was built.
        r.server.settleDirect(a, [Bet(BetSpot.straight(1), 10)]);
        a.unacked = null;

        final c = await _ready(r);
        expect(await r.store.loadPending(), isNull);
        expect(c.message, _movedOn);
        expect(c.needsResume, isFalse);
        expect(c.state.phase, Phase.betting);
        expect(c.state.table.bets, bets);
        expect(c.state.fairness.nonce, 1);
      },
    );

    test(
      'kill and reopen after the spin resumes the same round and settles exactly once',
      () async {
        final r = await _rig();
        final c1 = await _ready(r);
        _placeTwo(c1);
        final pocket = await c1.spin();
        final roundId = r.spins.single.json is Map
            ? (r.spins.single.json! as Map)['roundId']
            : null;

        final c2 = await _ready(r);
        expect(c2.needsResume, isTrue);
        expect(c2.state.committed!.pocket, pocket);
        await c2.finishSpin();
        expect(c2.state.phase, Phase.settled);
        expect(c2.state.balance, r.server.account.balance);
        expect(c2.state.rounds.first.pocket, pocket);
        expect(r.server.roundsSettled, 1);
        expect(r.spins, hasLength(1));
        c2.nextRound();
        await _pump();
        expect(r.server.acks, [roundId]);
      },
    );

    test(
      'a lost ack just resumes the round once more on the next launch',
      () async {
        final r = await _rig();
        final c1 = await _ready(r);
        _placeTwo(c1);
        await c1.spin();
        await c1.finishSpin();
        r.server.injectNetworkErrors(100, when: isAck);
        c1.nextRound();
        await _pump();
        expect(c1.state.phase, Phase.betting);
        expect(r.server.account.unacked, isNotNull);

        final c2 = await _ready(r);
        expect(c2.needsResume, isTrue);
      },
    );
  });

  group('offline', () {
    test(
      'offline at launch: ready and offline, spin returns null with no request, retry() recovers',
      () async {
        final r = await _rig(signedIn: true, balance: 7777);
        r.server.networkDown = true;
        final c = await _ready(r);

        expect(c.ready, isTrue);
        expect(c.offline, isTrue);
        _placeTwo(c);
        final before = r.server.requests.length;
        expect(await c.spin(), isNull);
        expect(r.server.requests.length, before);
        expect(r.spins, isEmpty);

        r.server.networkDown = false;
        await c.retry();
        expect(c.offline, isFalse);
        expect(c.state.balance, 7777);
        expect(c.state.fairness.commitment, r.server.account.commitment);
        expect(await c.spin(), isNotNull);
      },
    );

    test('offline on a fresh install: retry() creates the device', () async {
      final r = await _rig();
      r.server.networkDown = true;
      final c = await _ready(r);
      expect(c.ready, isTrue);
      expect(c.offline, isTrue);
      expect(r.server.devicesCreated, 0);

      r.server.networkDown = false;
      await c.retry();
      expect(c.offline, isFalse);
      expect(r.server.devicesCreated, 1);
      expect(c.state.balance, 10000);
      expect((await r.store.loadAccount())!.token, r.server.account.token);
    });
  });

  group('top-up', () {
    test(
      'success: POST /v1/topup with a UUID v4 id, balance from the response',
      () async {
        final r = await _rig(signedIn: true, balance: 0);
        final c = await _ready(r);
        expect(c.state.balance, 0);
        await (c as dynamic).topUp();
        await _pump();

        final rec = r.server.requests.singleWhere(isTopup);
        expect((rec.json! as Map)['topupId'], matches(_uuid4));
        expect(c.state.balance, 10000);
        expect(c.message, isNull);
      },
    );

    test(
      'topup_not_eligible: a "Free chips again in N min." message, balance unchanged',
      () async {
        final r = await _rig(signedIn: true, balance: 0);
        final c = await _ready(r);
        final at = DateTime.now()
            .add(const Duration(minutes: 30, seconds: 20))
            .millisecondsSinceEpoch;
        r.server.injectError(
          ApiErrorCode.topupNotEligible,
          422,
          details: {'nextEligibleAt': at},
          when: isTopup,
        );
        await (c as dynamic).topUp();
        await _pump();

        final m = RegExp(
          r'^Free chips again in (\d+) min\.$',
        ).firstMatch(c.message ?? '');
        expect(m, isNotNull, reason: 'got: ${c.message}');
        expect(int.parse(m![1]!), inInclusiveRange(29, 31));
        expect(c.state.balance, 0);
      },
    );

    test('a transient failure is retried with the same topupId', () async {
      final r = await _rig(signedIn: true, balance: 0);
      final c = await _ready(r);
      r.server.injectNetworkErrors(2, when: isTopup);
      await (c as dynamic).topUp();
      await _pump();

      final bodies = r.server.requests
          .where(isTopup)
          .map((x) => x.body)
          .toSet();
      expect(r.server.requests.where(isTopup), hasLength(3));
      expect(bodies, hasLength(1));
      expect(c.state.balance, 10000);
    });
  });

  group('client seed', () {
    test(
      'a valid seed is PUT, the session refreshed, and the next spin uses it',
      () async {
        final r = await _rig();
        final c = await _ready(r);
        final ok = await (c as dynamic).setClientSeed('my new seed');
        expect(ok, isTrue);
        final put = r.server.requests.singleWhere((x) => x.method == 'PUT');
        expect(put.path, '/v1/client-seed');
        expect(put.json, {'clientSeed': 'my new seed'});
        expect(
          r.server.requests.indexOf(r.sessions.last),
          greaterThan(r.server.requests.indexOf(put)),
        );
        expect(c.state.fairness.clientSeed, 'my new seed');

        _placeTwo(c);
        await c.spin();
        expect(
          RoundRequest.fromJson(r.spins.single.json).clientSeed,
          'my new seed',
        );
        expect(c.message, isNull);
      },
    );

    test(
      'an invalid seed is refused locally: false, message, no request',
      () async {
        final r = await _rig();
        final c = await _ready(r);
        final before = r.server.requests.length;
        expect(await (c as dynamic).setClientSeed(''), isFalse);
        expect(await (c as dynamic).setClientSeed('x' * 65), isFalse);
        expect(c.message, 'Use 1 to 64 characters.');
        expect(r.server.requests.length, before);
      },
    );
  });
}
