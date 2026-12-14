import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart';
import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_protocol/roulette_protocol.dart';
import 'package:roulette_server/src/crypto/seed_vault.dart';
import 'package:roulette_server/src/game/game_api.dart';
import 'package:test/test.dart';

import '../support/pg_harness.dart';
import '../support/test_db.dart';

final _red = even(BetKind.red);
final _hex64 = RegExp(r'[0-9a-f]{64}');

String _flip(String hex) =>
    (hex.startsWith('0') ? '1' : '0') + hex.substring(1);

/// Chi-square critical value for 36 degrees of freedom at alpha = 0.001.
const double _chi36At001 = 67.985;

void main() {
  group(
    'F1 the commitment exists before the client seed and never changes',
    () {
      dbTest('the commitment is fixed at account creation and survives reads '
          'and client-seed changes', (db) async {
        final api = makeApi(db);
        final p = await newPlayer(api);
        final c0 = (await api.session(p.caller)).commitment;
        expect(c0, matches(r'^[0-9a-f]{64}$'));
        expect((await api.session(p.caller)).commitment, c0);
        for (final phrase in ['lucky one', 'lucky two', 'x']) {
          await api.setClientSeed(
            p.caller,
            ClientSeedRequest(clientSeed: phrase),
          );
          expect(
            (await api.session(p.caller)).commitment,
            c0,
            reason: 'choosing a client seed must not re-roll the server seed',
          );
        }
        expect(sha256Hex(await openSeedHex(db, p.id)), c0);

        final req = await nextRequest(api, p.caller, clientSeed: 'lucky two');
        final res = await api.spin(p.caller, req);
        expect(res.commitment, c0);
        expect(
          await scalar(
            db,
            r'SELECT count(*) FROM seeds s JOIN rounds r ON r.seed_id = s.id '
            r'WHERE r.id = $1 AND s.created_at <= r.created_at',
            [req.roundId],
          ),
          1,
          reason: 'the seed row predates the round that used it',
        );
      });
    },
  );

  group('F2 and F9 stale commitment or nonce is rejected', () {
    dbTest('a wrong commitment is stale_commitment and settles nothing', (
      db,
    ) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      final snap = await snapshot(db, p.id);
      final s = await api.session(p.caller);
      for (final bad in [_flip(s.commitment), 'a' * 64, sha256Hex('00' * 32)]) {
        await expectLater(
          api.spin(p.caller, await nextRequest(api, p.caller, commitment: bad)),
          throwsA(failsWith(ApiErrorCode.staleCommitment, status: 409)),
        );
      }
      expect(await snapshot(db, p.id), snap);
    });

    dbTest('the previous commitment is stale after a spin', (db) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      final req1 = await nextRequest(api, p.caller);
      final res1 = await api.spin(p.caller, req1);
      final snap = await snapshot(db, p.id);
      await expectLater(
        api.spin(
          p.caller,
          await nextRequest(
            api,
            p.caller,
            commitment: req1.expectedCommitment,
            nonce: 1,
          ),
        ),
        throwsA(failsWith(ApiErrorCode.staleCommitment, status: 409)),
      );
      expect(await snapshot(db, p.id), snap);
      expect((await api.session(p.caller)).commitment, res1.nextCommitment);
    });

    dbTest('a wrong expectedNonce is stale_commitment even with the right '
        'commitment (F9)', (db) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      await api.spin(p.caller, await nextRequest(api, p.caller));
      final snap = await snapshot(db, p.id);
      for (final nonce in [0, 2, 3, 1000, -1]) {
        await expectLater(
          api.spin(p.caller, await nextRequest(api, p.caller, nonce: nonce)),
          throwsA(failsWith(ApiErrorCode.staleCommitment, status: 409)),
          reason: 'expectedNonce $nonce while the live nonce is 1',
        );
      }
      expect(await snapshot(db, p.id), snap);
      await api.spin(p.caller, await nextRequest(api, p.caller));
      expect(await nonceOf(db, p.id), 2);
    });
  });

  group('F3 the seed is revealed after settlement, only to its device', () {
    dbTest('no response before the spin contains the open seed; after it, '
        'only the owner sees it', (db) async {
      final api = makeApi(db);
      final a = await newPlayer(api);
      final b = await newPlayer(api);
      final open = await openSeedHex(db, a.id);

      String dump(Object? o) => jsonEncode(o);
      final s = await api.session(a.caller);
      expect(dump(s.toJson()), isNot(contains(open)));
      expect(
        dump((await api.history(a.caller)).toJson()),
        isNot(contains(open)),
      );
      expect(dump((await api.stats(a.caller)).toJson()), isNot(contains(open)));

      final req = await nextRequest(api, a.caller);
      final res = await api.spin(a.caller, req);
      expect(res.revealedServerSeed, open);
      expect(
        dump((await api.history(a.caller)).toJson()),
        contains(res.revealedServerSeed),
      );

      for (final o in [
        (await api.session(b.caller)).toJson(),
        (await api.history(b.caller)).toJson(),
        (await api.stats(b.caller)).toJson(),
      ]) {
        final text = dump(o);
        expect(text, isNot(contains(res.revealedServerSeed)));
        expect(text, isNot(contains(res.nextCommitment)));
      }
      await api.ack(b.caller, req.roundId);
      expect(
        (await api.session(a.caller)).unacked,
        isNotNull,
        reason: "another device cannot acknowledge this device's round",
      );
    });
  });

  group('F4 nonce goes up by exactly 1 per settled round', () {
    dbTest('responses carry nonce 0..n-1 and the database enforces '
        'UNIQUE(account_id, nonce)', (db) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      for (var i = 0; i < 6; i++) {
        final res = await api.spin(p.caller, await nextRequest(api, p.caller));
        expect(res.nonce, i);
        expect(await nonceOf(db, p.id), i + 1);
      }
      await expectLater(
        sql(db, r'UPDATE rounds SET nonce = 0 WHERE nonce = 1'),
        throwsA(isA<UniqueViolationException>()),
      );
    });

    dbTest('a refused request does not consume a nonce', (db) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      await expectLater(
        api.spin(
          p.caller,
          await nextRequest(api, p.caller, bets: [bet(_red, 15)]),
        ),
        throwsA(isA<ApiFailure>()),
      );
      final res = await api.spin(p.caller, await nextRequest(api, p.caller));
      expect(res.nonce, 0);
    });
  });

  group('settlement proof', () {
    dbTest('every response verifies, hashes to its commitment and chains to '
        'the next one', (db) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      final rng = Random(7);
      final spots = BetSpot.allSpots();
      String? previousNext;
      final requests = <String, RoundRequest>{};
      for (var i = 0; i < 40; i++) {
        final bets = {
          for (var k = 0; k < 1 + rng.nextInt(6); k++)
            spots[rng.nextInt(spots.length)].id: 10 * (1 + rng.nextInt(5)),
        };
        final req = await nextRequest(
          api,
          p.caller,
          laPartage: rng.nextBool(),
          clientSeed: 'seed-${rng.nextInt(1000)}',
          bets: [
            for (final e in bets.entries) BetDto(spot: e.key, amount: e.value),
          ],
        );
        final res = await api.spin(p.caller, req);
        requests[req.roundId] = req;
        expect(verifyRound(req, res).ok, isTrue, reason: 'round $i');
        expect(sha256Hex(res.revealedServerSeed), res.commitment);
        expect(res.nextCommitment, isNot(res.commitment));
        expect(res.nextCommitment, matches(r'^[0-9a-f]{64}$'));
        if (previousNext != null) expect(res.commitment, previousNext);
        previousNext = res.nextCommitment;
        expect(res.balance, await balanceOf(db, p.id));
      }
      final h = await api.history(p.caller, limit: 40);
      expect(h.rounds, hasLength(40));
      for (final r in h.rounds) {
        expect(
          verifyRound(requests[r.roundId]!, r).ok,
          isTrue,
          reason: 'history entry ${r.roundId} must still verify',
        );
      }
    });

    dbTest('the next commitment is not revealed in the response', (db) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      final res = await api.spin(p.caller, await nextRequest(api, p.caller));
      final nextSeed = await openSeedHex(db, p.id);
      expect(sha256Hex(nextSeed), res.nextCommitment);
      expect(jsonEncode(res.toJson()), isNot(contains(nextSeed)));
      final hexes = _hex64
          .allMatches(jsonEncode(res.toJson()))
          .map((m) => m[0])
          .toSet();
      expect(hexes, {
        res.commitment,
        res.revealedServerSeed,
        res.nextCommitment,
      });
    });
  });

  group('seed custody', () {
    dbTest('an unrevealed seed is stored as ciphertext only, nowhere in '
        'plaintext', (db) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      await api.spin(p.caller, await nextRequest(api, p.caller));
      await api.spin(p.caller, await nextRequest(api, p.caller));
      final open = await openSeedHex(db, p.id);

      final row = (await sql(
        db,
        r'SELECT seed_ct, seed_iv, revealed_seed, commitment FROM seeds '
        r'WHERE account_id = $1 AND consumed_round_id IS NULL',
        [p.id],
      )).single;
      final ct = row[0]! as List<int>;
      final iv = row[1]! as List<int>;
      expect(ct, hasLength(48), reason: '32 sealed bytes plus a 16-byte tag');
      expect(iv, hasLength(12));
      expect(row[2], isNull, reason: 'revealed_seed stays null until settled');
      final ctHex = ct.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      expect(ctHex, isNot(open));
      expect(ctHex.contains(open), isFalse);

      for (final table in [
        'seeds',
        'rounds',
        'accounts',
        'ledger',
        'round_bets',
        'audit_events',
      ]) {
        expect(
          await scalar(
            db,
            'SELECT count(*) FROM $table t WHERE t::text ILIKE \$1',
            ['%$open%'],
          ),
          0,
          reason: 'the open seed must not appear in $table',
        );
      }
      final unrevealed64Hex = await scalar(
        db,
        r'SELECT count(*) FROM seeds WHERE consumed_round_id IS NULL '
        r"AND revealed_seed IS NOT NULL",
      );
      expect(unrevealed64Hex, 0);
    });

    dbTest('two accounts never share a seed and the same seed is never '
        'reused', (db) async {
      final api = makeApi(db);
      final a = await newPlayer(api);
      final b = await newPlayer(api);
      for (final p in [a, b]) {
        for (var i = 0; i < 5; i++) {
          await api.spin(p.caller, await nextRequest(api, p.caller));
        }
      }
      final distinct = await scalar(
        db,
        r'SELECT count(DISTINCT commitment) FROM seeds',
      );
      final total = await scalar(db, r'SELECT count(*) FROM seeds');
      expect(distinct, total);
      expect(total, 2 * 6);
    });

    test('F8 the seed vault fails closed without a key', () {
      for (final key in [null, '', '   ', 'AAAA', 'not base64!!']) {
        expect(
          () => SeedVault.fromBase64Key(key),
          throwsStateError,
          reason: 'key: $key',
        );
      }
    });
  });

  group('F7 the ruleset id is stored per round', () {
    dbTest('every round row carries its ruleset id and a retired ruleset is '
        'refused', (db) async {
      final api = makeApi(db);
      final p = await newPlayer(api);
      for (var i = 0; i < 3; i++) {
        final res = await api.spin(p.caller, await nextRequest(api, p.caller));
        expect(res.rulesetId, Ruleset.standardId);
      }
      expect(
        await scalar(
          db,
          r'SELECT count(*) FROM rounds WHERE account_id = $1 '
          r'AND ruleset_id = $2',
          [p.id, Ruleset.standardId],
        ),
        3,
      );
      await sql(
        db,
        r"UPDATE rulesets SET active = false WHERE id = 'eu-std-1'",
      );
      final snap = await snapshot(db, p.id);
      await expectLater(
        api.spin(p.caller, await nextRequest(api, p.caller)),
        throwsA(failsWith(ApiErrorCode.rulesetChanged, status: 409)),
      );
      expect(await snapshot(db, p.id), snap);
    });
  });

  group(
    'statistical uniformity of server spins',
    () {
      dbTest('3,700 server spins are uniform over 37 pockets (chi-square, '
          'alpha = 0.001)', (db) async {
        final api = makeApi(db);
        const players = 20;
        const perPlayer = 185;
        final counts = List.filled(37, 0);
        final accounts = [
          for (var i = 0; i < players; i++) await newPlayer(api),
        ];

        Future<void> run(Player p) async {
          for (var i = 0; i < perPlayer; i++) {
            final req = await nextRequest(
              api,
              p.caller,
              bets: [bet(BetSpot.straight(i % 37), 10)],
            );
            final res = await api.spin(p.caller, req);
            counts[res.pocket]++;
          }
        }

        await Future.wait(accounts.map(run));

        const n = players * perPlayer;
        expect(counts.reduce((a, b) => a + b), n);
        const expected = n / 37;
        final chi = counts
            .map((o) => (o - expected) * (o - expected) / expected)
            .reduce((a, b) => a + b);
        printOnFailure('chi-square $chi over $counts');
        expect(
          chi,
          lessThan(_chi36At001),
          reason: 'chi-square $chi >= $_chi36At001 (df 36, alpha 0.001)',
        );
        expect(
          await scalar(db, r'SELECT count(*) FROM rounds'),
          n,
          reason: 'every spin is stored',
        );
      });
    },
    timeout: const Timeout(Duration(minutes: 6)),
    tags: ['statistical'],
  );
}
