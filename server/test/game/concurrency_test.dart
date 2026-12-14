import 'dart:async';

import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_protocol/roulette_protocol.dart';
import 'package:roulette_server/src/game/game_api.dart';
import 'package:test/test.dart';

import '../support/pg_harness.dart';
import '../support/test_db.dart';

final _red = even(BetKind.red);
final _black = even(BetKind.black);

/// Completes with the value or the error, never throws.
Future<Object> outcome<T extends Object>(Future<T> f) =>
    f.then<Object>((v) => v, onError: (Object e) => e);

void main() {
  group('concurrent duplicates', () {
    dbTest('20 concurrent sends of one roundId settle once with identical '
        'responses', (db) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      final req = await nextRequest(api, p.caller);
      final results = await Future.wait([
        for (var i = 0; i < 20; i++) outcome(api.spin(p.caller, req)),
      ]);
      expect(
        results.every((r) => r is RoundResponse),
        isTrue,
        reason: 'every duplicate gets the stored response, got $results',
      );
      final responses = results.cast<RoundResponse>();
      expect({for (final r in responses) wire(r)}, hasLength(1));
      expect(verifyRound(req, responses.first).ok, isTrue);

      expect(
        await scalar(db, r'SELECT count(*) FROM rounds WHERE account_id = $1', [
          p.id,
        ]),
        1,
      );
      expect(
        await scalar(
          db,
          r"SELECT count(*) FROM ledger WHERE account_id = $1 "
          r"AND kind IN ('stake', 'payout')",
          [p.id],
        ),
        2,
      );
      expect(await balanceOf(db, p.id), 10000 + responses.first.net);
      expect(await nonceOf(db, p.id), 1);
      expect(await ledgerSum(db, p.id), await balanceOf(db, p.id));
    });

    dbTest('20 concurrent sends, half with a changed body: the originals '
        'agree, the changed ones are 409, one settlement', (db) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      final req = await nextRequest(api, p.caller);
      final changed = RoundRequest(
        roundId: req.roundId,
        expectedCommitment: req.expectedCommitment,
        expectedNonce: req.expectedNonce,
        clientSeed: req.clientSeed,
        rulesetId: req.rulesetId,
        laPartage: req.laPartage,
        bets: [bet(_black, 100)],
        appVersion: req.appVersion,
      );
      final results = await Future.wait([
        for (var i = 0; i < 20; i++)
          outcome(api.spin(p.caller, i.isEven ? req : changed)),
      ]);
      // Whichever body wins the account lock settles; the other body then
      // sees a different request hash and is refused.
      final ok = results.whereType<RoundResponse>().toList();
      final refused = results.whereType<ApiFailure>().toList();
      expect(ok.length + refused.length, 20, reason: '$results');
      expect({for (final r in ok) wire(r)}, hasLength(1));
      expect(
        refused.every((f) => f.code == ApiErrorCode.staleCommitment),
        isTrue,
      );
      expect(
        await scalar(db, r'SELECT count(*) FROM rounds WHERE account_id = $1', [
          p.id,
        ]),
        1,
      );
      expect(await nonceOf(db, p.id), 1);
      expect(await ledgerSum(db, p.id), await balanceOf(db, p.id));
    });

    dbTest('10 concurrent top-ups with different ids grant exactly once', (
      db,
    ) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      await fund(db, p.id, 3);
      final results = await Future.wait([
        for (var i = 0; i < 10; i++)
          outcome(api.topup(p.caller, TopupRequest(topupId: newRoundId()))),
      ]);
      expect(
        results.whereType<TopupResponse>(),
        hasLength(1),
        reason: '$results',
      );
      expect(
        results.whereType<ApiFailure>().every(
          (f) => f.code == ApiErrorCode.topupNotEligible,
        ),
        isTrue,
      );
      expect(await balanceOf(db, p.id), 10000);
      expect(
        await scalar(
          db,
          r"SELECT count(*) FROM ledger WHERE account_id = $1 "
          r"AND kind = 'topup'",
          [p.id],
        ),
        1,
      );
      expect(await ledgerSum(db, p.id), 10000);
    });

    dbTest('10 concurrent top-ups with the same id return one answer', (
      db,
    ) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      await fund(db, p.id, 3);
      final id = newRoundId();
      final results = await Future.wait([
        for (var i = 0; i < 10; i++)
          outcome(api.topup(p.caller, TopupRequest(topupId: id))),
      ]);
      expect(
        results.every((r) => r is TopupResponse),
        isTrue,
        reason: '$results',
      );
      expect(results.toSet(), hasLength(1));
      expect(await balanceOf(db, p.id), 10000);
      expect(await ledgerSum(db, p.id), 10000);
    });
  });

  group('one account, many rounds', () {
    dbTest('50 parallel spins with different roundIds on one commitment: one '
        'settles, 49 are stale_commitment', (db) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      final session = await api.session(p.caller);
      final requests = [
        for (var i = 0; i < 50; i++)
          RoundRequest(
            roundId: newRoundId(),
            expectedCommitment: session.commitment,
            expectedNonce: session.nonce,
            clientSeed: session.clientSeed,
            rulesetId: Ruleset.standardId,
            laPartage: true,
            bets: [bet(_red, 100)],
            appVersion: '1.0.0+1',
          ),
      ];
      final results = await Future.wait([
        for (final r in requests) outcome(api.spin(p.caller, r)),
      ]);
      final settled = <(RoundRequest, RoundResponse)>[
        for (var i = 0; i < 50; i++)
          if (results[i] is RoundResponse)
            (requests[i], results[i] as RoundResponse),
      ];
      final refused = results.whereType<ApiFailure>().toList();
      expect(settled, hasLength(1), reason: '$results');
      expect(refused, hasLength(49));
      expect(
        refused.every(
          (f) => f.code == ApiErrorCode.staleCommitment && f.status == 409,
        ),
        isTrue,
      );
      expect(
        results.where((r) => r is! RoundResponse && r is! ApiFailure),
        isEmpty,
        reason: 'no raw database error may escape',
      );
      final (req, res) = settled.single;
      expect(verifyRound(req, res).ok, isTrue);
      expect(await balanceOf(db, p.id), 10000 + res.net);
      expect(await nonceOf(db, p.id), 1);
      expect(
        await scalar(db, r'SELECT count(*) FROM rounds WHERE account_id = $1', [
          p.id,
        ]),
        1,
      );
      expect(await ledgerSum(db, p.id), await balanceOf(db, p.id));
      expect((await api.session(p.caller)).commitment, res.nextCommitment);
    });

    dbTest('sequential spins re-reading the session use nonces 0,1,2... with '
        'no gaps and a commitment chain', (db) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      String? previousNext;
      for (var i = 0; i < 25; i++) {
        final req = await nextRequest(
          api,
          p.caller,
          bets: [bet(BetSpot.straight(i % 37), 10)],
        );
        expect(req.expectedNonce, i);
        if (previousNext != null) {
          expect(req.expectedCommitment, previousNext);
        }
        final res = await api.spin(p.caller, req);
        expect(res.nonce, i);
        expect(verifyRound(req, res).ok, isTrue);
        previousNext = res.nextCommitment;
      }
      final nonces = (await sql(
        db,
        r'SELECT nonce FROM rounds WHERE account_id = $1 ORDER BY nonce',
        [p.id],
      )).map((r) => r[0]).toList();
      expect(nonces, [for (var i = 0; i < 25; i++) i]);
      expect(await nonceOf(db, p.id), 25);
    });
  });

  group('separate accounts', () {
    dbTest('a spin on one account is not blocked by a held lock on another', (
      db,
    ) async {
      final api = makeApi(db);
      final a = await newPlayer(api);
      final b = await newPlayer(api);
      final reqA = await nextRequest(api, a.caller);
      final reqB = await nextRequest(api, b.caller);

      final locked = Completer<void>();
      final release = Completer<void>();
      final holder = db.withTx((tx) async {
        await tx.execute(
          r'SELECT 1 FROM accounts WHERE id = $1 FOR UPDATE',
          parameters: [a.id],
        );
        locked.complete();
        await release.future;
      });
      await locked.future;

      var aDone = false;
      final aSpin = api.spin(a.caller, reqA).whenComplete(() => aDone = true);
      try {
        final resB = await api
            .spin(b.caller, reqB)
            .timeout(
              const Duration(seconds: 4),
              onTimeout: () => fail('account B was blocked by account A'),
            );
        expect(resB.nonce, 0);
        expect(aDone, isFalse, reason: 'A really is waiting on its row lock');
      } finally {
        if (!release.isCompleted) release.complete();
      }
      await holder;
      final resA = await aSpin;
      expect(resA.nonce, 0);
      expect(verifyRound(reqA, resA).ok, isTrue);
    });

    dbTest('two accounts spinning in parallel each keep their own nonce '
        'sequence', (db) async {
      final api = makeApi(db);
      final a = await newPlayer(api);
      final b = await newPlayer(api);
      Future<void> run(Player p) async {
        for (var i = 0; i < 15; i++) {
          final req = await nextRequest(api, p.caller, bets: [bet(_red, 10)]);
          final res = await api.spin(p.caller, req);
          expect(res.nonce, i);
          expect(verifyRound(req, res).ok, isTrue);
        }
      }

      await Future.wait([run(a), run(b)]);
      for (final p in [a, b]) {
        expect(await nonceOf(db, p.id), 15);
        expect(await ledgerSum(db, p.id), await balanceOf(db, p.id));
      }
    });
  });
}
