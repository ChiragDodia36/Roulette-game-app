import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/board/spin_stats.dart';

void main() {
  test(
    'colours, parity, halves and dozens; zero counts toward neither side',
    () {
      // 1 red odd low d1, 2 black even low d1, 0 green, 19 red odd high d2,
      // 36 red even high d3, 13 black odd low d2.
      final s = SpinStats.of([1, 2, 0, 19, 36, 13]);
      expect(s.total, 6);
      expect((s.red, s.black, s.zero), (3, 2, 1));
      expect((s.odd, s.even), (3, 2));
      expect((s.low, s.high), (3, 2));
      expect(s.dozens, [2, 2, 1]);
      expect(s.percent(s.zero), 17);
      expect(s.percent(s.odd) + s.percent(s.even), lessThan(100));
    },
  );

  test('an empty list is all zeros without dividing by zero', () {
    final s = SpinStats.of([]);
    expect(s.total, 0);
    expect(s.percent(0), 0);
  });

  test('hot: most frequent first, ties go to the lower number', () {
    final c = List.filled(37, 0);
    c[17] = 5;
    c[3] = 5;
    c[30] = 2;
    c[9] = 2;
    c[1] = 1;
    expect(hotNumbers(c).map((e) => e.number), [3, 17, 9]);
    expect(hotNumbers(c).first.count, 5);
  });

  test('cold: least frequent first, ties go to the lower number', () {
    final c = List.filled(37, 4);
    c[36] = 0;
    c[5] = 0;
    c[20] = 1;
    c[2] = 1;
    expect(coldNumbers(c).map((e) => e.number), [5, 36, 2]);
  });
}
