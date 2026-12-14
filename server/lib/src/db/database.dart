import 'dart:async';

import 'package:postgres/postgres.dart';

/// A lazily opened Postgres pool.
///
/// Connects on first use and closes the pool after [idleTimeout] with nothing
/// running, so a serverless database can suspend. Every connection gets a
/// statement timeout. The connection URL is never logged or included in
/// errors raised here.
class Database {
  /// Creates a database handle for [url] (`postgres://user:pw@host/db`,
  /// with `?sslmode=require` for Neon). Nothing connects yet.
  Database(
    this.url, {
    this.idleTimeout = const Duration(seconds: 60),
    this.statementTimeout = const Duration(seconds: 5),
  });

  /// The connection URL. Secret: never log it.
  final String url;

  /// How long the pool may sit unused before it is closed.
  final Duration idleTimeout;

  /// Per-statement server-side timeout.
  final Duration statementTimeout;

  Pool<void>? _pool;
  int _inFlight = 0;
  Timer? _idleTimer;

  /// Whether a pool is currently open.
  bool get isOpen => _pool != null;

  Pool<void> _open() => _pool ??= Pool.withEndpoints(
    [_endpoint(url)],
    settings: PoolSettings(
      maxConnectionCount: 10,
      sslMode: _sslMode(url),
      queryTimeout: statementTimeout + const Duration(seconds: 2),
      onOpen: (c) => c.execute(
        'SET statement_timeout = ${statementTimeout.inMilliseconds}',
      ),
    ),
  );

  Future<T> _use<T>(Future<T> Function(Pool<void>) fn) async {
    _idleTimer?.cancel();
    _inFlight++;
    try {
      return await fn(_open());
    } finally {
      if (--_inFlight == 0) {
        _idleTimer = Timer(idleTimeout, () {
          if (_inFlight == 0) unawaited(close());
        });
      }
    }
  }

  /// Runs [fn] in a READ COMMITTED transaction. Commits if it returns and
  /// rolls back if it throws.
  Future<T> withTx<T>(Future<T> Function(TxSession tx) fn) => _use(
    (pool) => pool.runTx(
      fn,
      settings: TransactionSettings(
        isolationLevel: IsolationLevel.readCommitted,
      ),
    ),
  );

  /// True when the database answers `SELECT 1`.
  Future<bool> ping() async {
    try {
      await _use((pool) => pool.execute('SELECT 1'));
      return true;
    } on Object {
      return false;
    }
  }

  /// Closes the pool now. A later call reopens it.
  Future<void> close() async {
    _idleTimer?.cancel();
    final pool = _pool;
    _pool = null;
    await pool?.close();
  }
}

Endpoint _endpoint(String url) {
  final u = Uri.parse(url);
  final info = u.userInfo.split(':');
  return Endpoint(
    host: u.host,
    port: u.hasPort ? u.port : 5432,
    database: u.path.length > 1 ? u.path.substring(1) : 'postgres',
    username: info.first.isEmpty ? null : Uri.decodeComponent(info.first),
    password: info.length > 1
        ? Uri.decodeComponent(info.sublist(1).join(':'))
        : null,
  );
}

// ponytail: no sslmode means plaintext (local dev); every hosted URL sets it.
SslMode _sslMode(String url) {
  final mode = Uri.parse(url).queryParameters['sslmode'];
  return switch (mode) {
    null || 'disable' => SslMode.disable,
    'verify-ca' || 'verify-full' => SslMode.verifyFull,
    _ => SslMode.require,
  };
}
