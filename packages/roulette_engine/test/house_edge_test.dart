import 'package:roulette_engine/roulette_engine.dart';
import 'package:test/test.dart';

/// Sum of returns over all 37 pockets (exact integers: 37 x expected return).
int _sum(List<Bet> Function() bets, {required bool partage}) => [
  for (var p = 0; p < 37; p++)
    settle(bets(), p, laPartage: partage).totalReturned,
].fold(0, (a, b) => a + b);

void main() {
  final spots = BetSpot.allSpots();

  test('SPEC counts: 157 spots, payout ratio = 36 ~/ pockets - 1', () {
    expect(spots.length, 157);
    for (final s in spots) {
      expect(s.payoutRatio, 36 ~/ s.pockets.length - 1, reason: s.id);
    }
  });

  group('SPEC house edge: every bet returns 36 per 37 unit spins (2.70%)', () {
    for (final s in spots) {
      test(s.id, () {
        expect(_sum(() => [Bet(s, 1)], partage: false), 36);
      });
    }
  });

  group('SPEC La Partage: non-even-money bets keep a 2.70% edge', () {
    for (final s in spots.where((s) => !s.isEvenMoney)) {
      test(s.id, () {
        expect(_sum(() => [Bet(s, 1)], partage: true), 36);
      });
    }
  });

  group('SPEC La Partage: even-money edge is 1/74 = 1.35%', () {
    for (final s in spots.where((s) => s.isEvenMoney)) {
      test('${s.id} stake 2 returns 73 per 37 spins', () {
        expect(_sum(() => [Bet(s, 2)], partage: true), 73);
      });
      test('${s.id} stake 1 rounds the zero refund down to 0', () {
        expect(settle([Bet(s, 1)], 0, laPartage: true).totalReturned, 0);
        expect(_sum(() => [Bet(s, 1)], partage: true), 36);
      });
    }
  });

  group('SPEC call bets: 2.70% edge, 36 returned per chip over 37 spins', () {
    final calls = <String, CallBet>{
      'voisins': const CallBet.voisins(),
      'tiers': const CallBet.tiers(),
      'orphelins': const CallBet.orphelins(),
      'jeuZero': const CallBet.jeuZero(),
      for (var n = 0; n <= 36; n++) 'neighbours $n': CallBet.neighbours(n),
    };
    calls.forEach((name, call) {
      test(name, () {
        expect(_sum(() => call.expand(1), partage: false), 36 * call.chipCount);
      });
    });
  });
}
