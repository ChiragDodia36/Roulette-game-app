import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_protocol/roulette_protocol.dart';
import 'package:roulette_server/src/crypto/seed_vault.dart';
import 'package:roulette_server/src/crypto/tokens.dart';
import 'package:roulette_server/src/db/database.dart';
import 'package:roulette_server/src/game/game_api.dart';
import 'package:roulette_server/src/game/pg_game_api.dart';
import 'package:test/test.dart';

import '../support/test_db.dart';

PgGameApi _api(Database db) => PgGameApi(
  db: db,
  vault: SeedVault.fromBase64Key(
    'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=',
  ),
);

void main() {
  dbTest('parallel recovers at 9 tokens leave exactly 10', (db) async {
    final api = _api(db);
    final created = await api.createDevice();
    for (var i = 0; i < 8; i++) {
      await api.recover(created.recoveryPhrase);
    }
    await Future.wait([
      for (var i = 0; i < 5; i++) api.recover(created.recoveryPhrase),
    ]);
    final n = await db.withTx(
      (tx) => tx.execute('SELECT count(*) FROM device_tokens'),
    );
    expect(n.first[0], 10);
  });

  dbTest('session never pairs a commitment with another nonce', (db) async {
    final api = _api(db);
    final c = Caller((await api.createDevice()).device.deviceId);
    final commitmentAt = <int, String>{};
    final seen = <SessionResponse>[];
    var spinning = true;

    final reader = () async {
      while (spinning) {
        seen.add(await api.session(c));
      }
    }();

    for (var i = 0; i < 25; i++) {
      final s = await api.session(c);
      final res = await api.spin(
        c,
        RoundRequest(
          roundId: uuidV4().replaceRange(14, 15, '4').replaceRange(19, 20, 'a'),
          expectedCommitment: s.commitment,
          expectedNonce: s.nonce,
          clientSeed: s.clientSeed,
          rulesetId: Ruleset.standardId,
          laPartage: true,
          bets: [BetDto(spot: BetSpot.even(BetKind.red).id, amount: 10)],
          appVersion: '1.0.0+1',
        ),
      );
      commitmentAt[res.nonce] = res.commitment;
      commitmentAt[res.nonce + 1] = res.nextCommitment;
    }
    spinning = false;
    await reader;

    expect(seen, isNotEmpty);
    for (final s in seen) {
      expect(s.commitment, commitmentAt[s.nonce] ?? s.commitment);
      expect(s.lastResults.length, s.nonce < 20 ? s.nonce : 20);
    }
  });
}
