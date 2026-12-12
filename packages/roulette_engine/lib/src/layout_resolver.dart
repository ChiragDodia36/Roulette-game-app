import 'bet_spot.dart';

/// Maps a point in table units to the inside bet it selects, or null.
///
/// `x` runs 0..3 across the columns, `y` runs 0..12 down the rows, the zero
/// band is `y` in [-1, 0) and the street rail is `x` in [-0.4, 0). [tolX] and
/// [tolY] are half-band widths around grid lines. Points outside the table
/// (or beside the zero band on the rail) return null. See ARCHITECTURE §8.
BetSpot? resolveTap(
  double x,
  double y, {
  double tolX = 0.2,
  double tolY = 0.25,
}) {
  if (tolX <= 0 || tolX >= 0.5) throw ArgumentError.value(tolX, 'tolX');
  if (tolY <= 0 || tolY >= 0.5) throw ArgumentError.value(tolY, 'tolY');
  if (x < -0.4 || x > 3 || y < -1 || y > 12) return null;

  // Street rail.
  if (x < 0) {
    if (y < -tolY) return null;
    if (y <= tolY) return BetSpot.firstFour();
    for (var k = 1; k <= 11; k++) {
      if ((y - k).abs() <= tolY) return BetSpot.sixLine(k - 1);
    }
    return BetSpot.street(y.floor().clamp(0, 11));
  }

  // Zero line.
  if (y.abs() <= tolY) {
    if ((x - 1).abs() <= tolX) return BetSpot.trio012();
    if ((x - 2).abs() <= tolX) return BetSpot.trio023();
    return BetSpot.split(0, x.floor().clamp(0, 2) + 1);
  }

  // Zero band.
  if (y < 0) return BetSpot.straight(0);

  // Number grid.
  final r = y.floor().clamp(0, 11);
  final c = x.floor().clamp(0, 2);
  final kx = [1, 2].where((k) => (x - k).abs() <= tolX).firstOrNull;
  final ky = [
    for (var k = 1; k <= 11; k++) k,
  ].where((k) => (y - k).abs() <= tolY).firstOrNull;
  if (kx != null && ky != null) return BetSpot.corner(3 * (ky - 1) + kx);
  if (kx != null) return BetSpot.split(3 * r + kx, 3 * r + kx + 1);
  if (ky != null) {
    return BetSpot.split(3 * (ky - 1) + c + 1, 3 * ky + c + 1);
  }
  return BetSpot.straight(3 * r + c + 1);
}
