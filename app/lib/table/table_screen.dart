import 'package:flutter/material.dart';
import 'package:roulette_engine/roulette_engine.dart';

import '../fairness/fairness_sheet.dart';
import '../info/rules_sheet.dart';
import '../state/game_controller.dart';
import '../theme/tokens.dart';
import '../wheel/wheel_sheet.dart';
import 'action_bar.dart';
import 'chip_selector.dart';
import 'result_strip.dart';
import 'table_layout.dart';

String _n(int v) =>
    v.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

/// The playable screen: balance, commitment, results, table, chips, Spin.
class TableScreen extends StatefulWidget {
  /// Creates the screen for [controller].
  const TableScreen({super.key, required this.controller});

  /// The game this screen shows and drives.
  final GameController controller;

  @override
  State<TableScreen> createState() => _TableScreenState();
}

class _TableScreenState extends State<TableScreen> {
  int _seenMessage = 0;
  bool _resumed = false;

  GameController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _seenMessage = _c.messageId;
    _c.addListener(_onChange);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onChange());
  }

  @override
  void dispose() {
    _c.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    if (_c.messageId != _seenMessage) {
      _seenMessage = _c.messageId;
      final m = _c.message;
      if (m != null) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(m),
              behavior: SnackBarBehavior.floating,
              duration: const Duration(milliseconds: 2500),
            ),
          );
      }
    }
    if (!_resumed && _c.ready && _c.needsResume) {
      _resumed = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) showWheelSheet(context, _c, resume: true);
      });
    }
  }

  Future<void> _spin() async {
    final pocket = await _c.spin();
    if (pocket != null && mounted) await showWheelSheet(context, _c);
    // Dismissed after the result without "Next round" (e.g. Back).
    if (_c.state.phase == Phase.settled) _c.nextRound();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        if (!_c.ready) return Scaffold(backgroundColor: t.bg);
        final s = _c.state;
        final onTable = s.table.total;
        return Scaffold(
          backgroundColor: t.bg,
          body: SafeArea(
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.3,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.s),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  _n(s.balance),
                                  style: TypeScale.balance.copyWith(
                                    color: t.text,
                                  ),
                                ),
                              ),
                              Text(
                                onTable > 0
                                    ? '${_n(onTable)} on the table · '
                                          '${_n(s.available)} available'
                                    : 'chips',
                                style: TypeScale.caption.copyWith(
                                  color: t.text2,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Fairness',
                          constraints: const BoxConstraints.tightFor(
                            width: 44,
                            height: 44,
                          ),
                          icon: const Icon(Icons.shield_outlined),
                          color: t.text,
                          onPressed: () => showFairnessSheet(context, _c),
                        ),
                        IconButton(
                          tooltip: 'Rules',
                          constraints: const BoxConstraints.tightFor(
                            width: 44,
                            height: 44,
                          ),
                          icon: const Icon(Icons.info_outline),
                          color: t.text,
                          onPressed: () => showRulesSheet(context, _c),
                        ),
                      ],
                    ),
                    InkWell(
                      onTap: () => showFairnessSheet(context, _c),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 44),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'Next spin committed · ${_short(s.fairness.commitment)}',
                            style: TypeScale.caption.copyWith(color: t.text2),
                          ),
                        ),
                      ),
                    ),
                    ResultStrip(history: s.history),
                    if (s.canTopUp)
                      Padding(
                        padding: const EdgeInsets.only(top: Space.s),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                'You\'re out of chips.',
                                style: TypeScale.body.copyWith(color: t.text2),
                              ),
                            ),
                            TextButton(
                              onPressed: _c.topUp,
                              child: const Text('Get 10,000 free chips'),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(height: Space.s),
                    Expanded(
                      child: Center(child: TableLayout(controller: _c)),
                    ),
                    const SizedBox(height: Space.s),
                    ChipSelector(controller: _c),
                    const SizedBox(height: Space.s),
                    ActionBar(controller: _c, onSpin: _spin),
                    const SizedBox(height: Space.s),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// First 4 and last 4 characters of a commitment hash.
String _short(String h) =>
    h.length <= 8 ? h : '${h.substring(0, 4)}…${h.substring(h.length - 4)}';
