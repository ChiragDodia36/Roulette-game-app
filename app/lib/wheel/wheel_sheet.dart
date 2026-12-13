import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:roulette_engine/roulette_engine.dart';

import '../state/game_controller.dart';
import '../table/table_layout.dart';
import '../theme/tokens.dart';
import 'spin_plan.dart';
import 'wheel_painter.dart';

/// Opens the spin sheet for the round [controller] has just committed.
///
/// Call it after `controller.spin()` returned a pocket, or on launch when
/// `controller.needsResume` (pass `resume: true` for the short landing). The
/// sheet animates the wheel, settles the round exactly once, shows the result
/// and closes with "Next round". It can't be dismissed before the round is
/// settled. The future completes when the sheet closes.
Future<void> showWheelSheet(
  BuildContext context,
  GameController controller, {
  bool resume = false,
}) {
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
      : MediaQuery.disableAnimationsOf(context)
      ? SpinPlan.reducedMotion(
          pocket,
          rotorStart: rnd.nextDouble() * 2 * math.pi,
        )
      : SpinPlan.forPocket(
          pocket,
          rotorStart: rnd.nextDouble() * 2 * math.pi,
          ballStart: rnd.nextDouble() * 2 * math.pi,
        );
  final tokens = context.tokens;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    isDismissible: false,
    enableDrag: false,
    useSafeArea: true,
    backgroundColor: tokens.surface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.sheet)),
    ),
    builder: (ctx) => SizedBox(
      height: MediaQuery.sizeOf(ctx).height * 0.88,
      child: _WheelSheet(controller: controller, plan: plan, reduced: reduced),
    ),
  );
}

class _WheelSheet extends StatefulWidget {
  const _WheelSheet({
    required this.controller,
    required this.plan,
    required this.reduced,
  });

  final GameController controller;
  final SpinPlan plan;
  final bool reduced;

  @override
  State<_WheelSheet> createState() => _WheelSheetState();
}

