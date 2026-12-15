import 'dart:math' as math;
import 'dart:ui' show Rect, Size;

import 'package:flutter/painting.dart' show EdgeInsets;

import 'reserved_regions.dart';

/// Widths below this keep the phone layout.
const double splitMinWidth = 600;

/// Width of the centred phone column.
const double phoneColumnWidth = 480;

/// Width of the centred column in a wide portrait window (iPad portrait).
const double widePortraitColumnWidth = 560;

/// The narrowest control pane that still holds the header's three buttons.
const double minControlWidth = 340;

/// Space between the panes when there is no fold to split at.
const double paneGutter = 24;

/// How the window is laid out: one centred column, or a table pane and a
/// control pane. Pane rects are in window coordinates and already inside the
/// safe area and clear of occlusions.
class PaneLayout {
  /// One centred column of at most [maxWidth].
  const PaneLayout.single(this.maxWidth)
    : table = null,
      control = null,
      foldActive = false;

  /// Two panes: the grid in [table], everything else in [control].
  const PaneLayout.split({
    required Rect this.table,
    required Rect this.control,
    this.foldActive = false,
  }) : maxWidth = double.infinity;

  /// The column width limit in [isSplit] false mode.
  final double maxWidth;

  /// The pane holding the table grid, in split mode.
  final Rect? table;

  /// The pane holding the header, chips and Spin, in split mode.
  final Rect? control;

  /// True when the panes are split at an active fold (not a plain 55/45).
  final bool foldActive;

  /// True when the window shows two panes.
  bool get isSplit => table != null;
}

/// Works out the [PaneLayout] for a window of [size] with a safe-area
/// [padding] and the reserved [regions].
///
/// Under [splitMinWidth] it stays a phone column. Wider, it splits at an
/// active division (vertical: table left, controls right; horizontal: table
/// top, controls bottom), else landscape splits 55/45 with a gutter, and a
/// portrait window stays one column. Occlusions shrink the pane they overlap
/// on the nearest side.
PaneLayout computePaneLayout({
  required Size size,
  required EdgeInsets padding,
  required List<ReservedRegion> regions,
}) {
  if (size.width < splitMinWidth) {
    return const PaneLayout.single(phoneColumnWidth);
  }
  final safe = Rect.fromLTRB(
    padding.left,
    padding.top,
    size.width - padding.right,
    size.height - padding.bottom,
  );
  final window = Rect.fromLTWH(0, 0, size.width, size.height);
  Rect? fold;
  for (final r in regions) {
    if (r.kind == RegionKind.division && r.rect.overlaps(window)) {
      fold = r.rect;
      break;
    }
  }
  final Rect table, control;
  if (fold != null && fold.height >= fold.width) {
    table = Rect.fromLTRB(
      safe.left,
      safe.top,
      _clamp(fold.left, safe.left, safe.right),
      safe.bottom,
    );
    control = Rect.fromLTRB(
      _clamp(fold.right, safe.left, safe.right),
      safe.top,
      safe.right,
      safe.bottom,
    );
  } else if (fold != null) {
    table = Rect.fromLTRB(
      safe.left,
      safe.top,
      safe.right,
      _clamp(fold.top, safe.top, safe.bottom),
    );
    control = Rect.fromLTRB(
      safe.left,
      _clamp(fold.bottom, safe.top, safe.bottom),
      safe.right,
      safe.bottom,
    );
  } else if (size.width > size.height) {
    // 45% for the controls, but never narrower than they need; the table
    // keeps at least 300.
    final usable = safe.width - paneGutter;
    final controlW = math.min(
      math.max(usable * 0.45, minControlWidth),
      math.max(usable - 300, 0),
    );
    final tableW = usable - controlW;
    table = Rect.fromLTWH(safe.left, safe.top, tableW, safe.height);
    control = Rect.fromLTRB(
      safe.left + tableW + paneGutter,
      safe.top,
      safe.right,
      safe.bottom,
    );
  } else {
    return const PaneLayout.single(widePortraitColumnWidth);
  }
  final cuts = [
    for (final r in regions)
      if (r.kind == RegionKind.occlusion) r.rect,
  ];
  final controlPane = _avoid(control, cuts);
  // Too narrow for the header's buttons: stay one column, unless the window
  // is a short landscape one, where one column would squash the grid.
  final shortLandscape = size.width > size.height && size.height < 600;
  if (controlPane.width < minControlWidth && !shortLandscape) {
    return const PaneLayout.single(phoneColumnWidth);
  }
  return PaneLayout.split(
    table: _avoid(table, cuts),
    control: controlPane,
    foldActive: fold != null,
  );
}

double _clamp(double v, double lo, double hi) => math.max(lo, math.min(v, hi));

/// Shrinks [pane] by the smallest cut that clears each of [cuts] it overlaps.
/// A cut that would leave the pane empty is never taken; if none keeps it
/// non-empty the occlusion is ignored for that pane.
Rect _avoid(Rect pane, List<Rect> cuts) {
  var p = pane;
  for (final c in cuts) {
    if (!p.overlaps(c)) continue;
    // (size of the cut, what remains across it, the pane after the cut)
    final options = <(double, double, Rect)>[
      (
        c.right - p.left,
        p.right - c.right,
        Rect.fromLTRB(c.right, p.top, p.right, p.bottom),
      ),
      (
        p.right - c.left,
        c.left - p.left,
        Rect.fromLTRB(p.left, p.top, c.left, p.bottom),
      ),
      (
        c.bottom - p.top,
        p.bottom - c.bottom,
        Rect.fromLTRB(p.left, c.bottom, p.right, p.bottom),
      ),
      (
        p.bottom - c.top,
        c.top - p.top,
        Rect.fromLTRB(p.left, p.top, p.right, c.top),
      ),
    ];
    (double, double, Rect)? best;
    for (final o in options) {
      if (o.$2 > 0 && (best == null || o.$1 < best.$1)) best = o;
    }
    if (best != null) p = best.$3;
  }
  return p;
}
