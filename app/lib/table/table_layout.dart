import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:roulette_engine/roulette_engine.dart';

import '../state/game_controller.dart';
import '../theme/tokens.dart';
import 'table_geometry.dart';

/// The touch-driven betting table: number grid, rail, outside strips and the
/// chips on it (ARCHITECTURE.md §8, §10 and DECISIONS D5).
///
/// Pressing previews the bet under the finger, sliding follows it, lifting
/// places one chip, and sliding off the table cancels.
class TableLayout extends StatefulWidget {
  /// Creates the table for [controller].
  const TableLayout({super.key, required this.controller});

  /// The game the table reads and bets into.
  final GameController controller;

  /// Display name of [spot], e.g. "Corner 17·18·20·21" or "Red".
  static String betName(BetSpot spot) {
    final p = spot.pockets;
    String join(String sep) => p.join(sep);
    return switch (spot.kind) {
      BetKind.straight => 'Straight ${p.first}',
      BetKind.split => 'Split ${join('·')}',
      BetKind.street => 'Street ${join('·')}',
      BetKind.trio => 'Trio ${join('·')}',
      BetKind.corner => 'Corner ${join('·')}',
      BetKind.firstFour => 'First four ${join('·')}',
      BetKind.sixLine => 'Six line ${p.first}–${p.last}',
      BetKind.dozen => '${const ['1st', '2nd', '3rd'][(p.first - 1) ~/ 12]} 12',
      BetKind.column => 'Column ${(p.first - 1) % 3 + 1}',
      BetKind.red => 'Red',
      BetKind.black => 'Black',
      BetKind.odd => 'Odd',
      BetKind.even => 'Even',
      BetKind.low => '1–18',
      BetKind.high => '19–36',
    };
  }

  @override
  State<TableLayout> createState() => _TableLayoutState();
}

class _TableLayoutState extends State<TableLayout> {
  /// The spot under the finger, or null. Only the overlay listens to it.
  final ValueNotifier<BetSpot?> _preview = ValueNotifier(null);
  int? _pointer;
  TableGeometry? _geo;

  GameController get _c => widget.controller;

  @override
  void dispose() {
    _preview.dispose();
    super.dispose();
  }

  bool get _canBet => _c.state.phase == Phase.betting && !_c.busy;

  void _down(PointerDownEvent e) {
    if (_pointer != null || !_canBet) return; // first pointer only (R8)
    _pointer = e.pointer;
    _preview.value = _geo!.spotAt(e.localPosition);
  }

  void _move(PointerMoveEvent e) {
    if (e.pointer != _pointer) return;
    _preview.value = _geo!.spotAt(e.localPosition);
  }

  void _up(PointerUpEvent e) {
    if (e.pointer != _pointer) return;
    final spot = _preview.value;
    _end();
    if (spot == null || !_canBet) return;
    final before = _c.state.table.total;
    _c.place(spot);
    if (_c.state.table.total > before) HapticFeedback.selectionClick();
  }

  void _cancel(PointerCancelEvent e) {
    if (e.pointer == _pointer) _end();
  }

