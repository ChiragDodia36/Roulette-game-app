import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:roulette_engine/roulette_engine.dart';

import '../theme/tokens.dart';

/// Groups digits with commas: 175000 becomes 175,000.
String _n(int v) =>
    v.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

/// What the [RoundCapsule] is telling the player right now.
enum CapsuleMode {
  /// Betting is open and nothing is on the table: the last result.
  idle,

  /// The auto-spin countdown is running.
  countdown,

  /// A spin is under way.
  spinning,

  /// A round just ended: its result and net.
  result,
}

/// The round capsule: one pill whose content and width morph between the
/// last result, the betting countdown, "No more bets" and a round summary.
class RoundCapsule extends StatelessWidget {
  /// Creates the capsule.
  ///
  /// [lastResult] is the newest history entry (null when there is none).
  /// [secondsLeft] and [progress] describe the countdown. [net] is the
  /// round's net chips in [CapsuleMode.result].
  const RoundCapsule({
    super.key,
    required this.mode,
    required this.lastResult,
    required this.secondsLeft,
    required this.progress,
    required this.net,
    required this.onTap,
    this.liveProgress,
  });

  /// Which message to show.
  final CapsuleMode mode;

  /// Newest winning pocket, if any.
  final int? lastResult;

  /// Whole seconds before the table spins on its own.
  final int secondsLeft;

  /// Fraction of the betting window left, 1 down to 0.
  final double progress;

  /// When set, the ring follows this instead of [progress], repainting only
  /// the ring on every frame the value changes.
  final ValueListenable<double>? liveProgress;

  /// Net chips of the round just played.
  final int net;

