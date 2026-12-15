import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:roulette_engine/roulette_engine.dart';

import '../state/game_controller.dart';
import '../theme/tokens.dart';
import 'casino_chip.dart';
import 'guide_glow.dart';
import 'table_fx.dart';
import 'table_geometry.dart';

/// The touch-driven betting table: number grid, rail, outside strips and the
/// chips on it (ARCHITECTURE.md §8, §10 and DECISIONS D5).
///
/// Pressing previews the bet under the finger, sliding follows it, lifting
/// places one chip, and sliding off the table cancels.
class TableLayout extends StatefulWidget {
  /// Creates the table for [controller].
  const TableLayout({
    super.key,
    required this.controller,
    this.onPressChanged,
    this.fx,
    this.guideSpot,
  });

  /// The spot the first-bet guide points at (a soft glow), or null.
  final BetSpot? guideSpot;

  /// Where chip toss and payout ghosts are drawn; null draws none.
  final TableFx? fx;

  /// Called with true when a finger goes down on the table and false when it
  /// lifts or is cancelled. The screen pauses its countdown meanwhile.
  final ValueChanged<bool>? onPressChanged;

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

  /// How a screen reader says [spot]: "Split 17 and 20", "Street 16 to 18",
  /// "Corner 13, 14, 16, 17". Other spots read as in [betName].
  static String spokenName(BetSpot spot) {
    final p = spot.pockets;
    return switch (spot.kind) {
      BetKind.split => 'Split ${p.first} and ${p.last}',
      BetKind.street => 'Street ${p.first} to ${p.last}',
      BetKind.sixLine => 'Six line ${p.first} to ${p.last}',
      BetKind.trio => 'Trio ${p.join(', ')}',
      BetKind.corner => 'Corner ${p.join(', ')}',
      BetKind.firstFour => 'First four ${p.join(', ')}',
      _ => betName(spot),
    };
  }

  /// Every line bet that covers number [n] (splits, street, corners, six
  /// lines, trios, first four), from the engine's own spot list.
  static List<BetSpot> lineBetsOn(int n) => [
    for (final s in BetSpot.allSpots())
      if (s.kind != BetKind.straight && s.isInside && s.pockets.contains(n)) s,
  ];

  @override
  State<TableLayout> createState() => _TableLayoutState();
}

String _grouped(int v) =>
    v.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

const double _cellRadius = 10;

