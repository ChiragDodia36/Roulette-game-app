import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:roulette_engine/roulette_engine.dart';

import 'casino_chip.dart';

/// Where something sits on screen: its centre and diameter in global points.
typedef Placement = ({Offset center, double diameter});

/// The placement of [box]'s circle of [diameter] centred at [localCenter]
/// (box coordinates), including any scale between the box and the screen.
Placement placementOfBox(RenderBox box, Offset localCenter, double diameter) {
  final center = box.localToGlobal(localCenter);
  final edge = box.localToGlobal(localCenter + Offset(diameter, 0));
  return (center: center, diameter: (edge - center).distance);
}

Placement? _placementOfKey(GlobalKey? key) {
  final box = key?.currentContext?.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize) return null;
  return placementOfBox(box, box.size.center(Offset.zero), box.size.width);
}

/// The table's decorative motion: chips tossed from the rack to a spot and
/// payout chips gliding to the balance. It only draws; the game state never
/// waits on it. The screen owns one, [TableLayout] and [ChipSelector] register
/// their positions with it, and a [GhostLayer] over the screen draws.
class TableFx {
  /// The layer the ghosts are drawn on.
  final GlobalKey<GhostLayerState> layer = GlobalKey<GhostLayerState>();

  /// Marks the balance digits, where payout chips arrive.
  final GlobalKey balance = GlobalKey();

  final Map<int, GlobalKey> _chips = {};

  /// Marks the face of the rack chip of [value], where a toss starts.
  GlobalKey chipKey(int value) => _chips.putIfAbsent(value, () => GlobalKey());

  /// Set by the table: where a chip stack on a spot sits, or null.
  Placement? Function(BetSpot spot)? spotPlacement;

  /// Flight of a tossed chip.
  static const tossDuration = Duration(milliseconds: 280);

  /// The squash when it lands.
  static const landDuration = Duration(milliseconds: 120);

  /// Tosses in the air at once; more taps skip the ghost.
  static const maxTosses = 4;

  /// Glide of a winning stack into the balance.
  static const glideDuration = Duration(milliseconds: 340);

  /// Sink and fade of a losing stack.
  static const sinkDuration = Duration(milliseconds: 200);

  /// Stagger between payout stacks.
  static const payoutStagger = Duration(milliseconds: 40);

  /// Payout stacks animated per kind; the rest just vanish.
  static const maxPayout = 6;

  /// Stacks stay put this long, so the result sheet leaves first.
  static const payoutHold = Duration(milliseconds: 200);

  /// Launches a chip of [value] from the rack to [spot]. Returns false (and
  /// draws nothing) when the positions are unknown or four are in the air.
  bool toss({required int value, required BetSpot spot}) {
    final ghosts = layer.currentState;
    final to = spotPlacement?.call(spot);
    final from = _placementOfKey(_chips[value]);
    if (ghosts == null || to == null || from == null) return false;
    if (ghosts.activeTosses >= maxTosses) return false;
    final a = ghosts.toLocal(from.center);
    final b = ghosts.toLocal(to.center);
    final bow = math.min(24.0, (b - a).distance * 0.12);
    final startScale = from.diameter / to.diameter;
    ghosts.launch(tossDuration, toss: true, (t) {
      final e = Curves.easeOutCubic.transform(t);
      final p = Offset.lerp(a, b, e)! + Offset(0, -bow * math.sin(math.pi * e));
      return _ghost(
        p,
        to.diameter,
        lerpDouble(startScale, 1, e)!,
        1,
        CasinoChip(
          key: const ValueKey('toss-ghost'),
          value: value,
          diameter: to.diameter,
        ),
      );
    });
    return true;
  }

