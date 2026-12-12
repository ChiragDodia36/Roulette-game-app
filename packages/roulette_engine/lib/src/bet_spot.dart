import 'wheel.dart';

/// The kinds of bet on the European layout.
enum BetKind {
  /// One number.
  straight,

  /// Two adjacent numbers.
  split,

  /// Three numbers in a row.
  street,

  /// 0,1,2 or 0,2,3.
  trio,

  /// Four numbers in a square.
  corner,

  /// 0,1,2,3.
  firstFour,

  /// Two adjacent rows.
  sixLine,

  /// 1-12, 13-24 or 25-36.
  dozen,

  /// One of the three columns.
  column,

  /// All red numbers.
  red,

  /// All black numbers.
  black,

  /// All odd numbers.
  odd,

  /// All even numbers.
  even,

  /// 1-18.
  low,

  /// 19-36.
  high,
}

/// One legal place to put chips. The factories are the only way to build one,
/// so an illegal spot cannot exist.
final class BetSpot {
  BetSpot._(this.kind, List<int> pockets)
    : pockets = List.unmodifiable(pockets),
      id = '${kind.name}:${pockets.join('-')}';

  /// What sort of bet this is.
  final BetKind kind;

  /// Covered pockets, sorted ascending, unmodifiable.
  final List<int> pockets;

  /// Stable key, e.g. `split:17-20`. [BetSpot.fromId] is its inverse.
  final String id;

  /// Winnings per chip staked (the "N to 1"): `36 ~/ pockets.length - 1`.
  int get payoutRatio => 36 ~/ pockets.length - 1;

  /// Whether this is red, black, odd, even, low or high.
  bool get isEvenMoney => kind.index >= BetKind.red.index;

  /// Whether this is a straight, split, street, trio, corner, first four or
  /// six line.
  bool get isInside => kind.index <= BetKind.sixLine.index;

  /// A single number, 0..36.
  factory BetSpot.straight(int n) {
    _range(n, 0, 36, 'n');
    return BetSpot._(BetKind.straight, [n]);
  }

  /// Two numbers adjacent on the layout, in either argument order. Includes
  /// 0 with 1, 2 or 3.
  factory BetSpot.split(int a, int b) {
    final lo = a < b ? a : b;
    final hi = a < b ? b : a;
    final zero = lo == 0 && hi >= 1 && hi <= 3;
    final inGrid = lo >= 1 && hi <= 36;
    final vertical = inGrid && hi - lo == 3;
    final horizontal = inGrid && hi - lo == 1 && lo % 3 != 0;
    if (!zero && !vertical && !horizontal) {
      throw ArgumentError('$a and $b are not adjacent on the layout');
    }
    return BetSpot._(BetKind.split, [lo, hi]);
  }

  /// Row [row] 0..11, covering `3*row+1` to `3*row+3`.
  factory BetSpot.street(int row) {
    _range(row, 0, 11, 'row');
    return BetSpot._(BetKind.street, [
      for (var i = 1; i <= 3; i++) 3 * row + i,
    ]);
  }

  /// 0, 1, 2.
  factory BetSpot.trio012() => BetSpot._(BetKind.trio, [0, 1, 2]);

  /// 0, 2, 3.
  factory BetSpot.trio023() => BetSpot._(BetKind.trio, [0, 2, 3]);

  /// Square with top-left number [topLeft] (1..32, not a multiple of 3):
  /// n, n+1, n+3, n+4.
  factory BetSpot.corner(int topLeft) {
    _range(topLeft, 1, 32, 'topLeft');
    if (topLeft % 3 == 0) {
      throw ArgumentError.value(topLeft, 'topLeft', 'is on the right edge');
    }
    return BetSpot._(BetKind.corner, [
      topLeft,
      topLeft + 1,
      topLeft + 3,
      topLeft + 4,
    ]);
  }

  /// 0, 1, 2, 3.
  factory BetSpot.firstFour() => BetSpot._(BetKind.firstFour, [0, 1, 2, 3]);

  /// Rows [row] and [row] + 1, with [row] 0..10.
  factory BetSpot.sixLine(int row) {
    _range(row, 0, 10, 'row');
    return BetSpot._(BetKind.sixLine, [
      for (var i = 1; i <= 6; i++) 3 * row + i,
    ]);
  }

  /// Dozen [d] 1..3.
  factory BetSpot.dozen(int d) {
    _range(d, 1, 3, 'd');
    return BetSpot._(
      BetKind.dozen,
      _numbers((n) => EuropeanWheel.dozenOf(n) == d),
    );
  }

  /// Column [c] 1..3 (column 1 is 1, 4 ... 34).
  factory BetSpot.column(int c) {
    _range(c, 1, 3, 'c');
    return BetSpot._(
      BetKind.column,
      _numbers((n) => EuropeanWheel.columnOf(n) == c),
    );
  }