class _TableLayoutState extends State<TableLayout>
    with SingleTickerProviderStateMixin {
  /// The spot under the finger, or null. Only the overlay listens to it.
  final ValueNotifier<BetSpot?> _preview = ValueNotifier(null);
  int? _pointer;
  TableGeometry? _geo;

  /// Press position and the 500 ms long-press timer (preview only, no bet).
  Offset _downAt = Offset.zero;
  bool _dragged = false;
  Timer? _longTimer;
  final ValueNotifier<bool> _long = ValueNotifier(false);

  /// One-shot highlight on the winning cell after a winning round.
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
  );
  Object? _seenSettlement;
  int _pulseNumber = 0;

  /// The table's own coordinate space, for placing ghosts.
  final GlobalKey _tableKey = GlobalKey();

  /// Spots a chip was just tossed to: their real stacks wait for the ghost.
  /// Cleared once the frame that reads it is out.
  final Set<BetSpot> _tossed = {};

  GameController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _seenSettlement = _c.state.lastSettlement;
    _c.addListener(_onChange);
    widget.fx?.spotPlacement = _placementOf;
  }

  @override
  void dispose() {
    final fx = widget.fx;
    if (fx != null && fx.spotPlacement == _placementOf) {
      fx.spotPlacement = null;
    }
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
    widget.onPressChanged?.call(true);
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
    // A long drag is a scroll, never a bet: drop the spot. Twice the slop
    // leaves room to slide onto a neighbouring line (half a cell).
    if (_dragged || (e.localPosition - _downAt).distance > 2 * kTouchSlop) {
      _dragged = true;
      _preview.value = null;
      return;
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

  /// Chip diameter on a spot, in table points.
  double _chipDiameter(TableGeometry geo) =>
      math.max(24.0, math.min(geo.cellH, geo.cellW) * 0.72);

  Placement? _placementOf(BetSpot spot) {
    final geo = _geo;
    final box = _tableKey.currentContext?.findRenderObject();
    if (geo == null || box is! RenderBox || !box.attached || !box.hasSize) {
      return null;
    }
    return placementOfBox(box, geo.anchorOf(spot), _chipDiameter(geo));
  }

  /// Flies a chip from the rack to [spot]. The stack there is already in the
  /// controller; it only waits to be drawn until the ghost lands.
  void _toss(BetSpot spot) {
    final fx = widget.fx;
    if (fx == null || MediaQuery.disableAnimationsOf(context)) return;
    if (!fx.toss(value: _c.selectedChip, spot: spot)) return;
    if (_tossed.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _tossed.clear());
    }
    _tossed.add(spot);
  }

  void _place(BetSpot spot) {
    final before = _c.state.table.total;
    _c.place(spot);
    final added = _c.state.table.total - before;
    if (added <= 0) return;
    _toss(spot);
    HapticFeedback.selectionClick();
    if (MediaQuery.accessibleNavigationOf(context)) {
      final name = TableLayout.spokenName(spot);
      final avail = _c.state.available < 0 ? 0 : _c.state.available;
      SemanticsService.sendAnnouncement(
        View.of(context),
        '${_grouped(added)} on ${name[0].toLowerCase()}${name.substring(1)}. '
        '${_grouped(avail)} available.',
        TextDirection.ltr,
      );
    }
  }

  void _cancel(PointerCancelEvent e) {
    if (e.pointer == _pointer) _end();
  }

  void _end() {
    if (_pointer != null) widget.onPressChanged?.call(false);
    _pointer = null;
    _dragged = false;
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
            key: _tableKey,
            size: geo.size,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                // The card behind the table; the screen leaves 10 pt around it.
                Positioned.fromRect(
                  rect: (Offset.zero & geo.size).inflate(10),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.surface,
                      borderRadius: BorderRadius.circular(24),
                    ),
                  ),
                ),
                ..._grid(geo, tokens),
                _Highlight(geo: geo, preview: _preview, tokens: tokens),
                if (widget.guideSpot case final g?)
                  Positioned.fromRect(
                    key: const Key('guide-spot'),
                    rect:
                        (g.isInside
                                ? geo.cellRect(g.pockets.first)
                                : geo.rectOfOutside(g))
                            .deflate(1.5),
                    child: const GuideGlow(radius: _cellRadius),
                  ),
                ListenableBuilder(
                  listenable: _c,
                  builder: (_, _) => Stack(
                    clipBehavior: Clip.none,
                    children: [
                      // After lock the table is empty; keep showing the
                      // committed chips until the next round.
                      // One chip per spot, so the keys are unique.
                      for (final e in _perSpot(
                        _c.state.committed?.bets ?? _c.state.table.bets,
                      ).entries)
                        _chip(geo, tokens, e.key, e.value),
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
          alignment: Alignment.topCenter,
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: table,
          ),
        );
      },
    );
  }

  Widget _chip(TableGeometry geo, RouletteTokens t, BetSpot spot, int amount) {
    final d = _chipDiameter(geo);
    final a = geo.anchorOf(spot);
    return Positioned(
      key: ValueKey(spot.id),
      left: a.dx - d / 2,
      top: a.dy - d / 2,
      width: d,
      height: d,
      child: IgnorePointer(
        child: _StackChip(
          amount: amount,
          diameter: d,
          landAfter: _tossed.contains(spot) ? TableFx.tossDuration : null,
        ),
      ),
    );
  }

  static Map<BetSpot, int> _perSpot(List<Bet> bets) {
    final m = <BetSpot, int>{};
    for (final b in bets) {
      m[b.spot] = (m[b.spot] ?? 0) + b.amount;
    }
    return m;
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
      Decoration decoration,
      Widget label, {
      Key? key,
      required BetSpot spot,
      required String name,
      Alignment align = Alignment.center,
      Alignment? betAlign,
      List<BetSpot> lines = const [],
    }) => Positioned.fromRect(
      key: key,
      rect: r.deflate(1.5),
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
            // Line bets can't be aimed at with a screen reader, so every
            // number offers the ones it is part of.
            customSemanticsActions: _canBet && lines.isNotEmpty
                ? {
                    for (final l in lines)
                      CustomSemanticsAction(
                        label: TableLayout.spokenName(l),
                      ): () =>
                          _place(l),
                  }
                : null,
            child: DecoratedBox(
              decoration: decoration,
              child: AnimatedAlign(
                alignment: on > 0 ? (betAlign ?? align) : align,
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 150),
                curve: Curves.easeOut,
                child: FittedBox(fit: BoxFit.scaleDown, child: label),
              ),
            ),
          );
        },
      ),
    );

    Widget text(String s, TextStyle style) =>
        Text(s, style: style.copyWith(color: t.text));
    // One fixed size for every outside label, so Black is never smaller
    // than Red; the cell's FittedBox only steps in at extreme widths.
    final body = TypeScale.body.copyWith(
      fontSize: 14,
      fontWeight: FontWeight.w500,
    );
    final numStyle = TypeScale.gridNumber.copyWith(fontWeight: FontWeight.w500);
    // Increase Contrast outlines every cell so the grid reads without colour.
    final outline = MediaQuery.highContrastOf(context)
        ? Border.all(color: t.text, width: 1)
        : null;
    BoxDecoration pocket(int n) {
      final c = t.pocketColor(n);
      return BoxDecoration(
        color: c,
        borderRadius: BorderRadius.circular(_cellRadius),
        border: outline,
      );
    }

    final outside = BoxDecoration(
      color: t.cardRaised,
      borderRadius: BorderRadius.circular(_cellRadius),
      border: outline,
    );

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
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: swatch,
              shape: BoxShape.circle,
              border: Border.all(color: t.text.withValues(alpha: 0.35)),
            ),
          ),
          const SizedBox(width: Space.s - 2),
          text(name, body),
        ],
      );
    }

    return [
      // Street rail: a quiet strip with a chevron per row.
      Positioned.fromRect(
        rect: geo.railRect.deflate(1.5),
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: t.cardRaised,
              borderRadius: BorderRadius.circular(_cellRadius),
            ),
            child: Column(
              children: [
                for (var i = 0; i < 12; i++)
                  Expanded(
                    child: Center(
                      child: Text(
                        '›',
                        style: TextStyle(
                          fontSize: 10,
                          height: 1,
                          color: t.text2.withValues(alpha: 0.8),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      for (var n = 0; n <= 36; n++)
        cell(
          geo.cellRect(n),
          pocket(n),
          text('$n', numStyle),
          key: Key('cell-$n'),
          spot: BetSpot.straight(n),
          name: n == 0 ? 'Zero' : '$n, ${EuropeanWheel.colorOf(n).name}',
          lines: TableLayout.lineBetsOn(n),
          // Make room for the chip, anchored right of centre.
          betAlign: n == 0 ? null : const Alignment(-0.5, 0),
        ),
      for (final s in TableGeometry.outsideSpots)
        cell(
          geo.rectOfOutside(s),
          outside,
          MediaQuery.withNoTextScaling(child: outsideLabel(s)),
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
          child: TweenAnimationBuilder<double>(
            key: ValueKey(spot.id),
            tween: Tween(begin: 0, end: 1),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 80),
            builder: (_, o, child) => Opacity(opacity: o, child: child),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                for (final r in rects)
                  Positioned.fromRect(
                    rect: r.deflate(1.5),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: tokens.highlight,
                        borderRadius: BorderRadius.circular(_cellRadius),
                        border: Border.all(
                          color: tokens.text.withValues(alpha: 0.6),
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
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

/// One 800 ms white outline on the winning number's cell, fading out.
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
          rect: geo.cellRect(number()).deflate(1.5),
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(_cellRadius),
                border: Border.all(
                  color: tokens.text.withValues(alpha: 1 - t),
                  width: 2,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The chips on one spot. A new stack pops in (or, after a toss, appears as
/// the ghost lands); a deeper stack squashes 1.08 to 1 and ticks its label.
class _StackChip extends StatefulWidget {
  const _StackChip({
    required this.amount,
    required this.diameter,
    required this.landAfter,
  });

  final int amount;
  final double diameter;

  /// Flight time of the ghost this stack waits for, or null when none flies.
  final Duration? landAfter;

  @override
  State<_StackChip> createState() => _StackChipState();
}

class _StackChipState extends State<_StackChip>
    with SingleTickerProviderStateMixin {
  static const _popMs = 220;
  static final _land = TableFx.landDuration.inMilliseconds;

  late final AnimationController _a = AnimationController(vsync: this);

  /// What the running animation does, in ms from its start.
  int _totalMs = 1;
  int _waitMs = 0;
  bool _hidden = false; // invisible until the ghost lands
  bool _pop = false; // a fresh stack scales in instead of squashing

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The media query can't be read in initState.
    if (_started) return;
    _started = true;
    _start(isNew: true);
  }

  @override
  void didUpdateWidget(_StackChip old) {
    super.didUpdateWidget(old);
    if (old.amount != widget.amount) _start(isNew: false);
  }

  void _start({required bool isNew}) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _a.value = 1;
      _waitMs = 0;
      _totalMs = 1;
      _hidden = false;
      _pop = false;
      return;
    }
    // A landing still outstanding from an earlier toss keeps the stack
    // waiting (and hidden): the latest pending landing wins.
    final ms = _a.value * _totalMs;
    final pending = _a.isAnimating && ms < _waitMs;
    final left = pending ? (_waitMs - ms).ceil() : 0;
    final wait = math.max(widget.landAfter?.inMilliseconds ?? 0, left);
    _waitMs = wait;
    _hidden = (isNew || (pending && _hidden)) && wait > 0;
    _pop = isNew && wait == 0;
    _totalMs = _pop ? _popMs : wait + _land;
    _a.duration = Duration(milliseconds: _totalMs);
    _a.forward(from: 0);
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return AnimatedBuilder(
      animation: _a,
      builder: (_, _) {
        final ms = _a.value * _totalMs;
        var scale = 1.0;
        var opacity = 1.0;
        if (_pop) {
          final p = Curves.easeOutBack.transform(_a.value);
          scale = 0.6 + 0.4 * p;
          opacity = p.clamp(0.0, 1.0);
        } else if (ms < _waitMs) {
          opacity = _hidden ? 0 : 1;
        } else if (_a.isAnimating) {
          final s = ((ms - _waitMs) / _land).clamp(0.0, 1.0);
          scale = 1 + 0.08 * (1 - Curves.easeOut.transform(s));
        }
        Widget w = Transform.scale(
          scale: scale,
          child: ChipStack(
            amount: widget.amount,
            diameter: widget.diameter,
            shadowScale: scale,
            tick: !reduced,
          ),
        );
        if (opacity < 1) w = Opacity(opacity: opacity, child: w);
        return w;
      },
    );
  }
}
