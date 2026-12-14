import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_protocol/roulette_protocol.dart';
import 'package:roulette_server/src/crypto/seed_vault.dart';
import 'package:roulette_server/src/crypto/tokens.dart';
import 'package:roulette_server/src/db/database.dart';
import 'package:roulette_server/src/game/game_api.dart';
import 'package:roulette_server/src/game/pg_game_api.dart';
import 'package:test/test.dart';

import '../support/test_db.dart';

final _red = BetSpot.even(BetKind.red).id;
final _black = BetSpot.even(BetKind.black).id;

PgGameApi _api(Database db) => PgGameApi(
  db: db,
  vault: SeedVault.fromBase64Key(
    'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=',
  ),
);

Future<RoundRequest> _request(
  GameApi api,
  Caller c, {
  List<BetDto>? bets,
  String? id,
}) async {
  final s = await api.session(c);
  return RoundRequest(
    roundId: id ?? uuidV4().replaceRange(14, 15, '4').replaceRange(19, 20, 'a'),
    expectedCommitment: s.commitment,
    expectedNonce: s.nonce,
    clientSeed: s.clientSeed,
    rulesetId: Ruleset.standardId,
    laPartage: true,
    bets: bets ?? [BetDto(spot: _red, amount: 100)],
    appVersion: '1.0.0+1',
  );
}

void main() {
  dbTest('device, session, spin, replay, ack, history, stats', (db) async {
    final api = _api(db);
    final created = await api.createDevice();
    final c = (await api.authenticate(created.device.token))!;
    expect(c.accountId, created.device.deviceId);
    expect(await api.authenticate('x' * 43), isNull);

    final s0 = await api.session(c);
    expect(s0.balance, 10000);
    expect(s0.nonce, 0);
    expect(s0.unacked, isNull);
    expect(s0.lastResults, isEmpty);

    final req = await _request(api, c);
    final res = await api.spin(c, req);
    expect(verifyRound(req, res).ok, isTrue);
    expect(res.balance, 10000 + res.net);

    expect(await api.spin(c, req), res);

    final s1 = await api.session(c);
    expect(s1.nonce, 1);
    expect(s1.commitment, res.nextCommitment);
    expect(s1.unacked, res);
    expect(s1.lastResults, [res.pocket]);

    await api.ack(c, req.roundId);
    expect((await api.session(c)).unacked, isNull);

    final req2 = await _request(api, c);
    final res2 = await api.spin(c, req2);
    expect(verifyRound(req2, res2).ok, isTrue);
    final h = await api.history(c, limit: 1);
    expect(h.rounds, [res2]);
    final h2 = await api.history(c, before: h.nextCursor, limit: 1);
    expect(h2.rounds, [res]);
    expect(h2.nextCursor, isNull);

    final st = await api.stats(c);
    expect(st.rounds, 2);
    expect(st.totalStaked, 200);
    expect(st.pocketCounts.reduce((a, b) => a + b), 2);
  });

  dbTest('refusals: stale, changed body, foreign id, balance', (db) async {
    final api = _api(db);
    final a = Caller((await api.createDevice()).device.deviceId);
    final b = Caller((await api.createDevice()).device.deviceId);
    final req = await _request(api, a);
    await api.spin(a, req);
    final other = await _request(
      api,
      a,
      id: req.roundId,
      bets: [BetDto(spot: _black, amount: 100)],
    );
    for (final (who, r) in [(a, other), (b, req)]) {
      await expectLater(
        api.spin(who, r),
        throwsA(
          isA<ApiFailure>().having(
            (e) => e.code,
            'code',
            ApiErrorCode.staleCommitment,
          ),
        ),
      );
    }
    final big = await _request(
      api,
      b,
      bets: [BetDto(spot: _red, amount: 10000)],
    );
    await db.withTx(
      (tx) => tx.execute('UPDATE accounts SET balance = 50 WHERE true'),
    );
    await expectLater(
      api.spin(b, big),
      throwsA(
        isA<ApiFailure>()
            .having((e) => e.code, 'code', ApiErrorCode.insufficientBalance)
            .having((e) => e.details, 'details', {'available': 50}),
      ),
    );
  });

  dbTest('topup, recover and delete', (db) async {
    final api = _api(db);
    final created = await api.createDevice();
    final c = Caller(created.device.deviceId);
    await expectLater(
      api.topup(c, TopupRequest(topupId: uuidV4())),
      throwsA(isA<ApiFailure>()),
    );
    await db.withTx(
      (tx) => tx.execute('UPDATE accounts SET balance = 4 WHERE true'),
    );
    final id = uuidV4().replaceRange(14, 15, '4').replaceRange(19, 20, 'a');
    final t = await api.topup(c, TopupRequest(topupId: id));
    expect(t.granted, 9996);
    expect(t.balance, 10000);
    expect(await api.topup(c, TopupRequest(topupId: id)), t);

    final back = await api.recover(created.recoveryPhrase);
    expect(back.deviceId, c.accountId);
    expect(await api.authenticate(created.device.token), isNotNull);
    expect(await api.authenticate(back.token), isNotNull);

    await api.deleteMe(c);
    expect(await api.authenticate(back.token), isNull);
  });
}
