/// Pocket colours on the European wheel.
enum PocketColor {
  /// Red pocket.
  red,

  /// Black pocket.
  black,

  /// The single green zero.
  green,
}

/// The single-zero European wheel: pocket order, colours and number groups.
abstract final class EuropeanWheel {
  /// Clockwise pocket order from zero.
  static const List<int> order = [
    0, 32, 15, 19, 4, 21, 2, 25, 17, 34, 6, 27, 13, 36, 11, 30, 8, 23, 10, //
    5, 24, 16, 33, 1, 20, 14, 31, 9, 22, 18, 29, 7, 28, 12, 35, 3, 26,
  ];

  /// Number of pockets (0 to 36).
  static const int pocketCount = 37;

  static const Set<int> _reds = {
    1, 3, 5, 7, 9, 12, 14, 16, 18, 19, 21, 23, 25, 27, 30, 32, 34, 36, //
  };

  static int _check(int number) {
    if (number < 0 || number >= pocketCount) {
      throw ArgumentError.value(number, 'number', 'must be in 0..36');
    }
    return number;
  }

  /// Colour of [number]: green for 0, otherwise red or black.
  static PocketColor colorOf(int number) {
    _check(number);
    if (number == 0) return PocketColor.green;
    return _reds.contains(number) ? PocketColor.red : PocketColor.black;
  }

  /// Position of [number] in [order].
  static int indexOf(int number) => order.indexOf(_check(number));

  /// [count] pockets either side of [number] in wheel order, including
  /// [number] itself, wrapping around zero. [count] must be 0..18.
  static List<int> neighbours(int number, int count) {
    if (count < 0 || count > 18) {
      throw ArgumentError.value(count, 'count', 'must be in 0..18');
    }
    final i = indexOf(number);
    return List.unmodifiable([
      for (var d = -count; d <= count; d++)
        order[(i + d + pocketCount) % pocketCount],
    ]);
  }

  /// Dozen 1..3 containing [number], or null for 0.
  static int? dozenOf(int number) =>
      _check(number) == 0 ? null : (number - 1) ~/ 12 + 1;

  /// Column 1..3 (column 1 is 1, 4, 7 ... 34), or null for 0.
  static int? columnOf(int number) =>
      _check(number) == 0 ? null : (number - 1) % 3 + 1;

  /// Whether [number] is even; false for 0.
  static bool isEven(int number) => _check(number) != 0 && number.isEven;

  /// Whether [number] is in 1..18; false for 0.
  static bool isLow(int number) => _check(number) >= 1 && number <= 18;
}
