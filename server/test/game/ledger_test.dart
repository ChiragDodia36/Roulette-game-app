import 'dart:math';

import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_protocol/roulette_protocol.dart';
import 'package:roulette_server/src/db/database.dart';
import 'package:roulette_server/src/game/game_api.dart';
import 'package:test/test.dart';

import '../support/pg_harness.dart';
import '../support/test_db.dart';

final _red = even(BetKind.red);
final _black = even(BetKind.black);

Future<void> expectInvariants(Database db, List<Player> players) async {
  for (final p in players) {
    expect(
      await ledgerSum(db, p.id),
      await balanceOf(db, p.id),
      reason: 'sum of ledger == balance for ${p.id}',
    );
  }
  expect(
    await scalar(db, r'SELECT count(*) FROM accounts WHERE balance < 0'),
    0,
    reason: 'balance never negative',
  );
  expect(
    await scalar(db, r'''
SELECT count(*) FROM rounds r WHERE
  (SELECT count(*) FROM ledger l WHERE l.round_id = r.id AND l.kind = 'stake') <> 1
  OR (SELECT count(*) FROM ledger l WHERE l.round_id = r.id AND l.kind = 'payout') <> 1
  OR (SELECT count(*) FROM ledger l WHERE l.round_id = r.id) <> 2'''),
    0,
    reason: 'each round has exactly one stake and one payout row',
  );
  expect(
    await scalar(db, r'''
SELECT count(*) FROM rounds r WHERE
  (SELECT amount FROM ledger l WHERE l.round_id = r.id AND l.kind = 'stake') <> -r.stake
  OR (SELECT amount FROM ledger l WHERE l.round_id = r.id AND l.kind = 'payout') <> r.payout
  OR r.net <> r.payout - r.stake'''),
    0,
    reason: 'ledger rows match the round row',
  );
  expect(
    await scalar(
      db,
      r'''
SELECT count(*) FROM rounds r WHERE r.stake <>
  (SELECT coalesce(sum(amount), 0) FROM round_bets b WHERE b.round_id = r.id)
  OR r.payout <>
  (SELECT coalesce(sum(returned), 0) FROM round_bets b WHERE b.round_id = r.id)''',
    ),
    0,
    reason: 'round totals equal the sum of their bets',
  );
}

