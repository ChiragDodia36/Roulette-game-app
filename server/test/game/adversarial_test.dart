import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_protocol/roulette_protocol.dart';
import 'package:roulette_server/src/db/database.dart';
import 'package:roulette_server/src/game/game_api.dart';
import 'package:test/test.dart';

import '../support/http_harness.dart';
import '../support/pg_harness.dart';
import '../support/test_db.dart';

final _red = even(BetKind.red);
final _black = even(BetKind.black);

// Pockets for scripted rounds: 2 is black, 1 is red, 0 is zero.
const _blackPocket = 2;
const _redPocket = 1;

Future<void> expectBalancedLedger(Database db, String id) async {
  expect(
    await ledgerSum(db, id),
    await balanceOf(db, id),
    reason: 'sum of ledger must equal the balance',
  );
}

Future<int> countKind(Database db, String id, String kind) => scalar(
  db,
  r'SELECT count(*) FROM ledger WHERE account_id = $1 AND kind = $2',
  [id, kind],
);

void main() {
  group('idempotency by roundId', () {
    dbTest('the same roundId sent 100 times settles exactly once', (db) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      final req = await nextRequest(api, p.caller);
      final first = await api.spin(p.caller, req);
      final replies = <String>[wire(first)];
      for (var i = 1; i < 100; i++) {
        replies.add(wire(await api.spin(p.caller, req)));
      }
      expect(replies.toSet(), hasLength(1), reason: '100 identical responses');
      expect(verifyRound(req, first).ok, isTrue);

      expect(
        await scalar(db, r'SELECT count(*) FROM rounds WHERE account_id = $1', [
          p.id,
        ]),
        1,
      );
      expect(await countKind(db, p.id, 'stake'), 1);
      expect(await countKind(db, p.id, 'payout'), 1);
      expect(await balanceOf(db, p.id), 10000 + first.net);
      expect(await nonceOf(db, p.id), 1, reason: 'nonce advanced once');
      expect(
        await scalar(db, r'SELECT count(*) FROM seeds WHERE account_id = $1', [
          p.id,
        ]),
        2,
        reason: 'one consumed seed and one new open seed',
      );
      await expectBalancedLedger(db, p.id);
    });

    dbTest(
      'the same roundId with a different body is 409 and never re-settles',
      (db) async {
        final api = makeApi(db);
        final p = await newPlayer(api);
        final req = await nextRequest(api, p.caller);
        final first = await api.spin(p.caller, req);
        final after = await snapshot(db, p.id);

        final variants = <String, RoundRequest>{
          'other amount': RoundRequest(
            roundId: req.roundId,
            expectedCommitment: req.expectedCommitment,
            expectedNonce: req.expectedNonce,
            clientSeed: req.clientSeed,
            rulesetId: req.rulesetId,
            laPartage: req.laPartage,
            bets: [bet(_red, 110)],
            appVersion: req.appVersion,
          ),
          'other spot': RoundRequest(
            roundId: req.roundId,
            expectedCommitment: req.expectedCommitment,
            expectedNonce: req.expectedNonce,
            clientSeed: req.clientSeed,
            rulesetId: req.rulesetId,
            laPartage: req.laPartage,
            bets: [bet(_black, 100)],
            appVersion: req.appVersion,
          ),
          'other client seed': RoundRequest(
            roundId: req.roundId,
            expectedCommitment: req.expectedCommitment,
            expectedNonce: req.expectedNonce,
            clientSeed: 'something else',
            rulesetId: req.rulesetId,
            laPartage: req.laPartage,
            bets: req.bets,
            appVersion: req.appVersion,
          ),
          'other la partage': RoundRequest(
            roundId: req.roundId,
            expectedCommitment: req.expectedCommitment,
            expectedNonce: req.expectedNonce,
            clientSeed: req.clientSeed,
            rulesetId: req.rulesetId,
            laPartage: !req.laPartage,
            bets: req.bets,
            appVersion: req.appVersion,
          ),
          'next nonce and commitment': RoundRequest(
            roundId: req.roundId,
            expectedCommitment: first.nextCommitment,
            expectedNonce: 1,
            clientSeed: req.clientSeed,
            rulesetId: req.rulesetId,
            laPartage: req.laPartage,
            bets: req.bets,
            appVersion: req.appVersion,
          ),
        };
        for (final e in variants.entries) {
          await expectLater(
            api.spin(p.caller, e.value),
            throwsA(failsWith(ApiErrorCode.staleCommitment, status: 409)),
            reason: e.key,
          );
        }
        expect(await snapshot(db, p.id), after, reason: 'nothing re-settled');
        expect(wire(await api.spin(p.caller, req)), wire(first));
      },
    );

    dbTest('the same roundId from another account is 409 and leaks nothing', (
      db,
    ) async {
      final api = makeApi(db);
      final a = await newPlayer(api);
      final b = await newPlayer(api);
      final req = await nextRequest(api, a.caller);
      final res = await api.spin(a.caller, req);
      final bBefore = await snapshot(db, b.id);
      final aBefore = await snapshot(db, a.id);

      final bReq = await nextRequest(api, b.caller, id: req.roundId);
      for (final r in [req, bReq]) {
        Object? caught;
        try {
          await api.spin(b.caller, r);
        } on Object catch (e) {
          caught = e;
        }
        expect(caught, failsWith(ApiErrorCode.staleCommitment, status: 409));
        final f = caught! as ApiFailure;
        final text = '${f.message} ${f.details} $f';
        for (final secret in [
          res.revealedServerSeed,
          res.commitment,
          res.nextCommitment,
          '${res.pocket}',
          a.id,
        ]) {
          expect(
            text.contains(secret),
            isFalse,
            reason: 'failure must not carry $secret',
          );
        }
      }
      expect(await snapshot(db, b.id), bBefore);
      expect(await snapshot(db, a.id), aBefore);
      expect(
        await scalar(db, r'SELECT count(*) FROM rounds WHERE id = $1', [
          req.roundId,
        ]),
        1,
      );
      await expectBalancedLedger(db, b.id);
    });
  });

  group('money edges', () {
    dbTest('a stake equal to the balance is accepted and can bust to 0', (
      db,
    ) async {
      final api = makeApi(db, seeds: ScriptedSeeds([_blackPocket]).call);
      final p = await newPlayer(api);
      final req = await nextRequest(
        api,
        p.caller,
        clientSeed: scriptedClientSeed,
        laPartage: false,
        bets: [bet(_red, 10000)],
      );
      final res = await api.spin(p.caller, req);
      expect(res.pocket, _blackPocket);
      expect(res.balance, 0);
      expect(await balanceOf(db, p.id), 0);
      expect(verifyRound(req, res).ok, isTrue);
      await expectBalancedLedger(db, p.id);

      final again = await nextRequest(api, p.caller);
      await expectLater(
        api.spin(p.caller, again),
        throwsA(
          failsWith(
            ApiErrorCode.insufficientBalance,
            status: 422,
          ).having((e) => e.details, 'details', {'available': 0}),
        ),
      );
    });

    dbTest('a stake equal to the balance that wins doubles it', (db) async {
      final api = makeApi(db, seeds: ScriptedSeeds([_redPocket]).call);
      final p = await newPlayer(api);
      final res = await api.spin(
        p.caller,
        await nextRequest(
          api,
          p.caller,
          clientSeed: scriptedClientSeed,
          bets: [bet(_red, 10000)],
        ),
      );
      expect(res.pocket, _redPocket);
      expect(res.balance, 20000);
      await expectBalancedLedger(db, p.id);
    });

    dbTest('a stake one chip over the balance is insufficient_balance with '
        'details.available', (db) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      final over = await nextRequest(
        api,
        p.caller,
        bets: [bet(_red, 10000), bet(BetSpot.straight(5), 10)],
      );
      await expectLater(
        api.spin(p.caller, over),
        throwsA(
          failsWith(
            ApiErrorCode.insufficientBalance,
            status: 422,
          ).having((e) => e.details, 'details', {'available': 10000}),
        ),
      );
      final over2 = await nextRequest(
        api,
        p.caller,
        bets: [
          bet(BetSpot.straight(5), 5000),
          bet(BetSpot.straight(6), 5000),
          bet(BetSpot.dozen(1), 10000),
          bet(BetSpot.dozen(2), 10000),
          bet(BetSpot.dozen(3), 10000),
          bet(_red, 10000),
          bet(_black, 10000),
          bet(BetSpot.straight(7), 10),
        ],
      );
      expect(over2.bets.fold<int>(0, (a, b) => a + b.amount), 60010);
      await fund(db, p.id, 50000);
      await expectLater(
        api.spin(p.caller, over2),
        throwsA(
          failsWith(
            ApiErrorCode.insufficientBalance,
            status: 422,
          ).having((e) => e.details, 'details', {'available': 50000}),
        ),
      );
    });

    dbTest('spot limits: exactly at the limit is fine, one chip over is '
        'spot_limit (inside 5000, outside 10000)', (db) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      await fund(db, p.id, 1000000);

      final inside = await api.spin(
        p.caller,
        await nextRequest(
          api,
          p.caller,
          bets: [bet(BetSpot.straight(17), 5000)],
        ),
      );
      expect(inside.totalStaked, 5000);
      final outside = await api.spin(
        p.caller,
        await nextRequest(api, p.caller, bets: [bet(_red, 10000)]),
      );
      expect(outside.totalStaked, 10000);

      final snap = await snapshot(db, p.id);
      for (final (spot, amount, limit) in [
        (BetSpot.straight(17), 5010, 5000),
        (BetSpot.corner(1), 5010, 5000),
        (_red, 10010, 10000),
        (BetSpot.dozen(1), 10010, 10000),
      ]) {
        await expectLater(
          api.spin(
            p.caller,
            await nextRequest(api, p.caller, bets: [bet(spot, amount)]),
          ),
          throwsA(
            failsWith(
              ApiErrorCode.spotLimit,
              status: 422,
            ).having((e) => e.details, 'details', {'limit': limit}),
          ),
          reason: '${spot.id} $amount',
        );
      }
      expect(await snapshot(db, p.id), snap);
      await expectBalancedLedger(db, p.id);
    });

    dbTest('table limit: exactly 50,000 is fine, one chip over is '
        'table_limit', (db) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      await fund(db, p.id, 1000000);
      final five = [
        for (final k in [
          BetKind.red,
          BetKind.black,
          BetKind.odd,
          BetKind.even,
          BetKind.low,
        ])
          bet(even(k), 10000),
      ];
      final ok = await api.spin(
        p.caller,
        await nextRequest(api, p.caller, bets: five),
      );
      expect(ok.totalStaked, 50000);

      final snap = await snapshot(db, p.id);
      await expectLater(
        api.spin(
          p.caller,
          await nextRequest(
            api,
            p.caller,
            bets: [...five, bet(BetSpot.straight(7), 10)],
          ),
        ),
        throwsA(
          failsWith(
            ApiErrorCode.tableLimit,
            status: 422,
          ).having((e) => e.details, 'details', {'limit': 50000}),
        ),
      );
      expect(await snapshot(db, p.id), snap);
    });

    dbTest('an amount that is not a multiple of minChip is invalid_bet', (
      db,
    ) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      final snap = await snapshot(db, p.id);
      for (final amount in [1, 5, 15, 9, 11, 101, 10001]) {
        await expectLater(
          api.spin(
            p.caller,
            await nextRequest(api, p.caller, bets: [bet(_red, amount)]),
          ),
          throwsA(failsWith(ApiErrorCode.invalidBet, status: 422)),
          reason: '$amount',
        );
      }
      await expectLater(
        api.spin(
          p.caller,
          await nextRequest(
            api,
            p.caller,
            bets: [bet(_red, 100), bet(BetSpot.straight(3), 15)],
          ),
        ),
        throwsA(failsWith(ApiErrorCode.invalidBet, status: 422)),
        reason: 'one bad stack spoils the whole round',
      );
      expect(await snapshot(db, p.id), snap);
    });

    dbTest('157 distinct spots at once settle and verify', (db) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      final spots = BetSpot.allSpots();
      expect(spots, hasLength(157));
      final req = await nextRequest(
        api,
        p.caller,
        bets: [for (final s in spots) bet(s, 10)],
      );
      final res = await api.spin(p.caller, req);
      expect(res.outcomes, hasLength(157));
      expect(res.totalStaked, 1570);
      expect(verifyRound(req, res).ok, isTrue);
      expect(
        await scalar(
          db,
          r'SELECT count(*) FROM round_bets WHERE round_id = $1',
          [req.roundId],
        ),
        157,
      );
      expect(await balanceOf(db, p.id), res.balance);
      await expectBalancedLedger(db, p.id);
    });

    dbTest('an unknown ruleset id is ruleset_changed (409), not a settlement', (
      db,
    ) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      final snap = await snapshot(db, p.id);
      await expectLater(
        api.spin(
          p.caller,
          await nextRequest(api, p.caller, rulesetId: 'eu-std-999'),
        ),
        throwsA(failsWith(ApiErrorCode.rulesetChanged, status: 409)),
      );
      expect(await snapshot(db, p.id), snap);
    });
  });

  group('free top-up', () {
    dbTest('refused while not broke (balance >= minChip)', (db) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      for (final balance in [10000, 10]) {
        await fund(db, p.id, balance);
        await expectLater(
          api.topup(p.caller, TopupRequest(topupId: newRoundId())),
          throwsA(failsWith(ApiErrorCode.topupNotEligible, status: 422)),
          reason: 'balance $balance',
        );
      }
      expect(await countKind(db, p.id, 'topup'), 0);
      await expectBalancedLedger(db, p.id);
    });

    dbTest('grants back to 10,000 when broke and books it in the ledger', (
      db,
    ) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      await fund(db, p.id, 9);
      final t = await api.topup(p.caller, TopupRequest(topupId: newRoundId()));
      expect(t.granted, 9991);
      expect(t.balance, 10000);
      expect(await balanceOf(db, p.id), 10000);
      expect(await countKind(db, p.id, 'topup'), 1);
      await expectBalancedLedger(db, p.id);
    });

    dbTest('10-minute cooldown between top-ups', (db) async {
      var now = DateTime.utc(2026, 12, 14, 8);
      final api = makeApi(db, now: () => now);
      final p = await newPlayer(api);
      await fund(db, p.id, 4);
      final first = await api.topup(
        p.caller,
        TopupRequest(topupId: newRoundId()),
      );
      expect(
        first.nextEligibleAt,
        now.add(const Duration(minutes: 10)).millisecondsSinceEpoch,
      );
      await fund(db, p.id, 4);
      now = now.add(const Duration(minutes: 9, seconds: 59));
      await expectLater(
        api.topup(p.caller, TopupRequest(topupId: newRoundId())),
        throwsA(
          failsWith(ApiErrorCode.topupNotEligible, status: 422).having(
            (e) => e.details?['nextEligibleAt'],
            'nextEligibleAt',
            first.nextEligibleAt,
          ),
        ),
      );
      now = now.add(const Duration(seconds: 2));
      final second = await api.topup(
        p.caller,
        TopupRequest(topupId: newRoundId()),
      );
      expect(second.balance, 10000);
      await expectBalancedLedger(db, p.id);
    });

    dbTest('at most 5 top-ups a day, then the next UTC day', (db) async {
      var now = DateTime.utc(2026, 12, 14, 8);
      final api = makeApi(db, now: () => now);
      final p = await newPlayer(api);
      for (var i = 0; i < 5; i++) {
        await fund(db, p.id, 4);
        await api.topup(p.caller, TopupRequest(topupId: newRoundId()));
        now = now.add(const Duration(minutes: 11));
      }
      await fund(db, p.id, 4);
      await expectLater(
        api.topup(p.caller, TopupRequest(topupId: newRoundId())),
        throwsA(
          failsWith(ApiErrorCode.topupNotEligible, status: 422).having(
            (e) => e.details?['nextEligibleAt'],
            'nextEligibleAt',
            DateTime.utc(2026, 12, 15).millisecondsSinceEpoch,
          ),
        ),
        reason: 'the sixth in one day',
      );
      expect(await countKind(db, p.id, 'topup'), 5);
      now = DateTime.utc(2026, 12, 15, 0, 0, 1);
      final next = await api.topup(
        p.caller,
        TopupRequest(topupId: newRoundId()),
      );
      expect(next.balance, 10000);
      expect(await countKind(db, p.id, 'topup'), 6);
      await expectBalancedLedger(db, p.id);
    });

    dbTest('replaying a topupId returns the stored answer and grants once', (
      db,
    ) async {
      var now = DateTime.utc(2026, 12, 14, 8);
      final api = makeApi(db, now: () => now);
      final p = await newPlayer(api);
      await fund(db, p.id, 4);
      final id = newRoundId();
      final first = await api.topup(p.caller, TopupRequest(topupId: id));
      now = now.add(const Duration(hours: 3));
      for (var i = 0; i < 5; i++) {
        expect(
          await api.topup(p.caller, TopupRequest(topupId: id)),
          first,
          reason: 'replay $i, even though the player is no longer broke',
        );
      }
      expect(await countKind(db, p.id, 'topup'), 1);
      expect(await balanceOf(db, p.id), 10000);
      expect(
        await scalar(db, r'SELECT topups_today FROM accounts WHERE id = $1', [
          p.id,
        ]),
        1,
      );
      await expectBalancedLedger(db, p.id);
    });
  });

  group('balance cap', () {
    dbTest('a win past Ruleset.maxBalance is a clean refusal or a clamp, never '
        'a 500', (db) async {
      final api = makeApi(db, seeds: ScriptedSeeds([_redPocket]).call);
      final http = Http(api);
      final created = await http.call('POST', '/v1/devices');
      final device = DeviceCreated.fromJson(created.map['device']);
      final id = device.deviceId;
      await fund(db, id, Ruleset.maxBalance - 5);

      final session = SessionResponse.fromJson(
        (await http.call('GET', '/v1/session', token: device.token)).json,
      );
      final req = RoundRequest(
        roundId: newRoundId(),
        expectedCommitment: session.commitment,
        expectedNonce: session.nonce,
        clientSeed: scriptedClientSeed,
        rulesetId: Ruleset.standardId,
        laPartage: true,
        bets: [bet(_red, 10)],
        appVersion: '1.0.0+1',
      );
      final r = await http.call(
        'POST',
        '/v1/rounds',
        token: device.token,
        body: req.toJson(),
      );
      printOnFailure('status ${r.status} body ${r.raw}');
      printOnFailure(http.logs.join('\n'));
      expect(
        r.status,
        isNot(500),
        reason: 'a win over the 1e12 cap must not crash',
      );
      expect(r.status, anyOf(200, 409, 422));

      final balance = await balanceOf(db, id);
      expect(balance, lessThanOrEqualTo(Ruleset.maxBalance));
      await expectBalancedLedger(db, id);
      if (r.status == 200) {
        expect(RoundResponse.fromJson(r.json).balance, balance);
      } else {
        expect(await nonceOf(db, id), 0, reason: 'a refusal settles nothing');
        expect(
          (await http.call('GET', '/v1/session', token: device.token)).status,
          200,
        );
      }
    });
  });
}
