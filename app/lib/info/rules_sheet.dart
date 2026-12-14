import 'package:flutter/material.dart';
import 'package:roulette_engine/roulette_engine.dart';

import '../state/game_controller.dart';
import '../theme/tokens.dart';
import 'intro_screen.dart';

/// Opens the rules as a modal bottom sheet. It rebuilds from [controller], so
/// the La Partage switch always shows the current state.
Future<void> showRulesSheet(BuildContext context, GameController controller) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.9,
      alignment: Alignment.bottomCenter,
      child: _RulesBody(controller: controller),
    ),
  );
}

/// Display name for a bet kind in the payout table. The six even-money kinds
/// share one row.
String _payoutName(BetKind kind) => switch (kind) {
  BetKind.straight => 'Straight',
  BetKind.split => 'Split',
  BetKind.street => 'Street',
  BetKind.trio => 'Trio',
  BetKind.corner => 'Corner',
  BetKind.firstFour => 'First four',
  BetKind.sixLine => 'Six line',
  BetKind.dozen => 'Dozen',
  BetKind.column => 'Column',
  BetKind.red ||
  BetKind.black ||
  BetKind.odd ||
  BetKind.even ||
  BetKind.low ||
  BetKind.high => 'Even money',
};

/// Payout table rows, in display order.
const _payoutOrder = [
  'Straight',
  'Split',
  'Street',
  'Trio',
  'Corner',
  'First four',
  'Six line',
  'Dozen',
  'Column',
  'Even money',
];

/// Groups digits with commas, e.g. 50000 becomes 50,000. Non-negative only.
String _grouped(int v) {
  final digits = v.toString();
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return out.toString();
}

/// Sheet content. Rebuilds whenever [controller] notifies.
class _RulesBody extends StatelessWidget {
  const _RulesBody({required this.controller});

  final GameController controller;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final state = controller.state;
        final canToggle = state.phase == Phase.betting && !controller.busy;
        final limits = TableLimits.standard;
        final spots = BetSpot.allSpots();
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.s, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        'Rules',
                        style: TypeScale.sheetTitle.copyWith(color: t.text),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    icon: Icon(Icons.close, color: t.text),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  Space.l,
                  Space.m,
                  Space.l,
                  Space.xxl,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Heading('How to place bets'),
                    const SizedBox(height: Space.s),
                    for (final line in const [
                      'Tap a number to bet on it.',
                      'Tap the line between numbers for a split or corner.',
                      'Tap › for a whole row.',
                      'Outside bets: tap Red, Black, Odd, Even, a dozen or a '
                          'column.',
                    ])
                      Padding(
                        padding: const EdgeInsets.only(bottom: Space.xs),
                        child: Text(
                          line,
                          style: TypeScale.body.copyWith(color: t.text2),
                        ),
                      ),
                    const SizedBox(height: Space.xl),
                    _Heading('Payouts'),
                    for (final name in _payoutOrder)
                      _PayoutRow(
                        name: name,
                        // The first engine spot of each kind gives the count and ratio.
                        spot: spots.firstWhere(
                          (s) => _payoutName(s.kind) == name,
                        ),
                      ),
                    const SizedBox(height: Space.xl),
                    Row(
                      children: [
                        Expanded(child: _Heading('La Partage')),
                        Switch.adaptive(
                          value: state.laPartage,
                          onChanged: canToggle ? controller.setLaPartage : null,
                        ),
                      ],
                    ),
                    const SizedBox(height: Space.s),
                    Text(
                      state.laPartage
                          ? 'When zero wins, even-money bets get half back. '
                                'Odd stakes round down. House edge on those '
                                'bets drops from 2.70% to 1.35%.'
                          : 'Off: even-money bets lose in full on zero.',
                      style: TypeScale.body.copyWith(color: t.text2),
                    ),
                    const SizedBox(height: Space.s),
                    Text(
                      state.laPartage
                          ? 'House edge: 2.70%, or 1.35% on even money'
                          : 'House edge: 2.70% on every bet',
                      style: TypeScale.body.copyWith(color: t.text),
                    ),
                    const SizedBox(height: Space.xl),
                    _Heading('Betting time'),
                    const SizedBox(height: Space.s),
                    Text(
                      'Betting closes 20 seconds after your first chip, then '
                      'the wheel spins on its own. Tap Spin to go sooner.',
                      style: TypeScale.body.copyWith(color: t.text2),
                    ),
                    const SizedBox(height: Space.xl),
                    _Heading('Last numbers'),
                    const SizedBox(height: Space.s),
                    Text(
                      'The results strip shows history only. Every spin is '
                      "independent, so past numbers don't change the odds.",
                      style: TypeScale.body.copyWith(color: t.text2),
                    ),
                    const SizedBox(height: Space.xl),
                    _Heading('Limits'),
                    const SizedBox(height: Space.s),
                    Text(
                      'Minimum chip ${_grouped(limits.minChip)} · '
                      'Max ${_grouped(limits.maxInsideSpot)} on an inside bet · '
                      '${_grouped(limits.maxOutsideSpot)} on an outside bet · '
                      '${_grouped(limits.maxTable)} per spin',
                      style: TypeScale.body.copyWith(color: t.text2),
                    ),
                    const SizedBox(height: Space.xl),
                    Text(
                      disclaimerText,
                      style: TypeScale.caption.copyWith(color: t.text2),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// A section title inside the rules sheet.
class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      child: Text(
        text,
        style: TypeScale.button.copyWith(color: context.tokens.text),
      ),
    );
  }
}

/// One payout row: the bet name, how many numbers it covers and its ratio.
class _PayoutRow extends StatelessWidget {
  const _PayoutRow({required this.name, required this.spot});

  final String name;
  final BetSpot spot;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final count = spot.pockets.length;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.s),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: TypeScale.body.copyWith(color: t.text)),
                Text(
                  count == 1 ? '1 number' : '$count numbers',
                  style: TypeScale.caption.copyWith(color: t.text2),
                ),
              ],
            ),
          ),
          const SizedBox(width: Space.m),
          Text(
            '${spot.payoutRatio} to 1',
            textAlign: TextAlign.right,
            style: TypeScale.button.copyWith(
              color: t.text2,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
