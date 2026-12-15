import 'dart:math';

class _Bucket {
  _Bucket(this.tokens, this.at);
  final double tokens;
  final DateTime at;
}

/// In-memory token buckets keyed by string (account id or IP). One instance
/// per limit. [now] is injectable so tests control time.
final class TokenBucketLimiter {
  /// A bucket of [capacity] tokens that gains one token every [refillEvery].
  TokenBucketLimiter({
    required this.capacity,
    required this.refillEvery,
    required this.now,
  });

  /// Burst size.
  final int capacity;

  /// Time to earn one token back.
  final Duration refillEvery;

  /// Clock.
  final DateTime Function() now;

  final Map<String, _Bucket> _buckets = {};

  double _tokensAt(_Bucket b, DateTime t) => min(
    capacity.toDouble(),
    b.tokens + t.difference(b.at).inMicroseconds / refillEvery.inMicroseconds,
  );

  /// Takes one token for [key]. Returns null when allowed, otherwise how long
  /// to wait before a token is available.
  Duration? take(String key) {
    final t = now();
    final b = _buckets[key];
    final tokens = b == null ? capacity.toDouble() : _tokensAt(b, t);
    if (tokens >= 1) {
      _buckets[key] = _Bucket(tokens - 1, t);
      // ponytail: linear prune past 10k keys; add an LRU if traffic grows.
      if (_buckets.length > 10000) {
        _buckets.removeWhere((_, v) => _tokensAt(v, t) >= capacity);
      }
      return null;
    }
    _buckets[key] = _Bucket(tokens, t);
    return Duration(
      microseconds: ((1 - tokens) * refillEvery.inMicroseconds).ceil(),
    );
  }
}

/// The four limits from the design, sharing one clock.
final class RateLimits {
  /// Creates the limits using [now].
  RateLimits(DateTime Function() now)
    : round = TokenBucketLimiter(
        capacity: 3,
        refillEvery: const Duration(milliseconds: 1500),
        now: now,
      ),
      account = TokenBucketLimiter(
        capacity: 60,
        refillEvery: const Duration(seconds: 1),
        now: now,
      ),
      ip = TokenBucketLimiter(
        capacity: 300,
        refillEvery: const Duration(milliseconds: 200),
        now: now,
      ),
      deviceCreate = TokenBucketLimiter(
        capacity: 30,
        refillEvery: const Duration(minutes: 2),
        now: now,
      );

  /// Rounds per account: 1 per 1.5 s, burst 3.
  final TokenBucketLimiter round;

  /// Requests per account: 60 per minute.
  final TokenBucketLimiter account;

  /// Requests per IP: 300 per minute.
  final TokenBucketLimiter ip;

  /// Device creations per IP: burst 30, then 1 per 2 minutes. Mobile
  /// carriers and offices share one IP across many players, so 5 an hour
  /// would lock real people out on a busy day.
  final TokenBucketLimiter deviceCreate;
}
