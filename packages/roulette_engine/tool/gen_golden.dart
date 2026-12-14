// Deterministic generator for the golden fairness and settlement vectors.
// Run from the package directory: dart run tool/gen_golden.dart
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:roulette_engine/roulette_engine.dart';

const fairCount = 10000;
const settlementCount = 2000;

List<int> _chain(String label, int i) =>
    sha256.convert(utf8.encode('tableside-golden-v1:$label:$i')).bytes;

int _u32(List<int> d, int o) =>
    (d[o] << 24) | (d[o + 1] << 16) | (d[o + 2] << 8) | d[o + 3];

String _hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

String _clientSeed(int i, List<int> d) {
  const words = ['lucky', 'Your lucky phrase', 'tableside', 'seven', 'zero'];
  const ascii =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789'
      r'!#$%&()*+,-./;<=>?@[]^_{|}~';
  const emoji = ['🍀', '🎲', '🎰', '🔥', '🌙', '🦄', '🍣', '🚀'];
  return switch (i % 12) {
    0 => _hex(d.sublist(8, 12)),
    1 => words[d[8] % words.length],
    2 => '',
    3 => String.fromCharCodes([
      for (var k = 0; k < 64; k++)
        ascii.codeUnitAt(d[8 + k % 20] % ascii.length),
    ]),
    4 => [
      for (var k = 0; k < 64; k++) emoji[d[8 + k % 20] % emoji.length],
    ].join(),
    5 => 'مرحبا بالعالم ${d[8]}',
    6 => 'שלום עולם ${d[8]}',
    7 => 'école café ${d[8]}',
    8 => '🇺🇸🇯🇵🇧🇷${d[8]}',
    9 => 'a:b:${d[8]}:$i',
    10 => ' spaced  seed ${d[8]} ',
    _ => 'say "hi" \\ back\\slash \'${d[8]}\'',
  };
}

int _nonce(int i, List<int> d) {
  if (i < 16) return i;
  return switch (i % 4) {
    0 => _u32(d, 0) % 100,
    1 => _u32(d, 0) % 100000,
    2 => 0x7fffffff - _u32(d, 0) % 1000,
    _ => _u32(d, 0) & 0x7fffffff,
  };
}

String _file(int count, List<Map<String, Object?>> vectors) {
  final b = StringBuffer(
    '{\n"version":1,\n"generator":"tool/gen_golden.dart",\n"count":$count,\n"vectors":[\n',
  );
  b.writeAll(vectors.map(jsonEncode), ',\n');
  b.write('\n]\n}\n');
  return b.toString();
}

/// Contents of test/golden/fair_rng_vectors.json.
String fairRngJson() => _file(fairCount, [
  for (var i = 0; i < fairCount; i++)
    () {
      final d = _chain('fair', i);
      final client = _clientSeed(i, d);
      final nonce = _nonce(i, d);
      return {
        'serverSeedHex': _hex(d),
        'commitment': FairRng.commitment(d),
        'clientSeed': client,
        'nonce': nonce,
        'pocket': FairRng.pocket(
          serverSeed: d,
          clientSeed: client,
          nonce: nonce,
        ),
      };
    }(),
]);

/// Contents of test/golden/settlement_vectors.json.
String settlementJson() {
  final spots = BetSpot.allSpots();
  const amounts = [10, 11, 15, 25, 33, 50, 99, 101, 250, 999, 1001];
  return _file(settlementCount, [
    for (var i = 0; i < settlementCount; i++)
      () {
        final d = _chain('settle', i);
        final pocket = i % 37;
        final laPartage = d[0].isEven;
        final chosen = <BetSpot>[
          spots[i % spots.length],
          spots[spots.length - 6 + d[1] % 6],
          for (var k = 0; k < d[2] % 4; k++)
            spots[_u32(d, 4 + 4 * k) % spots.length],
        ];
        final unique = {for (final s in chosen) s.id: s}.values.toList();
        final bets = [
          for (var k = 0; k < unique.length; k++)
            Bet(unique[k], () {
              final atLimit = d[12 + k] % 7 == 0;
              if (atLimit) {
                return unique[k].isInside ? 5000 : 10000;
              }
              return amounts[d[12 + k] % amounts.length];
            }()),
        ];
        final s = settle(bets, pocket, laPartage: laPartage);
        return {
          'bets': [
            for (final b in bets) {'spot': b.spot.id, 'amount': b.amount},
          ],
          'pocket': pocket,
          'laPartage': laPartage,
          'outcomes': [
            for (final o in s.outcomes)
              {
                'spot': o.bet.spot.id,
                'amount': o.bet.amount,
                'won': o.won,
                'partage': o.partage,
                'returned': o.returned,
              },
          ],
          'totalStaked': s.totalStaked,
          'totalReturned': s.totalReturned,
          'net': s.net,
        };
      }(),
  ]);
}

void main() {
  File('test/golden/fair_rng_vectors.json').writeAsStringSync(fairRngJson());
  File(
    'test/golden/settlement_vectors.json',
  ).writeAsStringSync(settlementJson());
}
