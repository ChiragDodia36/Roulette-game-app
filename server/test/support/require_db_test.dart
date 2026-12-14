import 'dart:io';

import 'package:test/test.dart';

void main() {
  // Guards the CI switch: with REQUIRE_TEST_DB=1 and no reachable database,
  // the db tests must fail rather than skip.
  test(
    'REQUIRE_TEST_DB=1 turns an unreachable database into a failure',
    () async {
      final r = await Process.run(
        Platform.resolvedExecutable,
        ['test', 'test/db/database_test.dart', '-n', 'ping is true'],
        environment: {
          'REQUIRE_TEST_DB': '1',
          'TEST_DATABASE_URL': 'postgres://u:p@127.0.0.1:1/x',
        },
      );
      expect(r.exitCode, isNot(0));
      expect('${r.stdout}', contains('REQUIRE_TEST_DB'));
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );
}
