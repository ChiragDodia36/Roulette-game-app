import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:roulette_engine/src/fair_rng.dart';
import 'package:test/test.dart';

/// Independent reference of the spec algorithm: HMAC-SHA256(seed,
/// "$client:$nonce"), first byte < 222 -> byte % 37, else next byte; if all
/// 32 are rejected retry with "$client:$nonce:1", ":2", ...
int refPocket(List<int> seed, String client, int nonce) {
  for (var retry = 0; ; retry++) {
    final msg = retry == 0 ? '$client:$nonce' : '$client:$nonce:$retry';
    final digest = Hmac(sha256, seed).convert(utf8.encode(msg)).bytes;
    for (final b in digest) {
      if (b < 222) return b % 37;
    }
  }
}

String hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  final seedZero = List<int>.filled(32, 0);
  final seedAsc = List<int>.generate(32, (i) => i);
  final seedDesc = List<int>.generate(32, (i) => 255 - i);

  group('determinism', () {
    test('same seed, client seed and nonce give the same pocket', () {
      for (var n = 0; n < 50; n++) {
        expect(
          FairRng.pocket(serverSeed: seedAsc, clientSeed: 'abc', nonce: n),
          FairRng.pocket(serverSeed: seedAsc, clientSeed: 'abc', nonce: n),
        );
      }
    });

    test('changing the nonce changes the outcome across a range', () {
      final pockets = {
        for (var n = 0; n < 100; n++)
          FairRng.pocket(serverSeed: seedAsc, clientSeed: 'abc', nonce: n),
      };
      expect(pockets.length, greaterThan(1));
    });

    test('changing the client seed changes the outcome across a range', () {
      final pockets = {
        for (var i = 0; i < 100; i++)
          FairRng.pocket(serverSeed: seedAsc, clientSeed: 'c$i', nonce: 0),
      };
      expect(pockets.length, greaterThan(1));
    });

    test('changing the server seed changes the outcome across a range', () {
      final pockets = {
        for (var i = 0; i < 100; i++)
          FairRng.pocket(
            serverSeed: List<int>.filled(32, i),
            clientSeed: 'abc',
            nonce: 0,
          ),
      };
      expect(pockets.length, greaterThan(1));
    });
  });

  group('pocket range', () {
    test('pocket is always within 0..36', () {
      for (var i = 0; i < 2000; i++) {
        final p = FairRng.pocket(
          serverSeed: List<int>.generate(32, (j) => (i * 7 + j) & 0xff),
          clientSeed: 'seed$i',
          nonce: i,
        );
        expect(p, inInclusiveRange(0, 36));
      }
    });

    test('pocket matches the independent reference over many inputs', () {
      for (var i = 0; i < 500; i++) {
        final seed = List<int>.generate(32, (j) => (i + j * 13) & 0xff);
        expect(
          FairRng.pocket(serverSeed: seed, clientSeed: 'x$i', nonce: i),
          refPocket(seed, 'x$i', i),
        );
      }
    });
  });

  group('commitment', () {
    test('is 64 lowercase hex characters', () {
      expect(FairRng.commitment(seedAsc), matches(RegExp(r'^[0-9a-f]{64}$')));
    });

    test('equals SHA-256 of the seed bytes', () {
      for (final s in [seedZero, seedAsc, seedDesc]) {
        expect(FairRng.commitment(s), hex(sha256.convert(s).bytes));
      }
    });

    test('known SHA-256 of 32 zero bytes', () {
      expect(
        FairRng.commitment(seedZero),
        '66687aadf862bd776c8fc18b8e9f8e20089714856ee233b3902a591d0d5f2925',
      );
    });
  });

  group('pinned vectors', () {
    // Literal pockets were produced once by the reference above; pinned so a
    // future change to both reference and implementation is still caught.
    final vectors = <(List<int>, String, int, int)>[
      (seedZero, 'abc', 0, 33),
      (seedAsc, 'client', 1, 27),
      (seedDesc, '', 42, 22),
    ];
    for (final (seed, client, nonce, expected) in vectors) {
      test('client "$client" nonce $nonce lands on $expected', () {
        expect(refPocket(seed, client, nonce), expected);
        expect(
          FairRng.pocket(serverSeed: seed, clientSeed: client, nonce: nonce),
          expected,
        );
      });
    }
  });

  group('pocketFromDigest rejection sampling', () {
    List<int> digest(int first, [int rest = 255]) => [
      first,
      ...List<int>.filled(31, rest),
    ];

    test('all 32 bytes >= 222 is rejected with -1', () {
      expect(FairRng.pocketFromDigest(List<int>.filled(32, 222)), -1);
      expect(FairRng.pocketFromDigest(List<int>.filled(32, 255)), -1);
    });

    test('a rejected first byte falls through to the next byte', () {
      // 222 rejected, 221 accepted: 221 % 37 == 36.
      expect(FairRng.pocketFromDigest([222, 221, ...List.filled(30, 0)]), 36);
    });

    test('byte 0 maps to pocket 0', () {
      expect(FairRng.pocketFromDigest(digest(0)), 0);
    });

    test('byte 221 (largest accepted) maps to pocket 36', () {
      expect(FairRng.pocketFromDigest(digest(221)), 36);
    });

    test('byte 37 wraps to pocket 0', () {
      expect(FairRng.pocketFromDigest(digest(37)), 0);
    });

    test('every accepted byte value maps to byte % 37 (uniform: 6 each)', () {
      final counts = List<int>.filled(37, 0);
      for (var b = 0; b < 222; b++) {
        final p = FairRng.pocketFromDigest(digest(b));
        expect(p, b % 37);
        counts[p]++;
      }
      expect(counts.every((c) => c == 6), isTrue);
    });

    // The counter-retry path (all 32 bytes rejected, then ":1", ":2", ...)
    // cannot be hit with a real digest in practice (probability ~ 1e-6 per
    // 32 bytes at 222/256 ... effectively (34/256)^32). The -1 contract of
    // pocketFromDigest above is what pocket() relies on to retry.
  });

  group('verify', () {
    final serverHex = hex(seedAsc);
    final commit = FairRng.commitment(seedAsc);
    final pocket = FairRng.pocket(
      serverSeed: seedAsc,
      clientSeed: 'abc',
      nonce: 7,
    );

    VerifyResult run({String? seed, String? commitment, int? claimed}) =>
        FairRng.verify(
          serverSeedHex: seed ?? serverHex,
          commitmentHex: commitment ?? commit,
          clientSeed: 'abc',
          nonce: 7,
          claimedPocket: claimed ?? pocket,
        );

    test('correct inputs verify ok', () {
      final r = run();
      expect(r.hashMatches, isTrue);
      expect(r.pocketMatches, isTrue);
      expect(r.recomputedPocket, pocket);
      expect(r.ok, isTrue);
    });

    test('a different server seed fails the hash check', () {
      final r = run(seed: hex(seedDesc));
      expect(r.hashMatches, isFalse);
      expect(r.ok, isFalse);
    });

    test('a wrong commitment fails the hash check', () {
      final r = run(commitment: FairRng.commitment(seedDesc));
      expect(r.hashMatches, isFalse);
      expect(r.ok, isFalse);
    });

    test('a wrong claimed pocket fails only the pocket check', () {
      final r = run(claimed: (pocket + 1) % 37);
      expect(r.hashMatches, isTrue);
      expect(r.pocketMatches, isFalse);
      expect(r.recomputedPocket, pocket);
      expect(r.ok, isFalse);
    });

    test('uppercase hex is accepted for seed and commitment', () {
      final r = run(
        seed: serverHex.toUpperCase(),
        commitment: commit.toUpperCase(),
      );
      expect(r.ok, isTrue);
    });

    for (final bad in ['zz', 'abc', '']) {
      test('malformed seed hex "$bad" does not throw and fails', () {
        late VerifyResult r;
        expect(() => r = run(seed: bad), returnsNormally);
        expect(r.hashMatches, isFalse);
        expect(r.recomputedPocket, -1);
        expect(r.pocketMatches, isFalse);
        expect(r.ok, isFalse);
      });
    }
  });

  group('secureSource', () {
    test('returns 32 bytes in 0..255', () {
      final bytes = FairRng.secureSource()();
      expect(bytes, hasLength(32));
      expect(bytes.every((b) => b >= 0 && b <= 255), isTrue);
    });

    test('two draws differ', () {
      final src = FairRng.secureSource();
      expect(src(), isNot(equals(src())));
    });
  });

  group('input validation', () {
    test('verify with a negative nonce fails without throwing', () {
      final r = FairRng.verify(
        serverSeedHex: '00' * 32,
        commitmentHex: FairRng.commitment(List.filled(32, 0)),
        clientSeed: 'a',
        nonce: -1,
        claimedPocket: 0,
      );
      expect(r.ok, isFalse);
      expect(r.recomputedPocket, -1);
    });

    test('negative nonce throws ArgumentError', () {
      expect(
        () => FairRng.pocket(serverSeed: seedAsc, clientSeed: 'a', nonce: -1),
        throwsArgumentError,
      );
    });
  });
}