  /// An even-money spot: [kind] must be red, black, odd, even, low or high.
  factory BetSpot.even(BetKind kind) {
    final bool Function(int) test;
    switch (kind) {
      case BetKind.red:
        test = (n) => EuropeanWheel.colorOf(n) == PocketColor.red;
      case BetKind.black:
        test = (n) => EuropeanWheel.colorOf(n) == PocketColor.black;
      case BetKind.odd:
        test = (n) => !EuropeanWheel.isEven(n);
      case BetKind.even:
        test = EuropeanWheel.isEven;
      case BetKind.low:
        test = EuropeanWheel.isLow;
      case BetKind.high:
        test = (n) => !EuropeanWheel.isLow(n);
      default:
        throw ArgumentError.value(kind, 'kind', 'is not an even-money bet');
    }
    return BetSpot._(kind, _numbers(test));
  }

  /// Rebuilds the spot from its [id]. Throws [FormatException] if [id] is
  /// malformed or names an illegal spot.
  factory BetSpot.fromId(String id) {
    final parts = id.split(':');
    final kind = parts.length == 2
        ? BetKind.values.where((k) => k.name == parts[0]).firstOrNull
        : null;
    final p = parts.length == 2
        ? parts[1].split('-').map(int.tryParse).toList()
        : <int?>[];
    if (kind == null || p.isEmpty || p.contains(null)) {
      throw FormatException('Bad bet spot id', id);
    }
    final n = p.cast<int>();
    try {
      final spot = switch (kind) {
        BetKind.straight => BetSpot.straight(n.first),
        BetKind.split => BetSpot.split(n.first, n.last),
        BetKind.street => BetSpot.street((n.first - 1) ~/ 3),
        BetKind.trio =>
          n.length > 1 && n[1] == 1 ? BetSpot.trio012() : BetSpot.trio023(),
        BetKind.corner => BetSpot.corner(n.first),
        BetKind.firstFour => BetSpot.firstFour(),
        BetKind.sixLine => BetSpot.sixLine((n.first - 1) ~/ 3),
        BetKind.dozen => BetSpot.dozen((n.first - 1) ~/ 12 + 1),
        BetKind.column => BetSpot.column((n.first - 1) % 3 + 1),
        _ => BetSpot.even(kind),
      };
      if (spot.id != id) throw FormatException('Bad bet spot id', id);
      return spot;
    } on ArgumentError {
      throw FormatException('Bad bet spot id', id);
    }
  }

  static List<BetSpot>? _all;

  /// Every legal spot, in a fixed order: 37 straights, 60 splits, 12 streets,
  /// 2 trios, 22 corners, 1 first four, 11 six lines, 3 dozens, 3 columns and
  /// 6 even-money spots (157 in all).
  static List<BetSpot> allSpots() => _all ??= List.unmodifiable([
    for (var n = 0; n <= 36; n++) BetSpot.straight(n),
    for (var n = 1; n <= 3; n++) BetSpot.split(0, n),
    for (var n = 1; n <= 36; n++) ...[
      if (n % 3 != 0) BetSpot.split(n, n + 1),
      if (n <= 33) BetSpot.split(n, n + 3),
    ],
    for (var r = 0; r <= 11; r++) BetSpot.street(r),
    BetSpot.trio012(),
    BetSpot.trio023(),
    for (var n = 1; n <= 32; n++)
      if (n % 3 != 0) BetSpot.corner(n),
    BetSpot.firstFour(),
    for (var r = 0; r <= 10; r++) BetSpot.sixLine(r),
    for (var d = 1; d <= 3; d++) BetSpot.dozen(d),
    for (var c = 1; c <= 3; c++) BetSpot.column(c),
    for (final k in BetKind.values.where((k) => k.index >= BetKind.red.index))
      BetSpot.even(k),
  ]);

  static List<int> _numbers(bool Function(int) test) => [
    for (var n = 1; n <= 36; n++)
      if (test(n)) n,
  ];

  static void _range(int v, int lo, int hi, String name) {
    if (v < lo || v > hi) {
      throw ArgumentError.value(v, name, 'must be in $lo..$hi');
    }
  }

  @override
  bool operator ==(Object other) => other is BetSpot && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => id;
}

/// A stake of [amount] chips on one [spot].
final class Bet {
  /// Creates a bet; [amount] must be positive.
  Bet(this.spot, this.amount) {
    if (amount <= 0) {
      throw ArgumentError.value(amount, 'amount', 'must be > 0');
    }
  }

  /// Where the chips sit.
  final BetSpot spot;

  /// Chips staked, always > 0.
  final int amount;

  @override
  bool operator ==(Object other) =>
      other is Bet && other.spot == spot && other.amount == amount;

  @override
  int get hashCode => Object.hash(spot, amount);

  @override
  String toString() => '$amount on $spot';
}
