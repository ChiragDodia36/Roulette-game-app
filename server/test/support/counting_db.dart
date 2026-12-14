import 'package:postgres/postgres.dart' show TxSession;
import 'package:roulette_server/src/db/database.dart';

/// A [Database] that counts every query round trip (transactions and pings),
/// so a test can prove a route never touches Postgres.
final class CountingDb extends Database {
  /// Opens lazily like [Database]; nothing connects until the first query.
  CountingDb(super.url);

  /// Transactions and pings started so far.
  int queries = 0;

  @override
  Future<T> withTx<T>(Future<T> Function(TxSession tx) fn) {
    queries++;
    return super.withTx(fn);
  }

  @override
  Future<bool> ping() {
    queries++;
    return super.ping();
  }
}