  /// Plays [settlement]'s payout over the table: winning stacks glide into
  /// the balance, losing stacks sink and fade. Nothing for a net-zero round.
  void payout(Settlement settlement) {
    final ghosts = layer.currentState;
    final target = _placementOfKey(balance);
    if (ghosts == null || target == null || settlement.net == 0) return;
    final end = ghosts.toLocal(target.center);
    var winners = 0;
    var losers = 0;
    for (final o in settlement.outcomes) {
      final at = spotPlacement?.call(o.bet.spot);
      if (at == null) continue;
      final start = ghosts.toLocal(at.center);
      final amount = o.bet.amount;
      if (o.won) {
        if (winners >= maxPayout) continue;
        final hold = payoutHold + payoutStagger * winners++;
        final total = hold + glideDuration;
        ghosts.launch(total, (t) {
          final s =
              ((t * total.inMilliseconds - hold.inMilliseconds) /
                      glideDuration.inMilliseconds)
                  .clamp(0.0, 1.0);
          final e = Curves.easeInOutCubic.transform(s);
          return _ghost(
            Offset.lerp(start, end, e)!,
            at.diameter,
            1 - 0.5 * e,
            s < 0.7 ? 1 : 1 - (s - 0.7) / 0.3,
            ChipStack(
              key: const ValueKey('payout-ghost'),
              amount: amount,
              diameter: at.diameter,
            ),
          );
        });
      } else {
        if (losers >= maxPayout) continue;
        final total = payoutHold + sinkDuration;
        losers++;
        ghosts.launch(total, (t) {
          final s =
              ((t * total.inMilliseconds - payoutHold.inMilliseconds) /
                      sinkDuration.inMilliseconds)
                  .clamp(0.0, 1.0);
          final e = Curves.easeOut.transform(s);
          return _ghost(
            start + Offset(0, 6 * e),
            at.diameter,
            1,
            1 - e,
            ChipStack(
              key: const ValueKey('sink-ghost'),
              amount: amount,
              diameter: at.diameter,
            ),
          );
        });
      }
    }
  }

  /// [chip] centred at [center] (layer coordinates), moved and faded with
  /// transform and opacity only so the chip itself is never repainted.
  static Widget _ghost(
    Offset center,
    double diameter,
    double scale,
    double opacity,
    Widget chip,
  ) {
    Widget w = RepaintBoundary(child: chip);
    if (opacity < 1) w = Opacity(opacity: opacity.clamp(0.0, 1.0), child: w);
    return Align(
      alignment: Alignment.topLeft,
      child: Transform.translate(
        offset: center - Offset(diameter / 2, diameter / 2),
        child: Transform.scale(scale: scale, child: w),
      ),
    );
  }
}

class _Ghost {
  _Ghost(this.controller, this.build, this.toss);

  final AnimationController controller;
  final Widget Function(double t) build;
  final bool toss;
  bool disposed = false;

  void dispose() {
    if (disposed) return;
    disposed = true;
    controller.dispose();
  }
}

/// The transparent layer the table's ghost chips fly on. Put it over the
/// whole screen; it never takes touches.
class GhostLayer extends StatefulWidget {
  /// Creates the layer; give it [TableFx.layer] as its key.
  const GhostLayer({super.key});

  @override
  State<GhostLayer> createState() => GhostLayerState();
}

/// State of a [GhostLayer]: runs and removes the ghosts.
class GhostLayerState extends State<GhostLayer> with TickerProviderStateMixin {
  final List<_Ghost> _live = [];
  final List<_Ghost> _retired = [];

  /// Tosses in the air right now.
  int get activeTosses => _live.where((g) => g.toss).length;

  /// Ghosts of any kind on screen right now.
  int get activeCount => _live.length;

  /// A global point in this layer's own coordinates.
  Offset toLocal(Offset global) =>
      (context.findRenderObject()! as RenderBox).globalToLocal(global);

  /// Runs [build] (given 0..1) for [duration] and then removes it.
  void launch(
    Duration duration,
    Widget Function(double t) build, {
    bool toss = false,
  }) {
    final c = AnimationController(vsync: this, duration: duration);
    final g = _Ghost(c, build, toss);
    c.addStatusListener((s) {
      if (s != AnimationStatus.completed || !_live.remove(g)) return;
      _retired.add(g);
      if (mounted) setState(() {});
      // A controller can't be disposed from inside its own notification.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _retired.remove(g);
        g.dispose();
      });
    });
    setState(() => _live.add(g));
    c.forward();
  }

  @override
  void dispose() {
    for (final g in [..._live, ..._retired]) {
      g.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Stack(
      clipBehavior: Clip.none,
      children: [
        for (final g in _live)
          AnimatedBuilder(
            key: ObjectKey(g),
            animation: g.controller,
            builder: (_, _) => g.build(g.controller.value),
          ),
      ],
    ),
  );
}
