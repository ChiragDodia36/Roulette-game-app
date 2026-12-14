import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:roulette_server/src/db/database.dart';

import '../support/test_db.dart';

void main() {
  dbTest('ping is true and pool opens lazily', migrated: false, (db) async {
    expect(db.isOpen, isFalse);
    expect(await db.ping(), isTrue);
    expect(db.isOpen, isTrue);
  });

  test('ping is false when the server is unreachable', () async {
    final db = Database('postgres://u:p@127.0.0.1:1/x');
    expect(await db.ping(), isFalse);
    await db.close();
  });

  dbTest('withTx commits on return', migrated: false, (db) async {
    await db.withTx((tx) => tx.execute('CREATE TABLE t (x int)'));
    await db.withTx((tx) => tx.execute('INSERT INTO t VALUES (1)'));
    final r = await db.withTx((tx) => tx.execute('SELECT count(*) FROM t'));
    expect(r.first[0], 1);
  });

  dbTest('withTx rolls back on throw', migrated: false, (db) async {
    await db.withTx((tx) => tx.execute('CREATE TABLE t (x int)'));
    await expectLater(
      db.withTx((tx) async {
        await tx.execute('INSERT INTO t VALUES (1)');
        throw StateError('boom');
      }),
      throwsStateError,
    );
    final r = await db.withTx((tx) => tx.execute('SELECT count(*) FROM t'));
    expect(r.first[0], 0);
  });

  dbTest('withTx runs at READ COMMITTED', migrated: false, (db) async {
    final r = await db.withTx((tx) => tx.execute('SHOW transaction_isolation'));
    expect(r.first[0], 'read committed');
  });

  dbTest(
    'statement timeout cancels slow statements',
    migrated: false,
    statementTimeout: const Duration(milliseconds: 300),
    (db) async {
      await expectLater(
        db.withTx((tx) => tx.execute('SELECT pg_sleep(3)')),
        throwsA(isA<ServerException>().having((e) => e.code, 'code', '57014')),
      );
    },
  );

  dbTest(
    'idle pool closes and reopens on demand',
    migrated: false,
    idleTimeout: const Duration(milliseconds: 200),
    (db) async {
      expect(await db.ping(), isTrue);
      expect(db.isOpen, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(db.isOpen, isFalse);
      expect(await db.ping(), isTrue);
      expect(db.isOpen, isTrue);
    },
  );
}
