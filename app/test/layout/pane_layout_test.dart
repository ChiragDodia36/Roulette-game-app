import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/layout/pane_layout.dart';
import 'package:roulette_app/layout/reserved_regions.dart';

const _duoPadding = EdgeInsets.only(right: 84, bottom: 34);

void main() {
  test('a compact width stays one phone column', () {
    final l = computePaneLayout(
      size: const Size(390, 844),
      padding: EdgeInsets.zero,
      regions: const [],
    );
    expect(l.isSplit, isFalse);
    expect(l.maxWidth, 480);
  });

  test('a vertical fold splits left and right around it', () {
    final l = computePaneLayout(
      size: const Size(951, 669),
      padding: _duoPadding,
      regions: [
        ReservedRegion(RegionKind.division, Rect.fromLTRB(464, 0, 488, 669)),
      ],
    );
    expect(l.isSplit, isTrue);
    expect(l.table, const Rect.fromLTRB(0, 0, 464, 635));
    expect(l.control, const Rect.fromLTRB(488, 0, 867, 635));
  });

  test('a horizontal fold splits top and bottom around it', () {
    final l = computePaneLayout(
      size: const Size(704, 1001),
      padding: EdgeInsets.zero,
      regions: [
        ReservedRegion(RegionKind.division, Rect.fromLTRB(0, 488, 704, 512)),
      ],
    );
    expect(l.table, const Rect.fromLTRB(0, 0, 704, 488));
    expect(l.control, const Rect.fromLTRB(0, 512, 704, 1001));
  });

  test('landscape without a fold splits 55/45 with a gutter', () {
    final l = computePaneLayout(
      size: const Size(951, 669),
      padding: _duoPadding,
      regions: const [],
    );
    const usable = 951 - 84 - paneGutter;
    expect(l.table!.width, closeTo(usable * 0.55, 0.01));
    expect(l.control!.left - l.table!.right, paneGutter);
    expect(l.control!.right, 951 - 84);
  });

  test('a wide portrait window without a fold is one 560 column', () {
    final l = computePaneLayout(
      size: const Size(768, 1024),
      padding: EdgeInsets.zero,
      regions: const [],
    );
    expect(l.isSplit, isFalse);
    expect(l.maxWidth, 560);
  });

  test('an occlusion pushes the pane it overlaps clear of it', () {
    final l = computePaneLayout(
      size: const Size(951, 669),
      padding: _duoPadding,
      regions: [
        ReservedRegion(RegionKind.division, Rect.fromLTRB(464, 0, 488, 669)),
        ReservedRegion(RegionKind.occlusion, Rect.fromLTRB(650, 0, 750, 40)),
      ],
    );
    expect(l.control, const Rect.fromLTRB(488, 40, 867, 635));
    expect(l.table, const Rect.fromLTRB(0, 0, 464, 635));
  });

  test('an occlusion never leaves a pane empty or inverted', () {
    // Wider than the pane on both sides: the left and right cuts would
    // invert it, so the top cut is the only one kept.
    final l = computePaneLayout(
      size: const Size(1000, 600),
      padding: EdgeInsets.zero,
      regions: [
        ReservedRegion(RegionKind.division, Rect.fromLTRB(500, 0, 540, 600)),
        ReservedRegion(
          RegionKind.occlusion,
          Rect.fromLTRB(530, 200, 1010, 280),
        ),
      ],
    );
    expect(l.control, const Rect.fromLTRB(540, 280, 1000, 600));
    expect(l.foldActive, isTrue);
  });

  test('a control pane under 340 wide falls back to one column', () {
    final l = computePaneLayout(
      size: const Size(1000, 600),
      padding: EdgeInsets.zero,
      regions: [
        ReservedRegion(RegionKind.division, Rect.fromLTRB(900, 0, 940, 600)),
        ReservedRegion(
          RegionKind.occlusion,
          Rect.fromLTRB(930, 200, 1010, 280),
        ),
      ],
    );
    expect(l.isSplit, isFalse);
    expect(l.maxWidth, 480);
  });

  test('no fold: foldActive is false', () {
    final l = computePaneLayout(
      size: const Size(951, 669),
      padding: _duoPadding,
      regions: const [],
    );
    expect(l.foldActive, isFalse);
  });
}
