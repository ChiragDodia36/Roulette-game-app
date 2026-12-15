import 'package:flutter/material.dart';
import 'package:roulette_engine/roulette_engine.dart';

import '../theme/tokens.dart';
import 'spin_stats.dart';

/// Spins needed before hot and cold numbers mean anything.
const int hotColdAfter = 10;

const double _chip = 28;
const double _gap = 6;

/// The title row is a 44 pt target once it opens the stats.
const double _statsTitleH = 44;

/// The Recent spins board: the last results as chips, a stats strip, hot and
/// cold numbers and a reminder that spins are independent. Parts that do not
/// fit the height are dropped from the bottom up; it scrolls as a last resort.
class RecentSpinsBoard extends StatelessWidget {
  /// Creates the board for [history] (newest first, up to 20).
  const RecentSpinsBoard({
    super.key,
    required this.history,
    required this.pocketCounts,
    this.latestKey,
    this.onStats,
  });

  /// Opens "Your stats" from the title; null leaves the title plain.
  final VoidCallback? onStats;

  /// The last results, newest first.
  final List<int> history;

  /// How often each pocket came up over all spins (37 entries), or null.
  final List<int>? pocketCounts;

  /// Changes with every new result, so the newest chip fades in.
  final Object? latestKey;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        final perRow = ((width + _gap) / (_chip + _gap)).floor().clamp(1, 20);
        final wanted = history.isEmpty ? 1 : (history.length / perRow).ceil();
        // Rough heights, used only to decide what fits.
        final k = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.3);
        // Only whole parts: the title and at least one full row of chips, or
        // nothing at all. Older chips are dropped by whole rows.
        final titleH = onStats == null ? (20 + Space.s) * k : _statsTitleH;
        final rowsFit = ((box.maxHeight - titleH + _gap) / (_chip + _gap))
            .floor();
        if (rowsFit < 1) return const SizedBox.shrink();
        final rows = wanted < rowsFit ? wanted : rowsFit;
        final shown = history.take(rows * perRow).toList();
        final counts = pocketCounts;
        final spins = counts == null ? 0 : counts.fold<int>(0, (a, b) => a + b);
        final hasHot = counts != null && spins >= hotColdAfter;
        final fixed =
            titleH + // title and its gap
            rows * (_chip + _gap) +
            Space.m +
            (hasHot ? 60 : 36) * k + // hot/cold or its placeholder
            Space.m +
            36 * k; // footnote (up to two lines), always shown
        final free = box.maxHeight - fixed - Space.m;
        // Bars give way first: tighter rows, then no dozens, then no halves.
        var bars = 0;
        var tight = false;
        if (history.isNotEmpty) {
          for (final (n, t) in [(4, false), (4, true), (3, true), (2, true)]) {
            if (n * (t ? 28 : 34) * k <= free) {
              bars = n;
              tight = t;
              break;
            }
          }
        }
        final stats = SpinStats.of(history);
        return SingleChildScrollView(
          child: Semantics(
            container: true,
            label: 'Recent spins',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Title(count: history.length, onStats: onStats),
                if (onStats == null) const SizedBox(height: Space.s),
                _Chips(history: shown, latestKey: latestKey),
                if (bars > 0) ...[
                  const SizedBox(height: Space.m),
                  _Stats(stats: stats, bars: bars, gap: tight ? 2 : Space.s),
                ],
                const SizedBox(height: Space.m),
                if (!hasHot)
                  Text(
                    'Hot and cold numbers show after $hotColdAfter spins',
                    style: TypeScale.caption.copyWith(
                      color: context.tokens.text2,
                    ),
                  )
                else
                  HotCold(counts: counts),
                const SizedBox(height: Space.m),
                Text(
                  'Every spin is independent. Past numbers don\'t change the odds.',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TypeScale.caption.copyWith(
                    color: context.tokens.text2.withValues(alpha: 0.7),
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

class _Title extends StatelessWidget {
  const _Title({required this.count, this.onStats});

  final int count;
  final VoidCallback? onStats;

  @override
  Widget build(BuildContext context) {
    final style = TypeScale.caption.copyWith(color: context.tokens.text2);
    final open = onStats;
    if (open != null) {
      return Semantics(
        container: true,
        button: true,
        label: 'Recent spins, opens your stats',
        excludeSemantics: true,
        onTap: open,
        child: InkWell(
          onTap: open,
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            height: _statsTitleH,
            child: Row(
              children: [
                Expanded(child: Text('Recent spins', style: style)),
                Text('Your stats', style: style),
                Icon(
                  Icons.chevron_right,
                  size: 18,
                  color: context.tokens.text2,
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Row(
      children: [
        Expanded(child: Text('Recent spins', style: style)),
        Text(
          'last 20',
          style: style.copyWith(
            color: context.tokens.text2.withValues(alpha: 0.7),
          ),
        ),
      ],
    );
  }
}

String _colorName(int n) => switch (EuropeanWheel.colorOf(n)) {
  PocketColor.red => 'red',
  PocketColor.black => 'black',
  PocketColor.green => 'green',
};

class _Chips extends StatelessWidget {
  const _Chips({required this.history, required this.latestKey});

  final List<int> history;
  final Object? latestKey;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (history.isEmpty) {
      return Text(
        'No spins yet',
        style: TypeScale.caption.copyWith(color: t.text2),
      );
    }
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      label:
          'Newest first: ${[for (final n in history) '$n ${_colorName(n)}'].join(', ')}',
      child: ExcludeSemantics(
        child: Wrap(
          spacing: _gap,
          runSpacing: _gap,
          children: [
            for (var i = 0; i < history.length; i++)
              i == 0
                  ? TweenAnimationBuilder<double>(
                      key: ValueKey(latestKey ?? history.first),
                      tween: Tween(begin: reduced ? 1 : 0, end: 1),
                      duration: reduced
                          ? Duration.zero
                          : const Duration(milliseconds: 220),
                      builder: (_, v, child) =>
                          Opacity(opacity: v, child: child),
                      child: _NumberChip(number: history[i], newest: true),
                    )
                  : _NumberChip(number: history[i]),
          ],
        ),
      ),
    );
  }
}

class _NumberChip extends StatelessWidget {
  const _NumberChip({
    required this.number,
    this.newest = false,
    this.size = _chip,
  });

  final int number;
  final bool newest;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: t.pocketColor(number),
        borderRadius: BorderRadius.circular(8),
        border: newest ? Border.all(color: t.chalk, width: 2) : null,
      ),
      child: Text(
        '$number',
        style: TypeScale.caption.copyWith(
          color: t.text,
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _Stats extends StatelessWidget {
  const _Stats({required this.stats, required this.bars, required this.gap});

  final SpinStats stats;
  final int bars;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final a = t.chalk, b = t.text2.withValues(alpha: 0.35);
    final all = [
      [
        ('Red', stats.red, t.pocketRed),
        // The grid's black would vanish on the dark background.
        ('Black', stats.black, t.text.withValues(alpha: 0.7)),
        ('Zero', stats.zero, t.pocketGreen),
      ],
      [('Odd', stats.odd, a), ('Even', stats.even, b)],
      [('1\u201318', stats.low, a), ('19\u201336', stats.high, b)],
      [
        ('1st 12', stats.dozens[0], a),
        ('2nd 12', stats.dozens[1], a.withValues(alpha: 0.65)),
        ('3rd 12', stats.dozens[2], a.withValues(alpha: 0.35)),
      ],
    ];
    return Column(
      children: [for (final parts in all.take(bars)) _Bar(stats, parts, gap)],
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar(this.stats, this.parts, this.gap);

  final SpinStats stats;
  final List<(String, int, Color)> parts;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final label = [
      for (final p in parts) '${p.$1} ${stats.percent(p.$2)} percent',
    ].join(', ');
    final style = TypeScale.caption.copyWith(color: t.text2);
    final filled = [
      for (final p in parts)
        if (p.$2 > 0) p,
    ];
    // Zero and anything unclassified fill the rest, so fills match labels.
    final rest = stats.total - filled.fold<int>(0, (a, p) => a + p.$2);
    return Semantics(
      label: label,
      child: ExcludeSemantics(
        child: Padding(
          padding: EdgeInsets.only(bottom: gap),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Labels wrap onto a second line at large text, never ellipsize.
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: Space.s,
                  children: [
                    for (final p in parts)
                      Text('${p.$1} ${stats.percent(p.$2)}%', style: style),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              SizedBox(
                height: 6,
                child: filled.isEmpty
                    // Nothing counted yet: just the track.
                    ? DecoratedBox(
                        decoration: BoxDecoration(
                          color: t.line,
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: const SizedBox.expand(),
                      )
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < filled.length; i++) ...[
                            if (i > 0) const SizedBox(width: 2),
                            Expanded(
                              flex: filled[i].$2,
                              child: DecoratedBox(
                                key: ValueKey('seg-${filled[i].$1}'),
                                decoration: BoxDecoration(
                                  color: filled[i].$3,
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              ),
                            ),
                          ],
                          if (rest > 0) ...[
                            const SizedBox(width: 2),
                            Expanded(
                              flex: rest,
                              child: DecoratedBox(
                                key: const ValueKey('seg-rest'),
                                decoration: BoxDecoration(
                                  color: t.line,
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Hot and cold numbers side by side, from [counts] (37 entries).
class HotCold extends StatelessWidget {
  /// Creates the row.
  const HotCold({super.key, required this.counts});

  final List<int> counts;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: _Group('Hot', hotNumbers(counts))),
        Expanded(child: _Group('Cold', coldNumbers(counts))),
      ],
    );
  }
}

class _Group extends StatelessWidget {
  const _Group(this.title, this.items);

  final String title;
  final List<PocketCount> items;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final style = TypeScale.caption.copyWith(color: t.text2);
    return Semantics(
      label:
          '$title numbers: ${[for (final i in items) '${i.number}, ${i.count} times'].join('; ')}',
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: style),
            const SizedBox(height: 4),
            Wrap(
              spacing: Space.s,
              runSpacing: 4,
              children: [
                for (final i in items)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _NumberChip(number: i.number, size: 24),
                      const SizedBox(width: 4),
                      Text('×${i.count}', style: style),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