  /// Called on tap; null when there is no history to open.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final body = switch (mode) {
      CapsuleMode.spinning => _text('No more bets', t),
      CapsuleMode.countdown => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          RepaintBoundary(
            child: SizedBox.square(
              dimension: 14,
              child: CustomPaint(
                painter: _RingPainter(
                  progress: progress,
                  live: liveProgress,
                  color: t.accent,
                  track: t.line,
                ),
              ),
            ),
          ),
          const SizedBox(width: Space.s),
          _text('Bets close in $secondsLeft', t),
        ],
      ),
      CapsuleMode.result => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Dot(lastResult ?? 0, 10),
          const SizedBox(width: Space.s),
          Text.rich(
            TextSpan(
              style: TypeScale.caption.copyWith(fontSize: 15, color: t.text),
              children: [
                TextSpan(text: '${lastResult ?? 0} · '),
                if (net > 0)
                  TextSpan(
                    text: '+${_n(net)}',
                    style: TextStyle(color: t.win),
                  )
                else if (net < 0)
                  TextSpan(
                    text: '−${_n(-net)}',
                    style: TextStyle(color: t.text2),
                  )
                else
                  TextSpan(
                    text: '±0',
                    style: TextStyle(color: t.text2),
                  ),
              ],
            ),
            maxLines: 1,
            softWrap: false,
          ),
        ],
      ),
      CapsuleMode.idle =>
        lastResult == null
            ? _text('No spins yet', t, dim: true)
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _Dot(lastResult!, 10),
                  const SizedBox(width: Space.s),
                  _text('$lastResult · last spin', t),
                ],
              ),
    };
    final label = switch (mode) {
      CapsuleMode.spinning => 'No more bets',
      CapsuleMode.countdown => 'Bets close in $secondsLeft seconds',
      CapsuleMode.result =>
        'Result $lastResult, ${net > 0
            ? 'won ${_n(net)}'
            : net < 0
            ? 'lost ${_n(-net)}'
            : 'broke even'}',
      CapsuleMode.idle =>
        lastResult == null
            ? 'No spins yet'
            : 'Last spin $lastResult ${EuropeanWheel.colorOf(lastResult!).name}',
    };
    return Semantics(
      button: onTap != null,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Align(
            alignment: Alignment.centerLeft,
            widthFactor: 1,
            child: _maybeAnimated(
              reduced,
              _FocusOutline(
                onTap: onTap,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: t.surface,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: SizedBox(
                    height: 36,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Center(
                        widthFactor: 1,
                        child: _Pulse(
                          // The last three seconds, never under Reduce Motion.
                          active:
                              !reduced &&
                              mode == CapsuleMode.countdown &&
                              secondsLeft >= 1 &&
                              secondsLeft <= 3,
                          child: AnimatedSwitcher(
                            duration: reduced
                                ? Duration.zero
                                : const Duration(milliseconds: 200),
                            child: KeyedSubtree(
                              key: ValueKey(mode),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: body,
                              ),
                            ),
                          ),
                        ),
                      ),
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

  // A zero-length AnimatedSize re-dirties its own layout, so skip it when
  // motion is reduced.
  Widget _maybeAnimated(bool reduced, Widget child) => reduced
      ? child
      : AnimatedSize(
          duration: const Duration(milliseconds: 300),
          curve: const _CriticallyDamped(),
          alignment: Alignment.centerLeft,
          child: child,
        );

  Widget _text(String s, RouletteTokens t, {bool dim = false}) => Text(
    s,
    maxLines: 1,
    softWrap: false,
    style: TypeScale.caption.copyWith(
      fontSize: 15,
      color: dim ? t.text2 : t.text,
    ),
  );
}

/// A critically damped spring's response, normalised to end at exactly 1: no
/// overshoot, settled (within 1%) at the end of a 300 ms morph.
class _CriticallyDamped extends Curve {
  const _CriticallyDamped();

  static const _w = 22.0; // natural frequency, rad/s

  static double _x(double s) => 1 - (1 + _w * s) * math.exp(-_w * s);

  @override
  double transformInternal(double t) => _x(t * 0.3) / _x(0.3);
}

/// Dips its child to 70% and back every 600 ms while [active].
class _Pulse extends StatefulWidget {
  const _Pulse({required this.active, required this.child});

  final bool active;
  final Widget child;

  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  );
  late final Animation<double> _opacity = _c.drive(_Dip());

  @override
  void initState() {
    super.initState();
    if (widget.active) _c.repeat();
  }

  @override
  void didUpdateWidget(_Pulse old) {
    super.didUpdateWidget(old);
    if (widget.active == old.active) return;
    if (widget.active) {
      _c.repeat();
    } else {
      _c.reset();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    key: const ValueKey('capsule-pulse'),
    opacity: _opacity,
    child: widget.child,
  );
}

/// 1 down to 0.7 and back along a sine over one cycle.
class _Dip extends Animatable<double> {
  @override
  double transform(double t) => 1 - 0.3 * math.sin(math.pi * t);
}

/// The countdown ring: a track and an arc that drains clockwise from 12.
class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.progress,
    required this.live,
    required this.color,
    required this.track,
  }) : super(repaint: live);

  final double progress;
  final ValueListenable<double>? live;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final p = (live?.value ?? progress).clamp(0.0, 1.0);
    final rect = (Offset.zero & size).deflate(1);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawArc(rect, 0, 2 * math.pi, false, stroke..color = track);
    if (p > 0) {
      canvas.drawArc(
        rect,
        -math.pi / 2,
        2 * math.pi * p,
        false,
        stroke
          ..color = color
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress ||
      old.live != live ||
      old.color != color ||
      old.track != track;
}

/// Makes the capsule keyboard focusable and activatable (Enter or Space) when
/// [onTap] is set, with a 2 pt white outline while focused.
class _FocusOutline extends StatefulWidget {
  const _FocusOutline({required this.onTap, required this.child});

  final VoidCallback? onTap;
  final Widget child;

  @override
  State<_FocusOutline> createState() => _FocusOutlineState();
}

class _FocusOutlineState extends State<_FocusOutline> {
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    return FocusableActionDetector(
      enabled: widget.onTap != null,
      onShowFocusHighlight: (v) => setState(() => _focus = v),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onTap?.call();
            return null;
          },
        ),
      },
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          border: _focus
              ? Border.all(
                  color: context.tokens.text,
                  width: 2,
                  strokeAlign: BorderSide.strokeAlignOutside,
                )
              : null,
        ),
        child: widget.child,
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot(this.number, this.size, {this.ring = false, this.label = false});

  final int number;
  final double size;
  final bool ring;
  final bool label;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: t.pocketColor(number),
        border: ring ? Border.all(color: t.text, width: 1.5) : null,
      ),
      child: label
          ? Text(
              '$number',
              style: TypeScale.caption.copyWith(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: t.text,
              ),
            )
          : null,
    );
  }
}

/// The last 20 results as flat dots, newest first (newest ringed in white).
class ResultStrip extends StatelessWidget {
  /// Creates the strip for [history] (newest first).
  const ResultStrip({super.key, required this.history});

  /// Winning pockets, newest first.
  final List<int> history;

  @override
  Widget build(BuildContext context) {
    final shown = history.take(20).toList();
    final label = shown
        .map((n) => '$n ${EuropeanWheel.colorOf(n).name}')
        .join(', ');
    return Semantics(
      label: 'Last results: $label',
      excludeSemantics: true,
      child: Wrap(
        spacing: Space.xs + 2,
        runSpacing: Space.xs + 2,
        children: [
          for (var i = 0; i < shown.length; i++)
            _Dot(shown[i], 26, ring: i == 0, label: true),
        ],
      ),
    );
  }
}
