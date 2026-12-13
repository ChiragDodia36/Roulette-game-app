import 'dart:async';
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

class _TableLayoutState extends State<TableLayout>
    with SingleTickerProviderStateMixin {
  /// The spot under the finger, or null. Only the overlay listens to it.
  final ValueNotifier<BetSpot?> _preview = ValueNotifier(null);
  int? _pointer;
  TableGeometry? _geo;

  /// Press position and the 500 ms long-press timer (preview only, no bet).
  Offset _downAt = Offset.zero;
  Timer? _longTimer;
  final ValueNotifier<bool> _long = ValueNotifier(false);

  /// One-shot highlight on the winning cell after a winning round.
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  );
  Object? _seenSettlement;
  int _pulseNumber = 0;

  GameController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _seenSettlement = _c.state.lastSettlement;
    _c.addListener(_onChange);
  }

  @override
  void dispose() {
    _c.removeListener(_onChange);
    _longTimer?.cancel();
    _pulse.dispose();
    _preview.dispose();
    _long.dispose();
    super.dispose();
  }

  void _onChange() {
    final s = _c.state;
    if (s.phase != Phase.betting ||
        identical(s.lastSettlement, _seenSettlement)) {
      return;
    }
    _seenSettlement = s.lastSettlement;
    final r = s.lastSettlement;
    if (r == null || r.net <= 0 || MediaQuery.disableAnimationsOf(context)) {
      return;
    }
    _pulseNumber = r.pocket;
    _pulse.forward(from: 0);
  }

  bool get _canBet => _c.state.phase == Phase.betting && !_c.busy;

  void _down(PointerDownEvent e) {
    if (_pointer != null || !_canBet) return; // first pointer only (R8)
    _pointer = e.pointer;
    _downAt = e.localPosition;
    _preview.value = _geo!.spotAt(e.localPosition);
    _longTimer = Timer(const Duration(milliseconds: 500), () {
      _long.value = true;
      HapticFeedback.selectionClick();
    });
  }

  void _move(PointerMoveEvent e) {
    if (e.pointer != _pointer) return;
    if (!_long.value && (e.localPosition - _downAt).distance > 10) {
      _longTimer?.cancel();
    }
    _preview.value = _geo!.spotAt(e.localPosition);
  }

  void _up(PointerUpEvent e) {
    if (e.pointer != _pointer) return;
    final spot = _preview.value;
    final wasLong = _long.value;
    _end();
    if (spot == null || wasLong || !_canBet) return;
    _place(spot);
  }

  void _place(BetSpot spot) {
    final before = _c.state.table.total;
    _c.place(spot);
    if (_c.state.table.total > before) HapticFeedback.selectionClick();
  }

  void _cancel(PointerCancelEvent e) {
    if (e.pointer == _pointer) _end();
  }

  void _end() {
    _pointer = null;
    _longTimer?.cancel();
    _long.value = false;
    _preview.value = null;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return LayoutBuilder(
      builder: (context, box) {
        final geo = TableGeometry(box.biggest);
        // Too short for the minimum cell height: lay out at that height and
        // let the FittedBox scale the whole table down uniformly.
        final scaled = geo.size.height > box.maxHeight + 0.01;
        _geo = geo;
        Widget table = Listener(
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
                          in _c.state.committed?.bets ?? _c.state.table.bets)
                        _chip(geo, tokens, b.spot, b.amount),
                    ],
                  ),
                ),
                _WinPulse(
                  geo: geo,
                  animation: _pulse,
                  number: () => _pulseNumber,
                  tokens: tokens,
                ),
                _Label(
                  geo: geo,
                  preview: _preview,
                  isLong: _long,
                  tokens: tokens,
                ),
              ],
            ),
          ),
        );
        if (scaled) table = FittedBox(fit: BoxFit.contain, child: table);
        return Align(
          alignment: Alignment.topLeft,
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: table,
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

  /// Chips on [spot] right now, including a locked round's.
  int _amountOn(BetSpot spot) {
    final bets = _c.state.committed?.bets;
    if (bets == null) return _c.state.table.stacks[spot] ?? 0;
    return bets.where((b) => b.spot == spot).fold(0, (a, b) => a + b.amount);
  }

  List<Widget> _grid(TableGeometry geo, RouletteTokens t) {
    Widget cell(
      Rect r,
      Color fill,
      Widget label, {
      Key? key,
      required BetSpot spot,
      required String name,
      Alignment align = Alignment.center,
    }) => Positioned.fromRect(
      key: key,
      rect: r.deflate(1),
      child: ListenableBuilder(
        listenable: _c,
        builder: (_, _) {
          final on = _amountOn(spot);
          return Semantics(
            button: true,
            label: on > 0 ? '$name, $on on it' : name,
            excludeSemantics: true,
            enabled: _canBet,
            onTap: _canBet ? () => _place(spot) : null,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: fill,
                borderRadius: BorderRadius.circular(Radii.cell),
              ),
              child: Align(
                alignment: align,
                child: FittedBox(fit: BoxFit.scaleDown, child: label),
              ),
            ),
          );
        },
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
          spot: BetSpot.straight(n),
          name: '$n, ${EuropeanWheel.colorOf(n).name}',
        ),
      for (final s in TableGeometry.outsideSpots)
        cell(
          geo.rectOfOutside(s),
          t.surface,
          outsideLabel(s),
          key: Key('spot-${s.id}'),
          spot: s,
          name: '${TableLayout.betName(s)}, pays ${s.payoutRatio} to 1',
          // Labels ride high (dozens, even-money) or left (columns) so the
          // chip, anchored below or right, never covers them.
          align: s.kind == BetKind.column
              ? const Alignment(-0.55, 0)
              : const Alignment(0, -0.5),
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
    required this.isLong,
    required this.tokens,
  });

  final TableGeometry geo;
  final ValueNotifier<BetSpot?> preview;
  final ValueNotifier<bool> isLong;
  final RouletteTokens tokens;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([preview, isLong]),
      builder: (_, _) {
        final spot = preview.value;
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
                    '${TableLayout.betName(spot)} · ${spot.payoutRatio} to 1'
                    '${isLong.value ? ' · covers ${spot.pockets.length}' : ''}',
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

/// One 600 ms brightening of the winning number's cell: fades out while the
/// cell scales 1.0 to 1.06 and back. No overshoot.
class _WinPulse extends StatelessWidget {
  const _WinPulse({
    required this.geo,
    required this.animation,
    required this.number,
    required this.tokens,
  });

  final TableGeometry geo;
  final AnimationController animation;
  final int Function() number;
  final RouletteTokens tokens;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      builder: (_, _) {
        if (!animation.isAnimating) return const SizedBox.shrink();
        final t = Curves.easeOut.transform(animation.value);
        return Positioned.fromRect(
          rect: geo.cellRect(number()).deflate(1),
          child: IgnorePointer(
            child: Opacity(
              opacity: 1 - t,
              child: Transform.scale(
                scale: 1 + 0.06 * math.sin(math.pi * t),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: tokens.highlight,
                    borderRadius: BorderRadius.circular(Radii.cell),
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
