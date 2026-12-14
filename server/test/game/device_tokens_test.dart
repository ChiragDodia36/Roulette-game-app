import 'package:postgres/postgres.dart';
import 'package:roulette_server/src/crypto/seed_vault.dart';
import 'package:roulette_server/src/crypto/tokens.dart';
import 'package:roulette_server/src/db/database.dart';
import 'package:roulette_server/src/db/migrations.dart';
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
  dbTest('recover adds a token; old and new both work; delete kills both', (
    db,
  ) async {
    final api = _api(db);
    final created = await api.createDevice();
    final back = await api.recover(created.recoveryPhrase);
    expect(back.token, isNot(created.device.token));
    final a = await api.authenticate(created.device.token);
    final b = await api.authenticate(back.token);
    expect(a?.accountId, created.device.deviceId);
    expect(b?.accountId, created.device.deviceId);

    await api.deleteMe(a!);
    expect(await api.authenticate(created.device.token), isNull);
    expect(await api.authenticate(back.token), isNull);
  });

  dbTest('an account keeps at most 10 tokens, dropping the least recent', (
    db,
  ) async {
    var t = DateTime.utc(2026, 12, 14, 8);
    final api = PgGameApi(
      db: db,
      vault: SeedVault.fromBase64Key(
        'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=',
      ),
      now: () => t = t.add(const Duration(minutes: 1)),
    );
    final created = await api.createDevice();
    final tokens = [created.device.token];
    for (var i = 0; i < 10; i++) {
      tokens.add((await api.recover(created.recoveryPhrase)).token);
    }
    expect(await api.authenticate(tokens.first), isNull);
    for (final tok in tokens.skip(1)) {
      expect(await api.authenticate(tok), isNotNull);
    }
    final n = await db.withTx(
      (tx) => tx.execute('SELECT count(*) FROM device_tokens'),
    );
    expect(n.first[0], 10);
  });

  dbTest(
    'migration 3 keeps existing accounts authenticating',
    migrated: false,
    (db) async {
      await db.withTx((tx) async {
        await tx.execute(
          'CREATE TABLE schema_migrations (version int PRIMARY KEY, '
          'applied_at timestamptz NOT NULL DEFAULT now())',
        );
        for (final m in migrations.where((m) => m.version < 3)) {
          await tx.execute(m.sql, queryMode: QueryMode.simple);
          await tx.execute(
            'INSERT INTO schema_migrations (version) '
            'VALUES (${m.version})',
          );
        }
      });
      final token = newToken();
      final id = uuidV4();
      await db.withTx(
        (tx) => tx.execute(
          Sql.named(
            'INSERT INTO accounts (id, token_hash, recovery_hash) '
            'VALUES (@id, @t, @r)',
          ),
          parameters: {
            'id': id,
            't': hashToken(token),
            'r': hashPhrase(newRecoveryPhrase()),
          },
        ),
      );
      await migrate(db);
      expect((await _api(db).authenticate(token))?.accountId, id);
    },
  );
}
