import 'package:roulette_server/src/db/database.dart';
import 'package:roulette_server/src/jobs/jobs.dart';
import 'package:test/test.dart';

import '../support/test_db.dart';

const _acct = '00000000-0000-4000-8000-000000000001';

/// Inserts an account (balance = its grant) and returns nothing.
Future<void> _account(Database db, String id, {String seen = 'now()'}) =>
    db.withTx((tx) async {
      await tx.execute(
        "INSERT INTO accounts (id, recovery_hash, balance, "
        "last_seen_at) VALUES ('$id', "
        "decode(md5('r$id'), 'hex'), 1000000, $seen)",
      );
      await tx.execute(
        "INSERT INTO ledger (account_id, kind, amount) "
        "VALUES ('$id', 'grant', 1000000)",
      );
    });

/// Inserts [count] rounds for [id], each staking 100 and paying 0, with
/// pockets from [pocket] (a SQL expression over `i`) and age [age].
/// Keeps balance consistent with the ledger.
Future<void> _rounds(
  Database db,
  String id,
  int count, {
  String pocket = '0',
  String age = '0 days',
  int firstNonce = 1,
}) => db.withTx((tx) async {
  await tx.execute(
    "INSERT INTO seeds (id, account_id, commitment, seed_ct, seed_iv, "
    "revealed_seed, consumed_round_id) "
    "SELECT md5('s$id' || i)::uuid, '$id', repeat('a', 64), '\\x00', '\\x00', "
    "repeat('b', 64), md5('r$id' || i)::uuid "
    "FROM generate_series($firstNonce, ${firstNonce + count - 1}) i",
  );
  await tx.execute(
    "INSERT INTO rounds (id, account_id, ruleset_id, seed_id, client_seed, "
    "nonce, pocket, stake, payout, net, created_at, response_json) "
    "SELECT md5('r$id' || i)::uuid, '$id', (SELECT id FROM rulesets LIMIT 1), md5('s$id' || i)::uuid, "
    "'c', i, $pocket, 100, 0, -100, now() - interval '$age', '{}'::jsonb "
    "FROM generate_series($firstNonce, ${firstNonce + count - 1}) i",
  );
  await tx.execute(
    "INSERT INTO ledger (account_id, round_id, kind, amount, created_at) "
    "SELECT account_id, id, 'stake', -100, created_at FROM rounds "
    "WHERE account_id = '$id' AND nonce BETWEEN $firstNonce AND "
    "${firstNonce + count - 1}",
  );
  await tx.execute(
    "INSERT INTO ledger (account_id, round_id, kind, amount, created_at) "
    "SELECT account_id, id, 'payout', 0, created_at FROM rounds "
    "WHERE account_id = '$id' AND nonce BETWEEN $firstNonce AND "
    "${firstNonce + count - 1}",
  );
  await tx.execute(
    'UPDATE accounts SET balance = balance - ${100 * count} WHERE id = \'$id\'',
  );
});

Future<int> _count(Database db, String sql) async =>
    (await db.withTx((tx) => tx.execute(sql))).first[0] as int;

void main() {
  test('chiSquareSf matches known values', () {
    expect(chiSquareSf(0, 36), closeTo(1, 1e-12));
    expect(chiSquareSf(35.34, 36), closeTo(0.5, 0.01)); // median ~ df - 0.67
    expect(chiSquareSf(58.62, 36), closeTo(0.01, 0.001));
    expect(chiSquareSf(1e5, 36), 0);
  });

  dbTest('retention clears old responses and folds then deletes old rounds', (
    db,
  ) async {
    await _account(db, _acct);
    await _rounds(db, _acct, 2, age: '5 days');
    await _rounds(db, _acct, 2, age: '40 days', firstNonce: 3);
    await _rounds(db, _acct, 3, age: '200 days', firstNonce: 5);
    final r = await retention(db);
    expect(r.counts, {'responsesCleared': 5, 'roundsDeleted': 3});
    expect(await _count(db, 'SELECT count(*) FROM rounds'), 4);
    expect(
      await _count(
        db,
        'SELECT count(*) FROM rounds WHERE response_json IS NULL',
      ),
      2,
    );
    expect(await _count(db, 'SELECT count(*) FROM seeds'), 4);
    final l = await ledgerCheck(db);
    expect(l.ok, isTrue, reason: l.line);
  });

  dbTest('two concurrent retention runs fold old rounds once', (db) async {
    await _account(db, _acct);
    await _rounds(db, _acct, 20, age: '200 days');
    await _rounds(db, _acct, 5, age: '5 days', firstNonce: 21);
    await Future.wait([retention(db), retention(db), retention(db)]);
    expect(await _count(db, 'SELECT count(*) FROM rounds'), 5);
    final l = await ledgerCheck(db);
    expect(l.ok, isTrue, reason: l.line);
  });

  dbTest('dormant cleanup deletes only accounts unseen for 90 days', (
    db,
  ) async {
    await _account(db, _acct);
    await _account(
      db,
      '00000000-0000-4000-8000-000000000002',
      seen: "now() - interval '91 days'",
    );
    await _account(
      db,
      '00000000-0000-4000-8000-000000000003',
      seen: "now() - interval '89 days'",
    );
    final r = await dormantCleanup(db);
    expect(r.counts['accountsDeleted'], 1);
    expect(await _count(db, 'SELECT count(*) FROM accounts'), 2);
    expect(await _count(db, 'SELECT count(*) FROM ledger'), 2);
  });

  dbTest('fairness skips under 370 rounds', (db) async {
    await _account(db, _acct);
    await _rounds(db, _acct, 369);
    final r = await fairness(db);
    expect(r.skipped, isTrue);
    expect(r.ok, isTrue);
  });

  dbTest('fairness passes uniform and fails a stuck wheel', (db) async {
    await _account(db, _acct);
    await _rounds(db, _acct, 740, pocket: 'i % 37');
    final ok = await fairness(db);
    expect(ok.ok, isTrue, reason: ok.line);
    expect(ok.skipped, isFalse);
    await _rounds(db, _acct, 400, firstNonce: 741);
    final bad = await fairness(db);
    expect(bad.ok, isFalse, reason: bad.line);
  });

  dbTest('fairness ignores rounds older than 24 hours', (db) async {
    await _account(db, _acct);
    await _rounds(db, _acct, 500, age: '3 days');
    expect((await fairness(db)).skipped, isTrue);
  });

  dbTest('ledger check passes a consistent database', (db) async {
    await _account(db, _acct);
    await _rounds(db, _acct, 3);
    final r = await ledgerCheck(db);
    expect(r.ok, isTrue, reason: r.line);
    expect(r.counts['rounds'], 3);
  });

  dbTest('ledger check reports balance and missing payout rows', (db) async {
    await _account(db, _acct);
    await _rounds(db, _acct, 2);
    await db.withTx((tx) async {
      await tx.execute("UPDATE accounts SET balance = balance + 1");
      await tx.execute(
        "DELETE FROM ledger WHERE kind = 'payout' AND round_id = "
        "(SELECT id FROM rounds ORDER BY nonce LIMIT 1)",
      );
    });
    final r = await ledgerCheck(db);
    expect(r.ok, isFalse);
    expect(r.counts['balanceMismatches'], 1);
    expect(r.counts['roundLedgerMismatches'], 1);
    expect(r.accountIds, [_acct]);
  });
}
