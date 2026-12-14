import 'dart:io';
import 'dart:math';

import 'package:postgres/postgres.dart';
import 'package:roulette_server/src/db/database.dart';
import 'package:roulette_server/src/db/migrations.dart';
import 'package:test/test.dart';

const _defaultUrl =
    'postgres://postgres:tableside-local@127.0.0.1:55432/tableside_test';

String get _baseUrl => Platform.environment['TEST_DATABASE_URL'] ?? _defaultUrl;

/// True when an unreachable database must fail tests instead of skipping them
/// (`REQUIRE_TEST_DB=1`, set in CI).
bool get requireTestDb => Platform.environment['REQUIRE_TEST_DB'] == '1';

/// Runs [body] against a brand-new empty database, dropped afterwards.
/// Skips (rather than fails) when Postgres is unreachable.
/// With [migrated] the schema is applied first.
void dbTest(
  String name,
  Future<void> Function(Database db) body, {
  bool migrated = true,
  Duration idleTimeout = const Duration(seconds: 60),
  Duration statementTimeout = const Duration(seconds: 5),
}) {
  test(name, () async {
    final Connection admin;
    try {
      final u = Uri.parse(_baseUrl);
      admin = await Connection.open(
        Endpoint(
          host: u.host,
          port: u.hasPort ? u.port : 5432,
          database: 'postgres',
          username: Uri.decodeComponent(u.userInfo.split(':').first),
          password: Uri.decodeComponent(u.userInfo.split(':').last),
        ),
        settings: ConnectionSettings(
          sslMode: u.queryParameters['sslmode'] == 'require'
              ? SslMode.require
              : SslMode.disable,
        ),
      ).timeout(const Duration(seconds: 5));
    } on Object {
      if (requireTestDb) {
        fail('Postgres unreachable and REQUIRE_TEST_DB=1 (TEST_DATABASE_URL)');
      }
      markTestSkipped('Postgres unreachable (set TEST_DATABASE_URL)');
      return;
    }
    final dbName = 'ts_${Random().nextInt(1 << 32).toRadixString(16)}';
    await admin.execute('CREATE DATABASE $dbName');
    final db = Database(
      Uri.parse(_baseUrl).replace(path: '/$dbName').toString(),
      idleTimeout: idleTimeout,
      statementTimeout: statementTimeout,
    );
    try {
      if (migrated) await migrate(db);
      await body(db);
    } finally {
      await db.close();
      await admin.execute('DROP DATABASE $dbName WITH (FORCE)');
      await admin.close();
    }
  });
}
