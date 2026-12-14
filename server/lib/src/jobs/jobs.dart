import 'dart:math';

import '../db/database.dart';

/// Outcome of one nightly job. [counts] holds numbers only, never row data
/// beyond account ids, so it is safe to print and to put in an issue.
final class JobResult {
  /// Creates a result.
  const JobResult(
    this.name, {
    required this.ok,
    this.skipped = false,
    this.counts = const {},
    this.accountIds = const [],
  });

  /// Job name as accepted by `bin/nightly.dart`.
  final String name;

  /// False when the job found a problem and the run must exit non-zero.
  final bool ok;

  /// True when there was too little data to judge.
  final bool skipped;

  /// Named counts (rows changed, rounds checked, mismatches).
  final Map<String, num> counts;

  /// Offending account ids (ledger mismatches), capped at 20.
  final List<String> accountIds;

  /// One printable line.
  String get line =>
      '$name: ${skipped ? 'skipped' : (ok ? 'ok' : 'FAILED')} $counts'
      '${accountIds.isEmpty ? '' : ' accounts=$accountIds'}';
}

/// A nightly job. Runs on [db] and never prints or returns secrets.
typedef Job = Future<JobResult> Function(Database db);

/// Every job by name, in run order. Cleanup runs first so the checks see the
/// post-cleanup data.
final Map<String, Job> jobs = {
  'retention': retention,
  'dormant': dormantCleanup,
  'fairness': fairness,
  'ledger': ledgerCheck,
};

// Arbitrary constant key for the retention lock.
const int _retentionLockKey = 7461737;

/// Nulls `response_json` on rounds older than 30 days and deletes rounds
/// older than 180 days (with their seeds, bets and ledger rows).
///
/// Per-account stats are not kept separately: after this job the rounds table
/// itself covers 180 days. To keep `SUM(ledger) = balance`, each account's old
/// stake and payout rows are first folded into one `grant` row with no round.
Future<JobResult> retention(Database db) => db.withTx((tx) async {
  // Overlapping runs queue here, so old rounds are folded exactly once.
  await tx.execute('SELECT pg_advisory_xact_lock($_retentionLockKey)');
  final nulled = await tx.execute(
    "UPDATE rounds SET response_json = NULL "
    "WHERE response_json IS NOT NULL "
    "AND created_at < now() - interval '30 days'",
  );
  await tx.execute(
    "INSERT INTO ledger (account_id, kind, amount) "
    "SELECT l.account_id, 'grant', SUM(l.amount) "
    "FROM ledger l JOIN rounds r ON r.id = l.round_id "
    "WHERE r.created_at < now() - interval '180 days' "
    "GROUP BY l.account_id",
  );
  // Deleting a seed cascades to its round, bets and round ledger rows.
  final deleted = await tx.execute(
    "WITH d AS (DELETE FROM rounds "
    "WHERE created_at < now() - interval '180 days' RETURNING seed_id) "
    "DELETE FROM seeds WHERE id IN (SELECT seed_id FROM d)",
  );
  return JobResult(
    'retention',
    ok: true,
    counts: {
      'responsesCleared': nulled.affectedRows,
      'roundsDeleted': deleted.affectedRows,
    },
  );
});

/// Deletes accounts not seen for 90 days; everything they own cascades.
Future<JobResult> dormantCleanup(Database db) => db.withTx((tx) async {
  final r = await tx.execute(
    "DELETE FROM accounts WHERE last_seen_at < now() - interval '90 days'",
  );
  return JobResult(
    'dormant',
    ok: true,
    counts: {'accountsDeleted': r.affectedRows},
  );
});

/// Fewest rounds worth testing: 10 expected per pocket.
const int fairnessMinRounds = 370;

/// Alert threshold for the fairness job.
const double fairnessAlpha = 0.001;

/// Chi-square test of the last 24 hours of pockets against uniform over 37.
/// Skipped under [fairnessMinRounds]; fails at p < [fairnessAlpha].
Future<JobResult> fairness(Database db) async {
  final rows = await db.withTx(
    (tx) => tx.execute(
      "SELECT pocket, count(*) FROM rounds "
      "WHERE created_at > now() - interval '24 hours' GROUP BY pocket",
    ),
  );
  final counts = List<int>.filled(37, 0);
  for (final r in rows) {
    counts[r[0] as int] = r[1] as int;
  }
  final n = counts.fold(0, (a, b) => a + b);
  if (n < fairnessMinRounds) {
    return JobResult(
      'fairness',
      ok: true,
      skipped: true,
      counts: {'rounds': n},
    );
  }
  final e = n / 37;
  final stat = counts.fold(0.0, (s, o) => s + (o - e) * (o - e) / e);
  final p = chiSquareSf(stat, 36);
  return JobResult(
    'fairness',
    ok: p >= fairnessAlpha,
    counts: {'rounds': n, 'chiSquare': stat, 'p': p},
  );
}

/// Survival function P(X >= [x]) of a chi-square with an even [df].
/// For even df it is exactly `e^-x/2 * sum_{i<df/2} (x/2)^i / i!`.
double chiSquareSf(double x, int df) {
  assert(df > 0 && df.isEven);
  final h = x / 2;
  var term = 1.0, sum = 1.0;
  for (var i = 1; i < df ~/ 2; i++) {
    term *= h / i;
    sum += term;
  }
  return min(1.0, exp(-h) * sum);
}

/// Checks that each account's ledger sums to its balance and that every round
/// has exactly one stake row and one payout row.
Future<JobResult> ledgerCheck(Database db) => db.withTx((tx) async {
  final bad = await tx.execute(
    "SELECT a.id::text FROM accounts a "
    "WHERE a.balance <> COALESCE("
    "(SELECT SUM(amount) FROM ledger WHERE account_id = a.id), 0) "
    "ORDER BY a.id",
  );
  final badRounds = await tx.execute(
    "SELECT count(*) FROM rounds r WHERE "
    "(SELECT count(*) FROM ledger WHERE round_id = r.id AND kind = 'stake') <> 1 "
    "OR (SELECT count(*) FROM ledger WHERE round_id = r.id AND kind = 'payout') <> 1",
  );
  final rounds = await tx.execute('SELECT count(*) FROM rounds');
  final mismatchedRounds = badRounds.first[0] as int;
  return JobResult(
    'ledger',
    ok: bad.isEmpty && mismatchedRounds == 0,
    counts: {
      'rounds': rounds.first[0] as int,
      'balanceMismatches': bad.length,
      'roundLedgerMismatches': mismatchedRounds,
    },
    accountIds: [for (final r in bad.take(20)) r[0] as String],
  );
});
