import 'package:flutter/material.dart';

import 'package:roulette_engine/roulette_engine.dart';

import '../theme/tokens.dart';

/// The last results as small coloured dots, newest first.
class ResultStrip extends StatelessWidget {
  /// Creates the strip for [history] (newest first, up to 20).
  const ResultStrip({super.key, required this.history});

  /// Winning pockets, newest first.
  final List<int> history;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (history.isEmpty) {
      return SizedBox(
        height: 28,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            'No spins yet',
            style: TypeScale.caption.copyWith(color: t.text2),
          ),
        ),
      );
    }
    final label = history
        .map((n) => '$n ${EuropeanWheel.colorOf(n).name}')
        .join(', ');
    return Semantics(
      label: 'Last results: $label',
      excludeSemantics: true,
      child: SizedBox(
        height: 28,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: history.length > 20 ? 20 : history.length,
          separatorBuilder: (_, _) => const SizedBox(width: Space.xs),
          itemBuilder: (_, i) {
            final newest = i == 0;
            final size = newest ? 28.0 : 24.0;
            return Center(
              child: Container(
                width: size,
                height: size,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: t.pocketColor(history[i]),
                  border: newest ? Border.all(color: t.text, width: 1.5) : null,
                ),
                child: Text(
                  '${history[i]}',
                  style: TypeScale.caption.copyWith(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: t.text,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
