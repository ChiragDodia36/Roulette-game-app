import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_server/src/db/database.dart';
import 'package:roulette_server/src/db/migrations.dart';
import 'package:test/test.dart';

import '../support/test_db.dart';

const _a = '00000000-0000-4000-8000-00000000000a';
const _s1 = '00000000-0000-4000-8000-0000000000a1';
const _s2 = '00000000-0000-4000-8000-0000000000a2';
const _r1 = '00000000-0000-4000-8000-0000000000b1';
const _r2 = '00000000-0000-4000-8000-0000000000b2';

Matcher _pgCode(String code) =>
    throwsA(isA<ServerException>().having((e) => e.code, 'code', code));

const _unique = '23505';
const _check = '23514';

Future<void> _sql(Database db, String sql) =>
    db.withTx((tx) => tx.execute(sql, queryMode: QueryMode.simple));

Future<void> _account(Database db, {String id = _a, int balance = 10000}) =>
    _sql(
      db,
      "INSERT INTO accounts (id, recovery_hash, balance) VALUES "
      "('$id', decode(md5('r$id'), 'hex'), $balance)",
    );

Future<void> _seed(Database db, String id, {String? consumedBy}) => _sql(
  db,
  "INSERT INTO seeds (id, account_id, commitment, seed_ct, seed_iv, "
  "revealed_seed, consumed_round_id) VALUES ('$id', '$_a', repeat('a', 64), "
  "'\\x00', '\\x00', ${consumedBy == null ? 'NULL' : "repeat('b', 64)"}, "
  "${consumedBy == null ? 'NULL' : "'$consumedBy'"})",
);

Future<void> _round(
  Database db,
  String id,
  String seed,
  int nonce, {
  int pocket = 7,
}) => _sql(
  db,
  "INSERT INTO rounds (id, account_id, ruleset_id, seed_id, client_seed, "
  "nonce, pocket, stake, payout, net) VALUES ('$id', '$_a', 'eu-std-1', "
  "'$seed', 'c', $nonce, $pocket, 10, 0, -10)",
);

Future<int> _count(Database db, String table) async {
  final r = await db.withTx((tx) => tx.execute('SELECT count(*) FROM $table'));
  return r.first[0]! as int;
}

void main() {
  dbTest(
    'applies on an empty database and seeds the ruleset',
    migrated: false,
    (db) async {
      await migrate(db);
      expect(await _count(db, 'schema_migrations'), migrations.length);
      final r = await db.withTx(
        (tx) => tx.execute("SELECT json FROM rulesets WHERE id = 'eu-std-1'"),
      );
      expect(r.single[0], jsonDecode(jsonEncode(Ruleset.standard.toJson())));
    },
  );

  dbTest('re-running is a no-op', migrated: false, (db) async {
    await migrate(db);
    await migrate(db);
    expect(await _count(db, 'schema_migrations'), migrations.length);
    expect(await _count(db, 'rulesets'), 1);
  });

  dbTest('concurrent migrate calls do not conflict', migrated: false, (
    db,
  ) async {
    await Future.wait([for (var i = 0; i < 4; i++) migrate(db)]);
    expect(await _count(db, 'schema_migrations'), migrations.length);
    expect(await _count(db, 'rulesets'), 1);
  });

  dbTest('negative balance is rejected', (db) async {
    await expectLater(_account(db, balance: -1), _pgCode(_check));
  });

  dbTest('balance above 1e12 is rejected', (db) async {
    await _account(db, balance: 1000000000000);
    await expectLater(
      _account(
        db,
        id: '00000000-0000-4000-8000-00000000000b',
        balance: 1000000000001,
      ),
      _pgCode(_check),
    );
  });

  dbTest('pocket outside 0..36 is rejected', (db) async {
    await _account(db);
    await _seed(db, _s1, consumedBy: _r1);
    await _seed(db, _s2, consumedBy: _r2);
    await expectLater(_round(db, _r1, _s1, 0, pocket: 37), _pgCode(_check));
    await expectLater(_round(db, _r1, _s1, 0, pocket: -1), _pgCode(_check));
    await _round(db, _r1, _s1, 0, pocket: 36);
    await _round(db, _r2, _s2, 1, pocket: 0);
  });

  dbTest('duplicate nonce per account is rejected', (db) async {
    await _account(db);
    await _seed(db, _s1, consumedBy: _r1);
    await _seed(db, _s2, consumedBy: _r2);
    await _round(db, _r1, _s1, 0);
    await expectLater(_round(db, _r2, _s2, 0), _pgCode(_unique));
  });

  dbTest('two unconsumed seeds for one account are rejected', (db) async {
    await _account(db);
    await _seed(db, _s1);
    await expectLater(_seed(db, _s2), _pgCode(_unique));
  });

  dbTest('duplicate ledger (round, kind) is rejected', (db) async {
    await _account(db);
    await _seed(db, _s1, consumedBy: _r1);
    await _round(db, _r1, _s1, 0);
    String ledger(String kind) =>
        "INSERT INTO ledger (account_id, round_id, kind, amount) "
        "VALUES ('$_a', '$_r1', '$kind', 5)";
    await _sql(db, ledger('stake'));
    await _sql(db, ledger('payout'));
    await expectLater(_sql(db, ledger('stake')), _pgCode(_unique));
  });

  dbTest('deleting an account cascades everywhere', (db) async {
    await _account(db);
    await _seed(db, _s1, consumedBy: _r1);
    await _round(db, _r1, _s1, 0);
    await _sql(
      db,
      "INSERT INTO round_bets (round_id, spot, amount, returned) "
      "VALUES ('$_r1', 'straight:7', 10, 0);"
      "INSERT INTO topups (account_id, amount) VALUES ('$_a', 100);"
      "INSERT INTO ledger (account_id, round_id, kind, amount) "
      "VALUES ('$_a', '$_r1', 'stake', -10);"
      "INSERT INTO ledger (account_id, topup_id, kind, amount) "
      "SELECT '$_a', id, 'topup', 100 FROM topups",
    );
    await _sql(db, "DELETE FROM accounts WHERE id = '$_a'");
    for (final t in ['seeds', 'rounds', 'round_bets', 'topups', 'ledger']) {
      expect(await _count(db, t), 0, reason: t);
    }
  });
}
