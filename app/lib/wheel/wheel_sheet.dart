import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show VelocityTracker;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:roulette_engine/roulette_engine.dart';

import '../fairness/fairness_sheet.dart';
import '../layout/pane_scope.dart';
import '../state/game_controller.dart';
import '../table/table_layout.dart';
import '../theme/tokens.dart';
import 'spin_plan.dart';
import 'wheel_painter.dart';
import '../theme/arrow_text.dart';

const double _sheetRadius = 28;

/// Height of the Next round bar.
const double _pillHeight = 54;

/// Opens the spin sheet for the round [controller] has just committed.
///
/// Call it after `controller.spin()` returned a pocket, or on launch when
/// `controller.needsResume` (pass `resume: true` for the short landing). The
/// sheet animates the wheel, settles the round exactly once, shows the result
/// and closes with "Next round". It can't be dismissed before the round is
/// settled; after that a downward swipe, the scrim, Escape or Back close it
/// like "Next round". The future completes when the sheet closes.
Future<void> showWheelSheet(
  BuildContext context,
  GameController controller, {
  bool resume = false,
}) async {
  final pocket = controller.state.committed!.pocket;
  final rnd = math.Random();
  final reduced = MediaQuery.disableAnimationsOf(context);
  final plan = reduced
      ? SpinPlan.reducedMotion(
          pocket,
          rotorStart: rnd.nextDouble() * 2 * math.pi,
        )
      : resume
      ? SpinPlan.resume(pocket, rotorStart: rnd.nextDouble() * 2 * math.pi)
      : SpinPlan.forPocket(
          pocket,
          rotorStart: rnd.nextDouble() * 2 * math.pi,
          ballStart: rnd.nextDouble() * 2 * math.pi,
        );
  var verify = false;
  await showPaneSheet<void>(
    context,
    sheet: false,
    // The sheet drags itself (below), so the route's own drag is off.
    enableDrag: false,
    builder: (ctx) => _WheelSheet(
      controller: controller,
      plan: plan,
      reduced: reduced,
      onVerify: () => verify = true,
    ),
  );
  // Pulled down or tapped away on the result: the same as "Next round".
  if (controller.state.phase == Phase.settled) controller.nextRound();
  // The Fairness sheet opens on the caller's context once this one is gone.
  if (verify && context.mounted) await showFairnessSheet(context, controller);
}

class _WheelSheet extends StatefulWidget {
  const _WheelSheet({
    required this.controller,
    required this.plan,
    required this.reduced,
    required this.onVerify,
  });

  final GameController controller;
  final SpinPlan plan;
  final bool reduced;

  /// Called when "Verify this spin" is tapped, before the sheet closes.
  final VoidCallback onVerify;

  @override
  State<_WheelSheet> createState() => _WheelSheetState();
}

