import 'dart:async';
import 'dart:ui' show PathMetric;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../board/recent_spins_board.dart' show HotCold, hotColdAfter;
import '../settings/recovery_sheets.dart';
import '../state/game_controller.dart';
import '../theme/tokens.dart';
import 'play_stats.dart';

String _n(int v) {
  final s = v.abs().toString();
  final b = StringBuffer(v < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

/// Opens "Your stats": totals, hit rate, a balance sparkline and hot and cold
/// numbers. History only; it asks the server for fresh totals when it opens.
Future<void> showStatsSheet(BuildContext context, GameController controller) {
  unawaited(controller.refreshStats());
  return showPanel<void>(
    context,
    FractionallySizedBox(
      heightFactor: 0.9,
      alignment: Alignment.bottomCenter,
      child: _StatsBody(controller: controller),
    ),
  );
}

class _StatsBody extends StatelessWidget {
  const _StatsBody({required this.controller});

  final GameController controller;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Scaffold(
      backgroundColor: t.surface,
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final s = PlayStats.of(
            controller.state,
            server: controller.serverStats,
            pocketCounts: controller.pocketCounts,
          );
          final counts = s.pocketCounts;
          final spins = counts == null
              ? 0
              : counts.fold<int>(0, (a, b) => a + b);
          final caption = TypeScale.caption.copyWith(color: t.text2);
          return ListView(
            padding: const EdgeInsets.all(Space.l),
            children: [
              const PanelHeader('Your stats'),
              if (!s.allTime && s.sample > 0)
                Padding(
                  padding: const EdgeInsets.only(top: Space.xs),
                  child: Text(
                    'Based on your last ${s.sample} '
                    '${s.sample == 1 ? 'round' : 'rounds'}.',
                    style: caption,
                  ),
                ),
              const SizedBox(height: Space.m),
              _Card(
                children: [
                  _StatRow('Rounds played', _n(s.rounds)),
                  _StatRow('Total staked', _n(s.staked)),
                  _StatRow('Total returned', _n(s.returned)),
                  _StatRow('Biggest win', _n(s.biggestWin)),
                  // With all-time totals the saved rounds are only this session's
                  // (a relaunch keeps results, not round records): too few to
                  // say anything, so the row waits rather than show a dash.
                  if (s.hitPercent != null && (!s.allTime || s.sample >= 3))
                    _StatRow(
                      'Hit rate',
                      '${s.hitPercent}% (${s.hitRounds} of ${s.sample})',
                      note: s.allTime
                          ? 'Rounds that returned chips, this session'
                          : 'Rounds that returned chips, last ${s.sample}',
                    ),
                ],
              ),
              const SizedBox(height: Space.l),
              _Card(
                padding: const EdgeInsets.all(Space.l),
                children: [
                  Text(
                    s.allTime ? 'Balance, this session' : 'Balance',
                    style: caption,
                  ),
                  const SizedBox(height: Space.s),
                  if (s.hasChart)
                    Sparkline(values: s.balances, summary: s.chartSummary(_n))
                  else
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: Space.m),
                      child: Text(
                        s.allTime && s.rounds > 0
                            ? 'Play a few rounds this session to see your chart'
                            : 'Play a few rounds to see your chart',
                        style: TypeScale.body.copyWith(color: t.text2),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: Space.l),
              _Card(
                padding: const EdgeInsets.all(Space.l),
                children: [
                  Text(
                    s.allTime
                        ? 'Hot and cold numbers, all time'
                        : 'Hot and cold numbers, last 20 spins',
                    style: caption,
                  ),
                  const SizedBox(height: Space.s),
                  if (counts == null || spins < hotColdAfter)
                    Text('They show after $hotColdAfter spins', style: caption)
                  else
                    HotCold(counts: counts),
                ],
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.l),
                child: Text(
                  'Past spins don\'t change the next one.',
                  textAlign: TextAlign.center,
                  style: caption,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.children, this.padding = EdgeInsets.zero});

  final List<Widget> children;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: context.tokens.cardRaised,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    ),
  );
}

/// A title and its value; they wrap onto two lines at large text.
class _StatRow extends StatelessWidget {
  const _StatRow(this.title, this.value, {this.note});

  final String title;
  final String value;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      container: true,
      label: note == null ? '$title, $value' : '$title, $value. $note',
      child: ExcludeSemantics(
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.l,
              vertical: Space.s,
            ),
            child: SizedBox(
              width: double.infinity,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: Space.m,
                    children: [
                      Text(
                        title,
                        style: TypeScale.body.copyWith(color: t.text),
                      ),
                      Text(
                        value,
                        style: TypeScale.body.copyWith(
                          color: t.text2,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  if (note != null)
                    Text(
                      note!,
                      style: TypeScale.caption.copyWith(color: t.text2),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A small line chart of [values] (oldest first). It draws in over 400 ms,
/// or at once under Reduce Motion. [summary] is what a screen reader says.
class Sparkline extends StatefulWidget {
  /// Creates the chart.
  const Sparkline({super.key, required this.values, required this.summary});

  /// The points, oldest first (at least two).
  final List<int> values;

  /// Spoken description of the whole line.
  final String summary;

  @override
  State<Sparkline> createState() => _SparklineState();
}

class _SparklineState extends State<Sparkline>
    with SingleTickerProviderStateMixin {
  late final AnimationController _draw = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 400),
    // Already calm: OS Reduce Motion is handled below, not by scaling.
    animationBehavior: AnimationBehavior.preserve,
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _draw.value = 1; // also when turned on mid-draw: jump to the end
      _started = true;
      return;
    }
    if (_started) return;
    _started = true;
    _draw.forward();
  }

  @override
  void dispose() {
    _draw.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      container: true,
      image: true,
      label: widget.summary,
      child: ExcludeSemantics(
        child: SizedBox(
          height: 72,
          width: double.infinity,
          child: AnimatedBuilder(
            animation: _draw,
            builder: (_, _) => CustomPaint(
              painter: _SparkPainter(
                widget.values,
                Curves.easeOutCubic.transform(_draw.value),
                t.accent,
                t.line,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SparkPainter extends CustomPainter {
  _SparkPainter(this.values, this.progress, this.color, this.baseline);

  final List<int> values;
  final double progress;
  final Color color;
  final Color baseline;

  @override
  void paint(Canvas canvas, Size size) {
    const pad = 4.0;
    final lo = values.reduce((a, b) => a < b ? a : b);
    final hi = values.reduce((a, b) => a > b ? a : b);
    final span = (hi - lo) == 0 ? 1 : (hi - lo);
    final w = size.width - 2 * pad, h = size.height - 2 * pad;
    Offset at(int i) => Offset(
      pad + w * i / (values.length - 1),
      pad + h * (1 - (values[i] - lo) / span),
    );
    canvas.drawLine(
      Offset(pad, size.height - pad),
      Offset(size.width - pad, size.height - pad),
      Paint()
        ..color = baseline
        ..strokeWidth = 1,
    );
    final path = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < values.length; i++) {
      path.lineTo(at(i).dx, at(i).dy);
    }
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final PathMetric m = path.computeMetrics().first;
    canvas.drawPath(m.extractPath(0, m.length * progress), stroke);
    if (progress >= 1) {
      canvas.drawCircle(at(values.length - 1), 3.5, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_SparkPainter old) =>
      old.progress != progress ||
      old.color != color ||
      !listEquals(old.values, values);
}
