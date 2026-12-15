import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_app/state/game_store.dart';
import 'package:roulette_app/table/table_screen.dart';
import 'package:roulette_app/theme/app_theme.dart';

// P4-C: the illustrated install guide behind the web hint's "Show me".

/// What the app tells the guide about Reduce Motion; tests can flip it.
final _reduce = ValueNotifier<bool>(false);

Future<GameController> _pump(
  WidgetTester tester, {
  bool eligible = true,
  bool reduced = false,
  double scale = 1,
}) async {
  _reduce.value = reduced;
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final c = GameController(MemoryGameStore());
  addTearDown(c.dispose);
  await c.init();
  await tester.pumpWidget(
    MaterialApp(
      theme: appTheme(),
      builder: (context, child) => ValueListenableBuilder<bool>(
        valueListenable: _reduce,
        builder: (context, reduce, _) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reduce,
            textScaler: TextScaler.linear(scale),
          ),
          child: child!,
        ),
      ),
      home: TableScreen(
        controller: c,
        readCoachSeen: () async => true,
        writeCoachSeen: () async {},
        installHintEligible: () => eligible,
        readInstallHintSeen: () async => false,
        writeInstallHintSeen: () async {},
      ),
    ),
  );
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  return c;
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}

final _step1 = find.bySemanticsLabel('Step 1. Tap the Share icon in Safari.');
final _step2 = find.bySemanticsLabel('Step 2. Choose Add to Home Screen.');
final _step3 = find.bySemanticsLabel('Step 3. Tap Add.');

double _opacity(WidgetTester tester, Finder step) => tester
    .widget<Opacity>(
      find.ancestor(of: step, matching: find.byType(Opacity)).first,
    )
    .opacity;

void main() {
  testWidgets('"Show me" opens a three-step guide from the hint', (
    tester,
  ) async {
    await _pump(tester);
    expect(find.text('Show me'), findsOneWidget);
    expect(tester.getSize(find.text('Show me')).height, greaterThan(0));
    expect(
      tester.getSize(find.widgetWithText(TextButton, 'Show me')).height,
      greaterThanOrEqualTo(44),
    );
    await tester.tap(find.text('Show me'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.text('Add to Home Screen'), findsWidgets);
    expect(_step1, findsOneWidget);
    expect(_step2, findsOneWidget);
    expect(_step3, findsOneWidget);
    // The drawn pictures: the Share icon, the menu row's plus-square, "Add".
    expect(find.byIcon(Icons.ios_share), findsOneWidget);
    expect(find.byIcon(Icons.add_box_outlined), findsOneWidget);
    expect(find.text('Add'), findsOneWidget);

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(_step1, findsNothing);
    expect(find.text('Show me'), findsOneWidget, reason: 'hint is still there');
    await _unmount(tester);
  });

  testWidgets('no hint, no way in, when the browser is not eligible', (
    tester,
  ) async {
    await _pump(tester, eligible: false);
    expect(find.text('Show me'), findsNothing);
    await _unmount(tester);
  });

  testWidgets('steps rise and fade in one after another, 80 ms apart', (
    tester,
  ) async {
    await _pump(tester);
    await tester.tap(find.text('Show me'));
    await tester.pump(); // route pushed
    await tester.pump(const Duration(milliseconds: 400)); // sheet slid up
    // The staggered entry starts as the sheet lands; sample it from the top.
    await tester.pump(const Duration(milliseconds: 1));
    final o1 = _opacity(tester, _step1);
    final o3 = _opacity(tester, _step3);
    expect(o1, greaterThanOrEqualTo(o3));
    await tester.pump(const Duration(milliseconds: 600));
    for (final s in [_step1, _step2, _step3]) {
      expect(_opacity(tester, s), 1);
    }
    expect(tester.hasRunningAnimations, isFalse);
    await tester.tap(find.byTooltip('Close'));
    await tester.pump(const Duration(milliseconds: 500));
    await _unmount(tester);
  });

  testWidgets('Reduce Motion: all steps are there at once', (tester) async {
    await _pump(tester, reduced: true);
    await tester.tap(find.text('Show me'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    for (final s in [_step1, _step2, _step3]) {
      expect(_opacity(tester, s), 1);
    }
    await tester.tap(find.byTooltip('Close'));
    await tester.pump(const Duration(milliseconds: 100));
    await _unmount(tester);
  });

  testWidgets('Reduce Motion turned on mid-entry shows every step', (
    tester,
  ) async {
    await _pump(tester);
    await tester.tap(find.text('Show me'));
    await tester.pump(); // route pushed
    while (_step3.evaluate().isEmpty) {
      await tester.pump(const Duration(milliseconds: 16)); // sheet built
    }
    await tester.pump(const Duration(milliseconds: 120)); // mid-entry
    expect(_opacity(tester, _step3), lessThan(1), reason: 'still entering');
    _reduce.value = true; // the value the guide reads changes
    await tester.pump();
    for (final s in [_step1, _step2, _step3]) {
      expect(_opacity(tester, s), 1);
    }
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await _unmount(tester);
  });

  testWidgets('no overflow at 200% text', (tester) async {
    await _pump(tester, reduced: true, scale: 2);
    await tester.tap(find.text('Show me'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    await tester.dragUntilVisible(
      _step3,
      find.byType(ListView),
      const Offset(0, -200),
    );
    expect(_step3, findsOneWidget);
    await _unmount(tester);
  });
}