class _WheelSheetState extends State<_WheelSheet>
    with TickerProviderStateMixin {
  final _t = ValueNotifier<double>(0);
  final _clock = Stopwatch()..start();
  late final Ticker _ticker;
  // Glow ramps 0..1 on capture, then breathes between 1 and 0.75.
  late final AnimationController _glow;
  late final AnimationController _breathe;
  late final AnimationController _confetti;
  List<_Confetto> _pieces = const [];
  late final Listenable _paintTick;
  late final double _rest = restOffsetFor(widget.plan);
  late final String _stake;
  bool _finishing = false; // finishSpin() is called once
  bool _rolling = true; // ball still on the track or hopping
  bool _landed = false;
  int? _lastPocket;
  int _lastTick = -1000;
  Settlement? _settlement;
  bool _failed = false;

  // Pull-down to dismiss, once the result shows. The sheet follows the
  // finger; a flick or a pull past a third of its height closes it, anything
  // less springs back. The result list takes the drag while it is scrolled.
  double _pull = 0;
  bool _listAtTop = true;
  VelocityTracker? _velocity;
  int? _pullPointer; // the pointer that started the pull
  bool _closing = false;
  late final AnimationController _snap;

  @override
  void initState() {
    super.initState();
    final committed = widget.controller.state.committed;
    final bets = committed?.bets ?? const <Bet>[];
    final sum = bets.fold(0, (s, b) => s + b.amount);
    _stake =
        '${bets.length} ${bets.length == 1 ? 'bet' : 'bets'}'
        ' · ${_n(sum)} on the table';
    _snap = AnimationController.unbounded(vsync: this);
    _snap.addListener(() => setState(() => _pull = _snap.value));
    _glow = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _breathe = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    );
    _confetti = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: _confettiMs),
    );
    _glow.addStatusListener((s) {
      if (s == AnimationStatus.completed) _breathe.repeat(reverse: true);
    });
    _paintTick = Listenable.merge([_t, _glow, _breathe]);
    _ticker = createTicker((_) => _onFrame())..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _snap.dispose();
    _glow.dispose();
    _breathe.dispose();
    _confetti.dispose();
    _t.dispose();
    super.dispose();
  }

  void _onFrame() {
    // Wall clock, not frame count: a backgrounded app jumps ahead (R1/R17).
    final plan = widget.plan;
    // Reduce Motion lands within 800 ms, so the result is up inside a second.
    final total = widget.reduced && plan.total > _reducedTotal
        ? _reducedTotal
        : plan.total;
    final t = (_clock.elapsedMicroseconds / total.inMicroseconds).clamp(
      0.0,
      1.0,
    );
    _t.value = t;
    final rolling = !ballCaptured(plan, t);
    if (!widget.reduced && rolling) {
      final pocket = plan.pocketUnderBall(t);
      final ms = _clock.elapsedMilliseconds;
      if (pocket != _lastPocket && ms - _lastTick >= 60) {
        HapticFeedback.selectionClick();
        _lastTick = ms;
      }
      _lastPocket = pocket;
    }
    if (_rolling && !rolling) _land();
    _rolling = rolling;
    if (t >= 1 && !_finishing) {
      _finishing = true;
      _ticker.stop();
      _land();
      _settle();
    }
  }

  /// Closes this sheet's own route, once, and only while it is still the
  /// active top route (Back during the slide has already closed it).
  void _close(ModalRoute<Object?>? route) {
    if (_closing || !mounted || route == null) return;
    if (!route.isActive || !route.isCurrent) return;
    _closing = true;
    Navigator.of(context).pop();
  }

  void _release(double height, {bool cancelled = false}) {
    final v = _velocity?.getVelocity().pixelsPerSecond.dy ?? 0;
    _velocity = null;
    _pullPointer = null;
    if (_pull <= 0 || _closing) return;
    final route = ModalRoute.of(context);
    final close = !cancelled && (v > 700 || _pull > height / 3);
    final to = close ? height : 0.0;
    if (widget.reduced) {
      setState(() => _pull = to);
      if (close) _close(route);
      return;
    }
    _snap
      ..value = _pull
      ..animateTo(
        to,
        duration: Duration(milliseconds: close ? 180 : 260),
        curve: close ? Curves.easeOut : Motion.spring,
      ).whenComplete(() {
        if (close) _close(route);
      });
  }

  void _land() {
    if (_landed) return;
    _landed = true;
    HapticFeedback.mediumImpact();
    if (!widget.reduced) _glow.animateTo(1, curve: Curves.easeOut);
  }

  Future<void> _settle() async {
    await widget.controller.finishSpin();
    if (!mounted) return;
    final s = widget.controller.state;
    final win = s.phase == Phase.settled && (s.lastSettlement?.net ?? 0) > 0;
    setState(() {
      if (s.phase == Phase.settled && s.lastSettlement != null) {
        _settlement = s.lastSettlement;
      } else {
        _failed = true;
      }
      if (win && !widget.reduced) {
        final net = s.lastSettlement!.net;
        _pieces = _makeConfetti(
          40,
          math.Random(s.lastSettlement!.pocket * 1000003 + net),
        );
        _confetti.forward(from: 0);
        HapticFeedback.heavyImpact();
      }
    });
  }

  double get _glowValue => widget.reduced
      ? 1
      : _glow.value * (1 - 0.25 * Curves.easeInOut.transform(_breathe.value));

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final reduced = widget.reduced;
    final dismissible = _settlement != null || _failed;
    final sheet = PopScope(
      canPop: dismissible,
      child: LayoutBuilder(
        builder: (context, box) {
          // Room the text below the wheel needs at the largest text scale, so
          // a short viewport shrinks the wheel instead of overflowing.
          const below = 205.0;
          final wheelH = math.min(
            math.min(box.maxWidth - 2 * Space.l, box.maxHeight * 0.52),
            math.max(120.0, box.maxHeight - 20 - below),
          );
          // While spinning the wheel sits in the middle; when the result
          // arrives it glides up to make room below.
          final done = _settlement != null || _failed;
          // Room for the pointer, which overhangs the wheel by 8pt.
          const clear = 20.0;
          final top = done
              ? clear
              : math.max(
                  clear,
                  math.min(
                    (box.maxHeight - wheelH) / 2 - Space.xxl,
                    box.maxHeight - wheelH - below,
                  ),
                );
          // The wheel shrinks to make room for the result, instantly under
          // reduced motion.
          final glide = reduced ? Duration.zero : Motion.quick;
          final size = done ? wheelH * 0.6 : wheelH;
          final colors = [
            tokens.chip10,
            tokens.chip50,
            tokens.chip500,
            tokens.chip1k,
            tokens.text,
          ];
          final column = Column(
            children: [
              AnimatedContainer(
                duration: glide,
                curve: Motion.spring,
                height: top,
              ),
              AnimatedContainer(
                duration: glide,
                curve: Motion.spring,
                height: size,
                width: size,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: ListenableBuilder(
                        listenable: _paintTick,
                        builder: (_, _) => Semantics(
                          label: 'Roulette wheel',
                          child: CustomPaint(
                            painter: WheelPainter(
                              plan: widget.plan,
                              t: _t.value,
                              tokens: tokens,
                              glow: _glowValue,
                              restOffset: _rest,
                            ),
                          ),
                        ),
                      ),
                    ),
                    // Fixed marker pointing down at the rim.
                    Positioned(
                      top: -8,
                      left: 0,
                      right: 0,
                      child: ExcludeSemantics(
                        child: Center(
                          child: CustomPaint(
                            size: const Size(22, 14),
                            painter: _PointerPainter(color: tokens.text),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  // Clear the home indicator and the rounded screen corners.
                  padding: EdgeInsets.fromLTRB(
                    Space.l,
                    Space.s,
                    Space.l,
                    Space.l + MediaQuery.viewPaddingOf(context).bottom,
                  ),
                  child: AnimatedSwitcher(
                    duration: reduced
                        ? Duration.zero
                        : const Duration(milliseconds: 250),
                    // Out fades first, then in; both pinned to the top so
                    // the two layouts never overlap.
                    switchInCurve: const Interval(0.5, 1),
                    switchOutCurve: const Interval(0.5, 1),
                    layoutBuilder: (current, previous) => Stack(
                      alignment: Alignment.topCenter,
                      clipBehavior: Clip.none,
                      children: [...previous, ?current],
                    ),
                    child: _settlement != null
                        ? _Result(
                            key: const ValueKey('result'),
                            settlement: _settlement!,
                            reduced: reduced,
                            onNext: () {
                              Navigator.of(context).pop();
                              widget.controller.nextRound();
                            },
                            onVerify: () {
                              widget.onVerify();
                              Navigator.of(context).pop();
                              widget.controller.nextRound();
                            },
                          )
                        : _failed
                        ? _Failed(
                            key: const ValueKey('failed'),
                            message: widget.controller.message,
                          )
                        : _Pending(
                            key: const ValueKey('pending'),
                            stake: _stake,
                          ),
                  ),
                ),
              ),
            ],
          );
          final stack = Stack(
            children: [
              column,
              // The grabber shows only once the sheet can be pulled down.
              Positioned(
                top: 6,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    duration: glide,
                    opacity: done ? 1 : 0,
                    child: Center(
                      child: Container(
                        key: const ValueKey('grabber'),
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: tokens.text2.withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (_pieces.isNotEmpty)
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _ConfettiPainter(
                        anim: _confetti,
                        pieces: _pieces,
                        colors: colors,
                      ),
                    ),
                  ),
                ),
            ],
          );
          return NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (n.depth == 0) _listAtTop = n.metrics.pixels <= 0.5;
              return false;
            },
            child: stack,
          );
        },
      ),
    );
    final height = MediaQuery.sizeOf(context).height * 0.88;
    // Raw pointer events: they never fight the list's own scrolling. While
    // spinning, nothing here reacts.
    return Listener(
      onPointerDown: (e) {
        if (!dismissible || _snap.isAnimating || _pullPointer != null) return;
        _pullPointer = e.pointer;
        _velocity = VelocityTracker.withKind(e.kind)
          ..addPosition(e.timeStamp, e.position);
      },
      onPointerMove: (e) {
        final v = _velocity;
        if (v == null || e.pointer != _pullPointer) return;
        v.addPosition(e.timeStamp, e.position);
        final dy = e.delta.dy;
        if (dy > 0 && (_pull > 0 || _listAtTop)) {
          setState(() => _pull += dy);
        } else if (dy < 0 && _pull > 0) {
          setState(() => _pull = math.max(0, _pull + dy));
        }
      },
      onPointerUp: (e) {
        if (e.pointer == _pullPointer) _release(height);
      },
      onPointerCancel: (e) {
        if (e.pointer == _pullPointer) _release(height, cancelled: true);
      },
      child: Transform.translate(
        offset: Offset(0, _pull),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(_sheetRadius),
            ),
          ),
          child: SizedBox(
            height: height,
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.6,
              child: sheet,
            ),
          ),
        ),
      ),
    );
  }
}

