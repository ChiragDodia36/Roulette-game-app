@Tags(['slow'])
library;

import 'package:roulette_engine/roulette_engine.dart';
import 'package:test/test.dart';

void main() {
  test('SPEC fair RNG: 1,000,000 spins are uniform over 37 pockets '
      '(chi-square < 67.99, 36 df, p = 0.001)', () {
    final seed = List<int>.generate(32, (i) => i * 7 % 256);
    const n = 1000000;
    final counts = List<int>.filled(37, 0);
    for (var nonce = 0; nonce < n; nonce++) {
      counts[FairRng.pocket(
        serverSeed: seed,
        clientSeed: 'uniformity',
        nonce: nonce,
      )]++;
    }
    final expected = n / 37;
    var chi = 0.0;
    for (final c in counts) {
      chi += (c - expected) * (c - expected) / expected;
    }
    // ignore: avoid_print
    print('chi-square = $chi (36 df, critical 67.99)');
    expect(counts.every((c) => c > 0), isTrue, reason: 'empty bucket');
    expect(chi, lessThan(67.99));
  }, timeout: const Timeout(Duration(minutes: 5)));
}