void main() {
  dbTest('after 300 random spins, top-ups and acks the ledger equals every '
      'balance', (db) async {
    var now = DateTime.utc(2026, 12, 14, 8);
    final api = makeApi(db, now: () => now);
    final rng = Random(20261214);
    final players = [for (var i = 0; i < 3; i++) await newPlayer(api)];
    final lastRound = <String, String>{};
    final spots = BetSpot.allSpots();
    var spins = 0;
    var topups = 0;
    var refused = 0;

    Future<void> spin(Player p, int balance) async {
      final List<BetDto> bets;
      if (rng.nextInt(6) == 0) {
        final all = min(balance - balance % 10, 10000);
        bets = [bet(rng.nextBool() ? _red : _black, all)];
      } else {
        final chosen = <String, int>{};
        var budget = balance;
        for (var k = 0; k < 1 + rng.nextInt(8); k++) {
          final spot = spots[rng.nextInt(spots.length)];
          final cap = min(budget, spot.isInside ? 5000 : 10000);
          final amount = (1 + rng.nextInt(max(1, cap ~/ 10 ~/ 3 + 1))) * 10;
          if (chosen.containsKey(spot.id) || amount > cap) continue;
          chosen[spot.id] = amount;
          budget -= amount;
        }
        if (chosen.isEmpty) chosen[_red.id] = 10;
        bets = [
          for (final e in chosen.entries) BetDto(spot: e.key, amount: e.value),
        ];
      }
      final req = await nextRequest(
        api,
        p.caller,
        bets: bets,
        laPartage: rng.nextBool(),
      );
      final res = await api.spin(p.caller, req);
      expect(verifyRound(req, res).ok, isTrue);
      lastRound[p.id] = req.roundId;
      spins++;
    }

    for (var op = 0; op < 300; op++) {
      final p = players[rng.nextInt(players.length)];
      final balance = await balanceOf(db, p.id);
      final roll = rng.nextInt(100);
      if (balance < 10 || roll < 12) {
        now = now.add(const Duration(minutes: 11));
        if (rng.nextInt(8) == 0) now = now.add(const Duration(days: 1));
        try {
          await api.topup(p.caller, TopupRequest(topupId: newRoundId()));
          topups++;
        } on ApiFailure catch (f) {
          expect(f.code, ApiErrorCode.topupNotEligible);
          refused++;
        }
      } else if (roll < 22) {
        final own = lastRound[p.id];
        await api.ack(p.caller, own ?? newRoundId());
        await api.ack(p.caller, lastRound[players.first.id] ?? newRoundId());
      } else {
        await spin(p, balance);
      }
      expect(await balanceOf(db, p.id), greaterThanOrEqualTo(0));
      if (op % 50 == 49) await expectInvariants(db, players);
    }
    await expectInvariants(db, players);
    printOnFailure('spins $spins topups $topups refused topups $refused');
    expect(spins, greaterThan(150));
    expect(
      await scalar(db, r'SELECT count(*) FROM rounds'),
      spins,
      reason: 'one round row per settled spin',
    );
    expect(
      await scalar(db, r"SELECT count(*) FROM ledger WHERE kind = 'topup'"),
      topups,
    );
    expect(topups, greaterThan(0), reason: 'the run reached the broke path');
  });

  dbTest('La Partage on zero: even-money bets return half, everything else '
      'is unaffected', (db) async {
    final api = makeApi(db, seeds: ScriptedSeeds([0]).call);
    final p = await newPlayer(api);
    final bets = [
      bet(_red, 100),
      bet(_black, 100),
      bet(even(BetKind.odd), 30),
      bet(even(BetKind.low), 10),
      bet(BetSpot.straight(0), 50),
      bet(BetSpot.straight(7), 50),
      bet(BetSpot.dozen(1), 100),
      bet(BetSpot.column(1), 100),
      bet(BetSpot.trio012(), 20),
    ];
    final req = await nextRequest(
      api,
      p.caller,
      clientSeed: scriptedClientSeed,
      bets: bets,
    );
    final res = await api.spin(p.caller, req);
    expect(res.pocket, 0);
    expect(verifyRound(req, res).ok, isTrue);

    final returned = {for (final o in res.outcomes) o.spot: o.returned};
    expect(returned[_red.id], 50);
    expect(returned[_black.id], 50);
    expect(returned[even(BetKind.odd).id], 15);
    expect(returned[even(BetKind.low).id], 5);
    expect(returned[BetSpot.straight(0).id], 50 * 36);
    expect(returned[BetSpot.straight(7).id], 0);
    expect(returned[BetSpot.dozen(1).id], 0, reason: 'dozens are unaffected');
    expect(returned[BetSpot.column(1).id], 0, reason: 'columns unaffected');
    expect(returned[BetSpot.trio012().id], 20 * 12);
    for (final o in res.outcomes) {
      expect(
        o.partage,
        BetSpot.fromId(o.spot).isEvenMoney,
        reason: '${o.spot} partage flag',
      );
    }

    final expected = settle(
      [for (final b in bets) Bet(BetSpot.fromId(b.spot), b.amount)],
      0,
      laPartage: true,
    );
    expect(res.totalReturned, expected.totalReturned);
    expect(res.totalStaked, expected.totalStaked);
    expect(res.net, expected.net);
    expect(await balanceOf(db, p.id), 10000 + expected.net);
    expect(
      await scalar(
        db,
        r"SELECT amount FROM ledger WHERE round_id = $1 AND kind = 'payout'",
        [req.roundId],
      ),
      expected.totalReturned,
    );
    expect(await ledgerSum(db, p.id), await balanceOf(db, p.id));
  });

  dbTest('La Partage off: zero takes even-money stakes whole', (db) async {
    final api = makeApi(db, seeds: ScriptedSeeds([0]).call);
    final p = await newPlayer(api);
    final res = await api.spin(
      p.caller,
      await nextRequest(
        api,
        p.caller,
        clientSeed: scriptedClientSeed,
        laPartage: false,
        bets: [bet(_red, 100), bet(BetSpot.dozen(2), 100)],
      ),
    );
    expect(res.pocket, 0);
    expect(res.totalReturned, 0);
    expect(res.outcomes.every((o) => !o.partage), isTrue);
    expect(res.balance, 9800);
    expect(await ledgerSum(db, p.id), 9800);
  });

  dbTest('La Partage never applies off zero', (db) async {
    final api = makeApi(db, seeds: ScriptedSeeds([2]).call);
    final p = await newPlayer(api);
    final res = await api.spin(
      p.caller,
      await nextRequest(
        api,
        p.caller,
        clientSeed: scriptedClientSeed,
        bets: [bet(_red, 100)],
      ),
    );
    expect(res.pocket, 2);
    expect(res.totalReturned, 0);
    expect(res.outcomes.single.partage, isFalse);
  });

  test('the engine halves odd stakes rounding down (the rule the server '
      'relies on)', () {
    final s = settle([Bet(_red, 15), Bet(_black, 1)], 0, laPartage: true);
    expect(s.outcomes[0].returned, 7);
    expect(s.outcomes[1].returned, 0);
  });
}