  void _end() {
    _pointer = null;
    _preview.value = null;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return LayoutBuilder(
      builder: (context, box) {
        final geo = _geo = TableGeometry(box.biggest);
        return Align(
          alignment: Alignment.topLeft,
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _down,
              onPointerMove: _move,
              onPointerUp: _up,
              onPointerCancel: _cancel,
              child: SizedBox.fromSize(
                size: geo.size,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    ..._grid(geo, tokens),
                    _Highlight(geo: geo, preview: _preview, tokens: tokens),
                    ListenableBuilder(
                      listenable: _c,
                      builder: (_, _) => Stack(
                        clipBehavior: Clip.none,
                        children: [
                          // After lock the table is empty; keep showing the
                          // committed chips until the next round.
                          for (final b
                              in _c.state.committed?.bets ??
                                  _c.state.table.bets)
                            _chip(geo, tokens, b.spot, b.amount),
                        ],
                      ),
                    ),
                    _Label(geo: geo, preview: _preview, tokens: tokens),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _chip(TableGeometry geo, RouletteTokens t, BetSpot spot, int amount) {
    final d = math.max(22.0, math.min(geo.cellH, geo.cellW) * 0.62);
    final a = geo.anchorOf(spot);
    final value = GameController.chipValues.lastWhere(
      (v) => v <= amount,
      orElse: () => GameController.chipValues.first,
    );
    return Positioned(
      left: a.dx - d / 2,
      top: a.dy - d / 2,
      width: d,
      height: d,
      child: IgnorePointer(
        child: TweenAnimationBuilder<double>(
          key: ValueKey('${spot.id}:$amount'),
          tween: Tween(begin: 0.9, end: 1),
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          builder: (_, s, child) => Transform.scale(scale: s, child: child),
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: t.chipColor(value),
            ),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    _compact(amount),
                    style: TypeScale.caption.copyWith(
                      fontWeight: FontWeight.w600,
                      color: t.chipLabelColor(value),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// "10", "250", "1.2K", "15K".
  static String _compact(int n) {
    if (n < 1000) return '$n';
    if (n < 10000) {
      final tenths = n ~/ 100;
      return tenths % 10 == 0 ? '${tenths ~/ 10}K' : '${tenths / 10}K';
    }
    return '${n ~/ 1000}K';
  }

  List<Widget> _grid(TableGeometry geo, RouletteTokens t) {
    Widget cell(
      Rect r,
      Color fill,
      Widget label, {
      Key? key,
      String? semantics,
    }) => Positioned.fromRect(
      key: key,
      rect: r.deflate(1),
      child: Semantics(
        label: semantics,
        excludeSemantics: semantics != null,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(Radii.cell),
          ),
          child: Center(
            child: FittedBox(fit: BoxFit.scaleDown, child: label),
          ),
        ),
      ),
    );

    Widget text(String s, TextStyle style) =>
        Text(s, style: style.copyWith(color: t.text));
    final body = TypeScale.body;

    Widget outsideLabel(BetSpot s) {
      final name = switch (s.kind) {
        BetKind.column => '2:1',
        _ => TableLayout.betName(s),
      };
      final swatch = switch (s.kind) {
        BetKind.red => t.pocketRed,
        BetKind.black => t.pocketBlack,
        _ => null,
      };
      if (swatch == null) return text(name, body);
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: swatch,
              borderRadius: BorderRadius.circular(2),
              border: Border.all(color: t.text2),
            ),
          ),
          const SizedBox(width: Space.xs),
          text(name, body),
        ],
      );
    }

    final size = geo.size;
    return [
      Positioned.fromRect(
        rect: Rect.fromLTWH(
          geo.cellRect(0).left,
          0,
          3 * geo.cellW,
          size.height,
        ),
        child: ColoredBox(color: t.line),
      ),
      Positioned.fromRect(
        rect: Rect.fromLTRB(
          geo.cellRect(0).right,
          geo.cellH,
          size.width,
          13 * geo.cellH,
        ),
        child: ColoredBox(color: t.line),
      ),
      Positioned.fromRect(
        rect: geo.railRect.deflate(1),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: t.surface,
            borderRadius: BorderRadius.circular(Radii.cell),
          ),
        ),
      ),
      for (var n = 0; n <= 36; n++)
        cell(
          geo.cellRect(n),
          t.pocketColor(n),
          text('$n', TypeScale.gridNumber),
          key: Key('cell-$n'),
          semantics: '$n, ${EuropeanWheel.colorOf(n).name}',
        ),
      for (final s in TableGeometry.outsideSpots)
        cell(
          geo.rectOfOutside(s),
          t.surface,
          outsideLabel(s),
          key: Key('spot-${s.id}'),
          semantics: TableLayout.betName(s),
        ),
    ];
  }
}

/// Covered-number overlay for the previewed spot.
class _Highlight extends StatelessWidget {
  const _Highlight({
    required this.geo,
    required this.preview,
    required this.tokens,
  });

  final TableGeometry geo;
  final ValueNotifier<BetSpot?> preview;
  final RouletteTokens tokens;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<BetSpot?>(
      valueListenable: preview,
      builder: (_, spot, _) {
        if (spot == null) return const SizedBox.shrink();
        final rects = [
          for (final n in spot.pockets) geo.cellRect(n),
          if (!spot.isInside) geo.rectOfOutside(spot),
        ];
        return IgnorePointer(
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (final r in rects)
                Positioned.fromRect(
                  rect: r.deflate(1),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.highlight,
                      borderRadius: BorderRadius.circular(Radii.cell),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// "{Name} · {ratio} to 1" pill, kept clear of the finger.
class _Label extends StatelessWidget {
  const _Label({
    required this.geo,
    required this.preview,
    required this.tokens,
  });

  final TableGeometry geo;
  final ValueNotifier<BetSpot?> preview;
  final RouletteTokens tokens;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<BetSpot?>(
      valueListenable: preview,
      builder: (_, spot, _) {
        if (spot == null) return const SizedBox.shrink();
        final a = geo.anchorOf(spot);
        final width = geo.size.width;
        // Above the finger; below it when the bet is near the top edge.
        final above = a.dy - 72;
        final top = above >= 0 ? above : a.dy + 44;
        return Positioned(
          left: 0,
          width: width,
          top: top,
          child: IgnorePointer(
            child: Align(
              alignment: Alignment(2 * a.dx / width - 1, -1),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.surface,
                  borderRadius: BorderRadius.circular(Radii.button),
                  border: Border.all(color: tokens.line),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: Space.m,
                    vertical: Space.s,
                  ),
                  child: Text(
                    '${TableLayout.betName(spot)} · ${spot.payoutRatio} to 1',
                    style: TypeScale.caption.copyWith(color: tokens.text),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
