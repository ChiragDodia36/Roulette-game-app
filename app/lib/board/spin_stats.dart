import 'package:roulette_engine/roulette_engine.dart';

/// Counts over a list of results (pockets 0..36), for the Recent spins board.
///
/// Zero is neither red nor black, neither odd nor even, neither low nor high
/// and in no dozen, so the two sides of an even-money pair can add up to
/// less than 100%.
class SpinStats {
  /// Counts [results] (any order).
  factory SpinStats.of(List<int> results) {
    var red = 0, black = 0, zero = 0, odd = 0, even = 0, low = 0, high = 0;
    final dozens = [0, 0, 0];
    for (final p in results) {
      if (p == 0) {
        zero++;
        continue;
      }
      if (EuropeanWheel.colorOf(p) == PocketColor.red) {
        red++;
      } else {
        black++;
      }
      if (p.isOdd) {
        odd++;
      } else {
        even++;
      }
      if (p <= 18) {
        low++;
      } else {
        high++;
      }
      dozens[(p - 1) ~/ 12]++;
    }
    return SpinStats._(
      results.length,
      red,
      black,
      zero,
      odd,
      even,
      low,
      high,
      dozens,
    );
  }

  const SpinStats._(
    this.total,
    this.red,
    this.black,
    this.zero,
    this.odd,
    this.even,
    this.low,
    this.high,
    this.dozens,
  );

  /// How many results were counted.
  final int total;

  /// Red, black and green (zero) counts.
  final int red, black, zero;

  /// Odd and even counts (zero in neither).
  final int odd, even;

  /// 1-18 and 19-36 counts (zero in neither).
  final int low, high;

  /// Counts for 1-12, 13-24 and 25-36.
  final List<int> dozens;

  /// [part] as a whole percent of [total]; 0 when nothing was counted.
  int percent(int part) => total == 0 ? 0 : (part * 100 / total).round();
}

/// A pocket and how often it came up.
typedef PocketCount = ({int number, int count});

/// The [n] most frequent pockets in [counts] (37 entries), most first; ties
/// go to the lower number.
List<PocketCount> hotNumbers(List<int> counts, [int n = 3]) {
  final all = [
    for (var i = 0; i < counts.length; i++) (number: i, count: counts[i]),
  ];
  all.sort(
    (a, b) => b.count != a.count ? b.count - a.count : a.number - b.number,
  );
  return all.take(n).toList();
}

/// The [n] least frequent pockets in [counts], least first; ties go to the
/// lower number.
List<PocketCount> coldNumbers(List<int> counts, [int n = 3]) {
  final all = [
    for (var i = 0; i < counts.length; i++) (number: i, count: counts[i]),
  ];
  all.sort(
    (a, b) => a.count != b.count ? a.count - b.count : a.number - b.number,
  );
  return all.take(n).toList();
}