/// A small white triangle with softened corners, tip pointing down.
class _PointerPainter extends CustomPainter {
  const _PointerPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(2, 2)
      ..lineTo(size.width - 2, 2)
      ..lineTo(size.width / 2, size.height - 1)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_PointerPainter old) => old.color != color;
}

class _Pending extends StatelessWidget {
  const _Pending({super.key, required this.stake});

  final String stake;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          'No more bets',
          style: TextStyle(
            color: tokens.text,
            fontSize: 20,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: Space.xs),
        Text(stake, style: TypeScale.body.copyWith(color: tokens.text2)),
      ],
    );
  }
}

class _Failed extends StatelessWidget {
  const _Failed({super.key, required this.message});

  final String? message;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          message ?? 'Something went wrong.',
          textAlign: TextAlign.center,
          style: TypeScale.body.copyWith(color: tokens.text),
        ),
        const SizedBox(height: Space.l),
        _PillButton(label: 'Close', onTap: () => Navigator.of(context).pop()),
      ],
    );
  }
}

/// How long the wheel runs under Reduce Motion.
const _reducedTotal = Duration(milliseconds: 800);

/// Timeline of the result reveal, in milliseconds. The lead covers the
/// switcher's fade-in so nothing animates unseen. The number flips through
/// three wheel neighbours and lands (4 steps of 85 ms); the rows cascade in
/// just before it settles. Reduce Motion: one 150 ms cross-fade.
const int _leadMs = 125;
const int _flipStepMs = 85;
const int _flipSteps = 4;
const int _flipMs = _flipStepMs * _flipSteps;
const int _rowsAtMs = _flipMs - 80;
const int _rowMs = 300;
const int _rowStaggerMs = 40;
const int _totalMs = _leadMs + _rowsAtMs + 7 * _rowStaggerMs + _rowMs;
const int _fadeMs = 150;
const int _confettiMs = 1600;