class _WheelSheetState extends State<_WheelSheet>
    with SingleTickerProviderStateMixin {
  final _t = ValueNotifier<double>(0);
  final _clock = Stopwatch()..start();
  late final Ticker _ticker;
  late final String _commitment;
  bool _finishing = false; // finishSpin() is called once
  bool _rolling = true; // ball still on the track or hopping
  bool _landed = false;
  int? _lastPocket;
  int _lastTick = -1000;
  Settlement? _settlement;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _commitment = widget.controller.state.committed?.commitment ?? '';
    _ticker = createTicker((_) => _onFrame())..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _t.dispose();
    super.dispose();
  }

  void _onFrame() {
    // Wall clock, not frame count: a backgrounded app jumps ahead (R1/R17).
    final plan = widget.plan;
    final t = (_clock.elapsedMicroseconds / plan.total.inMicroseconds).clamp(
      0.0,
      1.0,
    );
    _t.value = t;
    final rolling = plan.ballRadius(t) > 0.7201;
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

  void _land() {
    if (_landed) return;
    _landed = true;
    HapticFeedback.mediumImpact();
  }

  Future<void> _settle() async {
    await widget.controller.finishSpin();
    if (!mounted) return;
    final s = widget.controller.state;
    setState(() {
      if (s.phase == Phase.settled && s.lastSettlement != null) {
        _settlement = s.lastSettlement;
      } else {
        _failed = true;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final reduced = widget.reduced;
    return PopScope(
      canPop: _settlement != null || _failed,
      child: LayoutBuilder(
        builder: (context, box) {
          final wheelH = math.min(box.maxWidth * 0.68, box.maxHeight * 0.46);
          // While spinning the wheel sits in the middle; when the result
          // arrives it glides up to make room below.
          final top = _settlement != null || _failed
              ? Space.l
              : math.max(Space.l, (box.maxHeight - wheelH) / 2 - Space.xxl);
          return Column(
            children: [
              AnimatedContainer(
                duration: Motion.quick,
                curve: Motion.spring,
                height: top,
              ),
              SizedBox(
                height: wheelH,
                width: double.infinity,
                child: ValueListenableBuilder<double>(
                  valueListenable: _t,
                  builder: (_, t, _) => Semantics(
                    label: 'Roulette wheel',
                    child: CustomPaint(
                      painter: WheelPainter(
                        plan: widget.plan,
                        t: t,
                        tokens: tokens,
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    Space.l,
                    Space.s,
                    Space.l,
                    Space.l,
                  ),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 250),
                    child: _settlement != null
                        ? _Result(
                            key: const ValueKey('result'),
                            settlement: _settlement!,
                            reduced: reduced,
                            onNext: () {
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
                            commitment: _commitment,
                          ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

String _short(String hex) => hex.length <= 9
    ? hex
    : '${hex.substring(0, 4)}…${hex.substring(hex.length - 4)}';

class _Pending extends StatelessWidget {
  const _Pending({super.key, required this.commitment});

  final String commitment;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          'Spinning…',
          style: TypeScale.sheetTitle.copyWith(color: tokens.text),
        ),
        const SizedBox(height: Space.s),
        Text(
          'Committed ${_short(commitment)}',
          style: TypeScale.caption.copyWith(color: tokens.text2),
        ),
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
        _WideButton(label: 'Close', onTap: () => Navigator.of(context).pop()),
      ],
    );
  }
}

class _Result extends StatelessWidget {
  const _Result({
    super.key,
    required this.settlement,
    required this.reduced,
    required this.onNext,
  });

  final Settlement settlement;
  final bool reduced;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final pocket = settlement.pocket;
    final net = settlement.net;
    final word = switch (EuropeanWheel.colorOf(pocket)) {
      PocketColor.red => 'Red',
      PocketColor.black => 'Black',
      PocketColor.green => 'Green',
    };
    Widget netText(int v) => Text(
      v > 0 ? '+${_n(v)}' : (v < 0 ? '−${_n(-v)}' : 'Even'),
      style: TypeScale.sheetTitle.copyWith(
        color: v < 0 ? tokens.text2 : tokens.text,
      ),
    );
    return Column(
      children: [
        Semantics(
          label: 'Result $pocket $word',
          excludeSemantics: true,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: tokens.pocketColor(pocket),
                  border: Border.all(color: tokens.text2, width: 1),
                ),
              ),
              const SizedBox(width: Space.s),
              Text(
                '$pocket',
                style: TypeScale.balance.copyWith(color: tokens.text),
              ),
              const SizedBox(width: Space.s),
              Text(
                word,
                style: TypeScale.sheetTitle.copyWith(color: tokens.text),
              ),
            ],
          ),
        ),
        const SizedBox(height: Space.xs),
        if (net > 0 && !reduced)
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: net.toDouble()),
            duration: Motion.countUp,
            curve: Motion.spring,
            builder: (_, v, _) => netText(v.round()),
          )
        else
          netText(net),
        const SizedBox(height: Space.m),
        Expanded(
          child: settlement.outcomes.isEmpty
              ? const SizedBox.shrink()
              : ListView.separated(
                  itemCount: settlement.outcomes.length,
                  separatorBuilder: (_, _) =>
                      Divider(height: 1, thickness: 1, color: tokens.line),
                  itemBuilder: (_, i) {
                    final o = settlement.outcomes[i];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: Space.s),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${TableLayout.betName(o.bet.spot)} · ${_n(o.bet.amount)}'
                            ' → ${_n(o.returned)}',
                            style: TypeScale.body.copyWith(
                              color: o.won || o.partage
                                  ? tokens.text
                                  : tokens.text2,
                            ),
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
                    );
                  },
                ),
        ),
        const SizedBox(height: Space.s),
        Text(
          'Seed revealed · Verify in Fairness',
          style: TypeScale.caption.copyWith(color: tokens.text2),
        ),
        const SizedBox(height: Space.m),
        _WideButton(label: 'Next round', onTap: onNext),
      ],
    );
  }
}

class _WideButton extends StatelessWidget {
  const _WideButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return SizedBox(
      width: double.infinity,
      height: 56,
      child: FilledButton(
        onPressed: onTap,
        style: FilledButton.styleFrom(
          backgroundColor: tokens.chalk,
          foregroundColor: tokens.ink,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Radii.button),
          ),
          textStyle: TypeScale.button,
        ),
        child: Text(label),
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
