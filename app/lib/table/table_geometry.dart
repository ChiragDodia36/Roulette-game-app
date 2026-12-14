import 'dart:ui';

import 'package:roulette_engine/roulette_engine.dart';

/// Pure layout math for the betting table (ARCHITECTURE.md §8 and §10).
///
/// Widget points run from the table's top-left corner. Left to right the
/// table is: street rail (0.4 cells), the 3 number columns, the dozens strip
/// (0.9 cells) and the even-money strip (0.9 cells). Top to bottom it is the
/// zero band, 12 number rows and the column-bet row.
final class TableGeometry {
  /// Fits the table into [available]: the width fixes the cell width, the
  /// height the cell height (clamped to 28..44 pt). The table sits top-left.
  TableGeometry(Size available)
    : cellW = available.width / _widthCells,
      cellH = (available.height / _heightCells).clamp(minCellH, maxCellH);

  /// Smallest cell height, in points.
  static const double minCellH = 28;

  /// Largest cell height, in points.
  static const double maxCellH = 44;

  static const double _rail = 0.4;
  static const double _strip = 0.9;
  static const double _widthCells = _rail + 3 + 2 * _strip; // 5.2
  static const double _heightCells = 14; // zero + 12 rows + column row

  /// Width of one number cell.
  final double cellW;

  /// Height of one number cell.
  final double cellH;

  /// The size the table actually uses.
  Size get size => Size(_widthCells * cellW, _heightCells * cellH);

  /// Hit padding around grid lines, in points (vertical lines, horizontal).
  static const double tolXPoints = 12;

  /// See [tolXPoints].
  static const double tolYPoints = 9;

  /// Widget point to table units (x 0..3 across columns, y 0..12 down rows).
  Offset toTable(Offset p) => Offset(p.dx / cellW - _rail, p.dy / cellH - 1);

  /// Table units to widget point. Inverse of [toTable].
  Offset toWidget(Offset t) =>
      Offset((t.dx + _rail) * cellW, (t.dy + 1) * cellH);

  /// Rectangle of number [n] (0..36); zero is the whole zero band.
  Rect cellRect(int n) {
    if (n == 0) return Rect.fromLTWH(_rail * cellW, 0, 3 * cellW, cellH);
    final col = (n - 1) % 3;
    final row = (n - 1) ~/ 3;
    return Rect.fromLTWH(
      (_rail + col) * cellW,
      (1 + row) * cellH,
      cellW,
      cellH,
    );
  }

  /// Rectangle of the street rail, beside the 12 number rows.
  Rect get railRect => Rect.fromLTWH(0, cellH, _rail * cellW, 12 * cellH);

  /// Every dozen, column and even-money spot, in drawing order.
  static final List<BetSpot> outsideSpots = [
    for (var d = 1; d <= 3; d++) BetSpot.dozen(d),
    for (var c = 1; c <= 3; c++) BetSpot.column(c),
    for (final k in _evenOrder) BetSpot.even(k),
  ];

  static const _evenOrder = [
    BetKind.low,
    BetKind.even,
    BetKind.red,
    BetKind.black,
    BetKind.odd,
    BetKind.high,
  ];

  /// Rectangle of a dozen, column or even-money [spot].
  ///
  /// Throws [ArgumentError] for inside bets.
  Rect rectOfOutside(BetSpot spot) {
    switch (spot.kind) {
      case BetKind.dozen:
        final d = (spot.pockets.first - 1) ~/ 12;
        return Rect.fromLTWH(
          (_rail + 3) * cellW,
          (1 + 4 * d) * cellH,
          _strip * cellW,
          4 * cellH,
        );
      case BetKind.column:
        final c = (spot.pockets.first - 1) % 3;
        return Rect.fromLTWH((_rail + c) * cellW, 13 * cellH, cellW, cellH);
      default:
        final i = _evenOrder.indexOf(spot.kind);
        if (i < 0) throw ArgumentError.value(spot, 'spot', 'is not outside');
        return Rect.fromLTWH(
          (_rail + 3 + _strip) * cellW,
          (1 + 2 * i) * cellH,
          _strip * cellW,
          2 * cellH,
        );
    }
  }

  /// The bet under widget point [p], or null when none (off the table, the
  /// rail beside the zero band, or the empty corners).
  BetSpot? spotAt(Offset p) {
    for (final s in outsideSpots) {
      if (rectOfOutside(s).contains(p)) return s;
    }
    final t = toTable(p);
    return resolveTap(
      t.dx,
      t.dy,
      tolX: (tolXPoints / cellW).clamp(0.01, 0.45),
      tolY: (tolYPoints / cellH).clamp(0.01, 0.45),
    );
  }

  /// Where chips for [spot] sit, in widget coordinates. Uses the same points
  /// [resolveTap] resolves back to [spot]; outside chips sit clear of the label.
  Offset anchorOf(BetSpot spot) {
    final p = spot.pockets;
    switch (spot.kind) {
      case BetKind.straight:
        // Right of the number label, which slides left when a chip lands.
        if (p.first == 0) return toWidget(const Offset(2.25, -0.5));
        final r = cellRect(p.first);
        return Offset(r.left + 0.72 * r.width, r.center.dy);
      case BetKind.split:
        final a = p.first, b = p.last;
        if (a == 0) return toWidget(Offset(b - 0.5, 0));
        final col = (b - 1) % 3, row = (b - 1) ~/ 3;
        return b - a == 3
            ? toWidget(Offset(col + 0.5, row.toDouble()))
            : toWidget(Offset(col.toDouble(), row + 0.5));
      case BetKind.street:
        return toWidget(Offset(-0.2, (p.first - 1) ~/ 3 + 0.5));
      case BetKind.trio:
        return toWidget(Offset(p[1] == 1 ? 1 : 2, 0));
      case BetKind.corner:
        final n = p.first;
        return toWidget(Offset((n - 1) % 3 + 1, (n - 1) ~/ 3 + 1));
      case BetKind.firstFour:
        return toWidget(const Offset(-0.2, 0));
      case BetKind.sixLine:
        return toWidget(Offset(-0.2, (p.first - 1) ~/ 3 + 1));
      case BetKind.column:
        // Right part of the cell, clear of the "2:1" label.
        final r = rectOfOutside(spot);
        return Offset(r.left + 0.78 * r.width, r.center.dy);
      default:
        // Dozens and even-money: below the label, which sits near the top.
        final r = rectOfOutside(spot);
        return Offset(r.center.dx, r.top + 0.75 * r.height);
    }
  }
}