class _Result extends StatefulWidget {
  const _Result({
    super.key,
    required this.settlement,
    required this.reduced,
    required this.onNext,
    required this.onVerify,
  });

  final Settlement settlement;
  final bool reduced;
  final VoidCallback onNext;
  final VoidCallback onVerify;

  @override
  State<_Result> createState() => _ResultState();
}

class _ResultState extends State<_Result> with SingleTickerProviderStateMixin {
  late final AnimationController _clock;

  @override
  void initState() {
    super.initState();
    _clock = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: widget.reduced ? _fadeMs : _totalMs),
      // The reduced fade is already the Reduce Motion version.
      animationBehavior: AnimationBehavior.preserve,
    )..forward();
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  /// Fraction of the timeline for a span starting at [startMs].
  Interval _span(int startMs, int lenMs, [Curve curve = Curves.linear]) =>
      Interval(
        (_leadMs + startMs) / _totalMs,
        (_leadMs + startMs + lenMs) / _totalMs,
        curve: curve,
      );

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final settlement = widget.settlement;
    final pocket = settlement.pocket;
    final net = settlement.net;
    final colour = EuropeanWheel.colorOf(pocket);
    final word = switch (colour) {
      PocketColor.red => 'Red',
      PocketColor.black => 'Black',
      PocketColor.green => 'Green',
    };
    final pillColour = colour == PocketColor.black
        ? tokens.text
        : tokens.pocketColor(pocket);
    // The wheel's neighbours before the winner, in the order the ball passed.
    final at = EuropeanWheel.indexOf(pocket);
    final flip = [
      for (var k = _flipSteps - 1; k >= 1; k--)
        EuropeanWheel.order[(at - k) % EuropeanWheel.pocketCount],
      pocket,
    ];
    const numberStyle = TextStyle(
      fontSize: 72,
      fontWeight: FontWeight.w200,
      height: 1.1,
      fontFeatures: [FontFeature.tabularFigures()],
    );
    final landed = Interval(
      (_leadMs + _flipMs - 120) / _totalMs,
      (_leadMs + _flipMs) / _totalMs,
    );
    Widget netText(int v) => Text(
      v > 0 ? '+${_n(v)}' : (v < 0 ? '−${_n(-v)}' : 'Broke even'),
      style: TextStyle(
        fontSize: 28,
        fontWeight: FontWeight.w300,
        fontFeatures: const [FontFeature.tabularFigures()],
        color: v > 0
            ? tokens.win
            : v < 0
            ? tokens.text2
            : tokens.text,
      ),
    );
    Widget bets() => DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.cardRaised,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          for (var i = 0; i < settlement.outcomes.length; i++)
            _outcomeRow(tokens, i),
        ],
      ),
    );
    final numberRow = Semantics(
      label: 'Result $pocket $word',
      excludeSemantics: true,
      // Wraps, so the pill drops under the number when there's no room.
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: Space.m,
        children: [
          _FlipNumber(
            clock: _clock,
            numbers: flip,
            style: numberStyle.copyWith(color: tokens.text),
            reduced: widget.reduced,
          ),
          AnimatedBuilder(
            animation: _clock,
            builder: (_, child) => Opacity(
              opacity: widget.reduced
                  ? _clock.value
                  : landed.transform(_clock.value),
              child: child,
            ),
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: Space.m,
                vertical: Space.xs,
              ),
              decoration: BoxDecoration(
                color: tokens.pocketColor(pocket).withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                word,
                style: TextStyle(
                  color: pillColour,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
    return Column(
      children: [
        // Everything but the button scrolls, so the button is always in reach.
        Expanded(
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            // Soft fade over the last 16pt so overflow reads as scroll.
            shaderCallback: (b) => LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: const [
                Color(0xFFFFFFFF),
                Color(0xFFFFFFFF),
                Color(0x00FFFFFF),
              ],
              stops: [0, math.max(0.0, 1 - 16 / math.max(b.height, 1)), 1],
            ).createShader(b),
            child: ListView(
              // No bounce: a pull at the top belongs to the sheet.
              physics: const ClampingScrollPhysics(),
              // Room for the last row to scroll clear of the Next round bar.
              padding: const EdgeInsets.only(bottom: 16 + _pillHeight),
              children: [
                Center(child: numberRow),
                Center(
                  child: net > 0 && !widget.reduced
                      ? TweenAnimationBuilder<double>(
                          tween: Tween(begin: 0, end: net.toDouble()),
                          duration: Motion.countUp,
                          curve: Motion.spring,
                          builder: (_, v, _) => netText(v.round()),
                        )
                      : netText(net),
                ),
                Center(
                  child: Text(
                    'Paid ${_n(settlement.totalReturned)} on '
                    '${_n(settlement.totalStaked)} staked',
                    textAlign: TextAlign.center,
                    style: TypeScale.caption.copyWith(color: tokens.text2),
                  ),
                ),
                const SizedBox(height: Space.m),
                if (settlement.outcomes.isNotEmpty) bets(),
                const SizedBox(height: Space.s),
                Center(
                  child: TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(44, 44),
                      foregroundColor: tokens.accent,
                    ),
                    onPressed: widget.onVerify,
                    child: const Text(
                      'Verify this spin',
                      style: TextStyle(fontSize: 15),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: Space.s),
        _PillButton(label: 'Next round', onTap: widget.onNext),
      ],
    );
  }

  Widget _outcomeRow(RouletteTokens tokens, int i) {
    final o = widget.settlement.outcomes[i];
    final rowIn = _span(
      _rowsAtMs + math.min(i, 7) * _rowStaggerMs,
      _rowMs,
      Curves.easeOutCubic,
    );
    return AnimatedBuilder(
      animation: _clock,
      builder: (_, child) {
        // Reduce Motion: a plain fade with the rest of the sheet.
        final v = widget.reduced ? _clock.value : rowIn.transform(_clock.value);
        return Opacity(
          opacity: v.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, widget.reduced ? 0 : 8 * (1 - v)),
            child: child,
          ),
        );
      },
      child: Column(
        children: [
          if (i > 0)
            Padding(
              padding: const EdgeInsets.only(left: 16),
              child: Container(height: 1, color: tokens.line),
            ),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          TableLayout.betName(o.bet.spot),
                          style: TextStyle(color: tokens.text, fontSize: 15),
                        ),
                        if (o.partage)
                          Text(
                            'half back (La Partage)',
                            style: TypeScale.caption.copyWith(
                              color: tokens.text2,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: Space.m),
                  ArrowText(
                    _n(o.bet.amount),
                    _n(o.returned),
                    style: TextStyle(
                      color: o.won ? tokens.win : tokens.text2,
                      fontSize: 15,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The big result number. It flips through [numbers] (wheel neighbours, then
/// the winner) like the balance digits, sliding up one step every 85 ms, and
/// is just the winner once landed. Under Reduce Motion it is the winner from
/// the start, fading in with [clock].
class _FlipNumber extends StatelessWidget {
  const _FlipNumber({
    required this.clock,
    required this.numbers,
    required this.style,
    required this.reduced,
  });

  final Animation<double> clock;
  final List<int> numbers;
  final TextStyle style;
  final bool reduced;

  @override
  Widget build(BuildContext context) {
    final landed = Text('${numbers.last}', style: style);
    if (reduced) return FadeTransition(opacity: clock, child: landed);
    final probe = TextPainter(
      text: TextSpan(text: '${numbers.last}', style: style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final box = probe.size;
    probe.dispose();
    Widget slot(int n, double dy) => OverflowBox(
      maxWidth: double.infinity,
      child: FractionalTranslation(
        translation: Offset(0, dy),
        child: Text('$n', style: style, softWrap: false),
      ),
    );
    return AnimatedBuilder(
      animation: clock,
      child: landed,
      builder: (_, done) {
        final ms = clock.value * _totalMs - _leadMs;
        if (ms >= _flipMs) return done!;
        final k = (ms ~/ _flipStepMs).clamp(0, _flipSteps - 1);
        final p = Curves.easeOutCubic.transform(
          ((ms - k * _flipStepMs) / _flipStepMs).clamp(0.0, 1.0),
        );
        return SizedBox(
          width: box.width,
          height: box.height,
          child: ClipRect(
            clipper: const _VerticalClip(),
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (k > 0) slot(numbers[k - 1], -p),
                slot(numbers[k], 1 - p),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Clips to the box's height but not its width, so a two-digit neighbour
/// slides through a one-digit slot.
class _VerticalClip extends CustomClipper<Rect> {
  const _VerticalClip();

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(-size.width * 2, 0, size.width * 3, size.height);

  @override
  bool shouldReclip(_VerticalClip old) => false;
}

/// One confetto: a small rounded rectangle or circle that falls and drifts.
class _Confetto {
  const _Confetto({
    required this.x,
    required this.delay,
    required this.drift,
    required this.phase,
    required this.spin,
    required this.size,
    required this.colour,
    required this.round,
  });

  final double x; // 0..1 across the sheet
  final double delay; // 0..0.3 of the timeline
  final double drift; // sideways amplitude, px
  final double phase;
  final double spin; // radians over the fall
  final double size;
  final int colour; // index into the confetti colours
  final bool round;
}

List<_Confetto> _makeConfetti(int count, math.Random rnd) => List.generate(
  count,
  (_) => _Confetto(
    x: rnd.nextDouble(),
    delay: rnd.nextDouble() * 0.3,
    drift: 12 + rnd.nextDouble() * 28,
    phase: rnd.nextDouble() * 2 * math.pi,
    spin: (rnd.nextDouble() - 0.5) * 10,
    size: 5 + rnd.nextDouble() * 5,
    colour: rnd.nextInt(5),
    round: rnd.nextInt(3) == 0,
  ),
);

/// Pastel confetti falling over the whole sheet, driven by [anim].
class _ConfettiPainter extends CustomPainter {
  _ConfettiPainter({
    required this.anim,
    required this.pieces,
    required this.colors,
  }) : super(repaint: anim);

  final Animation<double> anim;
  final List<_Confetto> pieces;
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    final p = anim.value;
    if (p <= 0 || p >= 1) return;
    for (final c in pieces) {
      final q = ((p - c.delay) / (1 - c.delay)).clamp(0.0, 1.0);
      if (q <= 0) continue;
      final y = -16 + (size.height * 0.85 + 32) * Curves.easeIn.transform(q);
      final x = c.x * size.width + c.drift * math.sin(q * 6 + c.phase);
      final alpha = q > 0.75 ? (1 - q) / 0.25 : 1.0;
      final paint = Paint()..color = colors[c.colour].withValues(alpha: alpha);
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(c.spin * q);
      if (c.round) {
        canvas.drawCircle(Offset.zero, c.size / 2, paint);
      } else {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset.zero,
              width: c.size,
              height: c.size * 1.7,
            ),
            const Radius.circular(2),
          ),
          paint,
        );
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ConfettiPainter old) =>
      old.pieces != pieces || old.colors != colors;
}

/// Full-width pastel pill with a press scale.
class _PillButton extends StatefulWidget {
  const _PillButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  State<_PillButton> createState() => _PillButtonState();
}

class _PillButtonState extends State<_PillButton> {
  bool _down = false;
  bool _focused = false;

  void _set(bool v) => setState(() => _down = v);

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Semantics(
      button: true,
      label: widget.label,
      excludeSemantics: true,
      onTap: widget.onTap,
      child: FocusableActionDetector(
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => _set(true),
          onTapUp: (_) => _set(false),
          onTapCancel: () => _set(false),
          onTap: widget.onTap,
          child: AnimatedScale(
            scale: _down && !MediaQuery.disableAnimationsOf(context) ? 0.97 : 1,
            duration: const Duration(milliseconds: 90),
            curve: Curves.easeOut,
            child: Container(
              width: double.infinity,
              height: _pillHeight,
              alignment: Alignment.center,
              foregroundDecoration: _focused
                  ? BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: tokens.text, width: 2),
                    )
                  : null,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                gradient: LinearGradient(
                  colors: [tokens.accent, tokens.accentEnd],
                ),
              ),
              child: Text(
                widget.label,
                style: TextStyle(
                  color: tokens.ink,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Thousands separators, matching the table.
String _n(int v) {
  final s = v.abs().toString();
  final b = StringBuffer(v < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}
