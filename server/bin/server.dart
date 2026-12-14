import 'dart:io';

import 'package:roulette_server/src/config.dart';
import 'package:roulette_server/src/crypto/seed_vault.dart';
import 'package:roulette_server/src/db/database.dart';
import 'package:roulette_server/src/db/migrations.dart';
import 'package:roulette_server/src/game/game_api.dart';
import 'package:roulette_server/src/game/pg_game_api.dart';
import 'package:roulette_server/src/http/app.dart';
import 'package:roulette_server/src/http/middleware.dart';
import 'package:roulette_server/src/log.dart';
import 'package:shelf/shelf_io.dart' as io;

/// Builds the database-backed [GameApi]. A later task assigns this.
typedef GameApiFactory = Future<GameApi> Function(Config config, Log log);

Future<void> Function() _closeDb = () async {};

/// Opens the database, applies migrations and builds the Postgres game.
/// Throws if the seed key is missing or invalid, or the database is
/// unreachable, so the server fails closed.
Future<GameApi> _postgres(Config config, Log log) async {
  final vault = SeedVault.fromBase64Key(config.seedKey);
  final db = Database(config.databaseUrl!);
  _closeDb = db.close;
  await migrate(db);
  return PgGameApi(db: db, vault: vault);
}

/// The factory `main` uses; tests may replace it.
GameApiFactory? gameApiFactory = _postgres;

Future<void> main() async {
  final log = Log();
  final Config config;
  try {
    config = Config.fromEnv(Platform.environment);
  } on FormatException catch (e) {
    log.fatal('Bad configuration: ${e.message}');
    exit(2);
  }
  if (config.databaseUrl == null) {
    log.fatal(
      'DATABASE_URL is not set. Set it to a Postgres connection string.',
    );
    exit(1);
  }
  final factory = gameApiFactory;
  if (factory == null) {
    log.fatal('No database-backed GameApi is wired in yet.');
    exit(1);
  }
  final GameApi api;
  try {
    api = await factory(config, log);
  } on Object catch (e) {
    // Only the type: messages could carry connection details.
    log.fatal(
      'Startup failed (${e.runtimeType}). Check SEED_KEY and DATABASE_URL.',
    );
    exit(1);
  }
  final server = await io.serve(
    buildHandler(api, config, log: Log(level: config.logLevel)),
    InternetAddress.anyIPv4,
    config.port,
  );
  log.info('listening on ${server.port}');
  var stopping = false;
  void onSignal(ProcessSignal _) {
    if (stopping) return;
    stopping = true;
    log.info('shutting down');
    gracefulShutdown(stopAccepting: server.close, closeDb: _closeDb).then((
      drained,
    ) {
      if (!drained) log.info('shutdown timed out with requests in flight');
      exit(0);
    });
  }

  ProcessSignal.sigterm.watch().listen(onSignal);
  ProcessSignal.sigint.watch().listen(onSignal);
}
