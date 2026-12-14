import 'package:shelf/shelf.dart';

import '../config.dart';
import '../game/game_api.dart';
import '../log.dart';
import 'handlers.dart';
import 'middleware.dart';
import 'rate_limiter.dart';

/// The whole HTTP application: router plus middleware. [now] drives rate
/// limits and request timing, so tests can pass a fake clock.
Handler buildHandler(
  GameApi api,
  Config config, {
  Log? log,
  DateTime Function()? now,
}) {
  final clock = now ?? DateTime.now;
  final logger = log ?? Log(level: config.logLevel);
  final limits = RateLimits(clock);
  return withMiddleware(
    Handlers(api, config, limits).router.call,
    config,
    logger,
    limits,
    now: clock,
  );
}
