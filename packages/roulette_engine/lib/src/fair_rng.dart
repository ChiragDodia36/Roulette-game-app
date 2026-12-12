import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Returns 32 fresh seed bytes (each 0..255).
typedef SeedSource = List<int> Function();

/// Provably fair pocket selection: HMAC-SHA256 with rejection sampling.
abstract final class FairRng {
  /// A [SeedSource] backed by one `Random.secure()`; every call returns 32 new bytes.
  static SeedSource secureSource() {
    final random = Random.secure();
    return () => List<int>.generate(32, (_) => random.nextInt(256));
  }

  /// Lowercase hex SHA-256 of the raw [serverSeed] bytes.
  static String commitment(List<int> serverSeed) =>
      sha256.convert(serverSeed).toString();

  /// First digest byte `b < 222` (222 = 37 * 6) mapped to `b % 37`, or -1 if
  /// every byte is rejected (probability about 1e-28). Exposed so the retry
  /// path can be tested.
  static int pocketFromDigest(List<int> digest) {
    for (final b in digest) {
      if (b < 222) return b % 37;
    }
    return -1;
  }

  /// The winning pocket (0..36) for the given seeds and [nonce].
  ///
  /// Uses HMAC-SHA256(key: [serverSeed], message: `"$clientSeed:$nonce"`); if
  /// all 32 bytes are rejected, retries with `":1"`, `":2"`, ... appended.
  /// Throws [ArgumentError] if [nonce] is negative.
  static int pocket({
    required List<int> serverSeed,
    required String clientSeed,
    required int nonce,
  }) {
    if (nonce < 0) throw ArgumentError.value(nonce, 'nonce', 'must be >= 0');
    final hmac = Hmac(sha256, serverSeed);
    for (var attempt = 0; ; attempt++) {
      final message = attempt == 0
          ? '$clientSeed:$nonce'
          : '$clientSeed:$nonce:$attempt';
      final p = pocketFromDigest(hmac.convert(utf8.encode(message)).bytes);
      if (p >= 0) return p;
    }
  }

  /// Recomputes the proof for a revealed seed. Never throws: the inputs are
  /// user-typed, so empty or malformed seed hex, or a negative [nonce], yields
  /// `hashMatches` false and `recomputedPocket` -1.
  static VerifyResult verify({
    required String serverSeedHex,
    required String commitmentHex,
    required String clientSeed,
    required int nonce,
    required int claimedPocket,
  }) {
    final seed = _decodeHex(serverSeedHex);
    if (seed == null || nonce < 0) {
      return const VerifyResult(
        hashMatches: false,
        recomputedPocket: -1,
        pocketMatches: false,
      );
    }
    final recomputed = pocket(
      serverSeed: seed,
      clientSeed: clientSeed,
      nonce: nonce,
    );
    return VerifyResult(
      hashMatches: commitment(seed) == commitmentHex.toLowerCase(),
      recomputedPocket: recomputed,
      pocketMatches: recomputed == claimedPocket,
    );
  }

  static List<int>? _decodeHex(String hex) {
    if (hex.isEmpty ||
        hex.length.isOdd ||
        !RegExp(r'^[0-9a-fA-F]*$').hasMatch(hex)) {
      return null;
    }
    return [
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ];
  }
}

/// Result of recomputing a round's hash commitment and pocket.
final class VerifyResult {
  /// Creates a verification result.
  const VerifyResult({
    required this.hashMatches,
    required this.recomputedPocket,
    required this.pocketMatches,
  });

  /// Whether SHA-256 of the revealed server seed equals the commitment.
  final bool hashMatches;

  /// The pocket recomputed from the seeds, or -1 if the seed hex was malformed.
  final int recomputedPocket;

  /// Whether [recomputedPocket] equals the claimed pocket.
  final bool pocketMatches;

  /// True when both checks pass.
  bool get ok => hashMatches && pocketMatches;
}
