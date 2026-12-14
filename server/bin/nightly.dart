import 'dart:io';

import 'package:roulette_server/src/db/database.dart';
import 'package:roulette_server/src/jobs/jobs.dart';

/// Runs nightly jobs: `dart run server/bin/nightly.dart [all|<job>...]`.
/// Reads `DATABASE_URL`. Prints counts only. Exits 1 when a job fails,
/// 2 on bad usage or a missing URL.
Future<void> main(List<String> args) async {
  final url = Platform.environment['DATABASE_URL'];
  final names = args.isEmpty || args.contains('all')
      ? jobs.keys.toList()
      : args;
  final unknown = names.where((n) => !jobs.containsKey(n));
  if (url == null || url.isEmpty || unknown.isNotEmpty) {
    stderr.writeln(
      url == null || url.isEmpty
          ? 'DATABASE_URL is not set.'
          : 'Unknown job: ${unknown.join(', ')}. Known: ${jobs.keys.join(', ')}',
    );
    exit(2);
  }
  // One pool for the whole run keeps Neon awake as briefly as possible.
  final db = Database(url, statementTimeout: const Duration(seconds: 60));
  var failed = false;
  try {
    for (final name in names) {
      try {
        final r = await jobs[name]!(db);
        print(r.line);
        failed |= !r.ok;
      } on Object catch (e) {
        // Only the type: messages could carry connection details.
        print('$name: ERROR ${e.runtimeType}');
        failed = true;
      }
    }
  } finally {
    await db.close();
  }
  exit(failed ? 1 : 0);
}
