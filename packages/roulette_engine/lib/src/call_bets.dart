import 'bet_spot.dart';
import 'wheel.dart';

/// The named racetrack call bets.
enum CallBetKind {
  /// Voisins du Zero: 17 numbers around zero, 9 chips.
  voisins,

  /// Tiers du Cylindre: 12 numbers opposite zero, 6 chips.
  tiers,

  /// Orphelins: the 8 numbers left over, 5 chips.
  orphelins,

  /// Jeu Zero: 7 numbers around zero, 4 chips.
  jeuZero,

  /// A number and its wheel neighbours, one chip each.
  neighbours,
}

/// A call bet: a fixed set of chips that expands into ordinary [Bet]s.
final class CallBet {
  /// Voisins du Zero.
  const CallBet.voisins()
    : kind = CallBetKind.voisins,
      centre = null,
      count = null;

  /// Tiers du Cylindre.
  const CallBet.tiers() : kind = CallBetKind.tiers, centre = null, count = null;

  /// Orphelins.
  const CallBet.orphelins()
    : kind = CallBetKind.orphelins,
      centre = null,
      count = null;

  /// Jeu Zero.
  const CallBet.jeuZero()
    : kind = CallBetKind.jeuZero,
      centre = null,
      count = null;

  /// [centre] (0..36) and [count] (0..18) pockets either side of it. Invalid
  /// arguments throw [ArgumentError] from [chipCount], [numbers] or [expand].
  const CallBet.neighbours(int this.centre, {int this.count = 2})
    : kind = CallBetKind.neighbours;

  /// Which call bet this is.
  final CallBetKind kind;

  /// Middle number; non-null only for neighbours.
  final int? centre;

  /// Pockets either side of [centre]; non-null only for neighbours.
  final int? count;

  /// Chips needed for one unit: 9, 6, 5, 4, or `2 * count + 1`.
  int get chipCount => switch (kind) {
    CallBetKind.voisins => 9,
    CallBetKind.tiers => 6,
    CallBetKind.orphelins => 5,
    CallBetKind.jeuZero => 4,
    CallBetKind.neighbours => numbers.length,
  };

  /// Covered numbers: slice order for voisins, tiers and jeu zero, wheel
  /// order from 0 for orphelins and neighbours. Unmodifiable.
  List<int> get numbers => switch (kind) {
    CallBetKind.voisins => _voisins,
    CallBetKind.tiers => _tiers,
    CallBetKind.orphelins => _orphelins,
    CallBetKind.jeuZero => _jeuZero,
    CallBetKind.neighbours => EuropeanWheel.neighbours(centre!, count!),
  };

  /// The ordinary bets this call bet places, [unit] chips per chip of the
  /// call bet. Amounts sum to `chipCount * unit`. [unit] must be > 0.
  List<Bet> expand(int unit) {
    if (unit <= 0) throw ArgumentError.value(unit, 'unit', 'must be > 0');
    Bet s(BetSpot spot, [int chips = 1]) => Bet(spot, chips * unit);
    BetSpot sp(int a, int b) => BetSpot.split(a, b);
    return List.unmodifiable(switch (kind) {
      CallBetKind.voisins => [
        s(BetSpot.trio023(), 2),
        s(sp(4, 7)),
        s(sp(12, 15)),
        s(sp(18, 21)),
        s(sp(19, 22)),
        s(sp(32, 35)),
        s(BetSpot.corner(25), 2),
      ],
      CallBetKind.tiers => [
        s(sp(5, 8)),
        s(sp(10, 11)),
        s(sp(13, 16)),
        s(sp(23, 24)),
        s(sp(27, 30)),
        s(sp(33, 36)),
      ],
      CallBetKind.orphelins => [
        s(BetSpot.straight(1)),
        s(sp(6, 9)),
        s(sp(14, 17)),
        s(sp(17, 20)),
        s(sp(31, 34)),
      ],
      CallBetKind.jeuZero => [
        s(sp(0, 3)),
        s(sp(12, 15)),
        s(sp(32, 35)),
        s(BetSpot.straight(26)),
      ],
      CallBetKind.neighbours => [
        for (final n in numbers) s(BetSpot.straight(n)),
      ],
    });
  }

  static const _voisins = [
    22,
    18,
    29,
    7,
    28,
    12,
    35,
    3,
    26,
    0,
    32,
    15,
    19,
    4,
    21,
    2,
    25,
  ];
  static const _tiers = [27, 13, 36, 11, 30, 8, 23, 10, 5, 24, 16, 33];
  static const _orphelins = [17, 34, 6, 1, 20, 14, 31, 9];
  static const _jeuZero = [12, 35, 3, 26, 0, 32, 15];

  @override
  bool operator ==(Object other) =>
      other is CallBet &&
      other.kind == kind &&
      other.centre == centre &&
      other.count == count;

  @override
  int get hashCode => Object.hash(kind, centre, count);

  @override
  String toString() => kind == CallBetKind.neighbours
      ? 'neighbours($centre, $count)'
      : kind.name;
}
