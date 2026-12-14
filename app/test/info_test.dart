import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/app.dart';
import 'package:roulette_app/info/intro_screen.dart';
import 'package:roulette_app/info/rules_sheet.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_app/state/game_store.dart';
import 'package:roulette_app/theme/app_theme.dart';

// Written from docs/ARCHITECTURE.md sections 10 and 11 and docs/PLAN.md A10.

const _disclaimer =
    'Tableside is a free roulette simulation for entertainment. '
    'Play chips only: no real money, no prizes, nothing to buy.';

/// Deterministic seeds: each call returns 32 bytes derived from a counter.
List<int> _seeds() {
  return List<int>.generate(32, (i) => (i * 7 + 3) & 0xFF);
}

Widget _themed(Widget child) => MaterialApp(
  theme: appTheme(),
  home: Scaffold(body: child),
);

void main() {
  group('IntroScreen', () {
    testWidgets('shows the age text and calls onContinue on confirm', (
      tester,
    ) async {
      var continued = 0;
      await tester.pumpWidget(
        _themed(IntroScreen(onContinue: () => continued++)),
      );

      expect(find.text(ageText), findsOneWidget);
      expect(find.text("I'm 18 or older"), findsOneWidget);
      expect(continued, 0);

      await tester.tap(find.text("I'm 18 or older"));
      expect(continued, 1);
    });
  });

  group('RouletteApp gate', () {
    testWidgets('first launch shows the intro, then the table after Start', (
      tester,
    ) async {
      var written = false;
      await tester.pumpWidget(
        RouletteApp(
          home: const Text('TABLE'),
          readSeen: () async => false,
          writeSeen: () async => written = true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text("I'm 18 or older"), findsOneWidget);
      expect(find.text('TABLE'), findsNothing);

      await tester.tap(find.text("I'm 18 or older"));
      await tester.pumpAndSettle();

      expect(written, isTrue);
      expect(find.text('TABLE'), findsOneWidget);
      expect(find.text("I'm 18 or older"), findsNothing);
    });

    testWidgets('a seen intro goes straight to the table', (tester) async {
      await tester.pumpWidget(
        RouletteApp(
          home: const Text('TABLE'),
          readSeen: () async => true,
          writeSeen: () async {},
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('TABLE'), findsOneWidget);
      expect(find.text("I'm 18 or older"), findsNothing);
    });

    testWidgets('an unreadable flag shows the intro instead of crashing', (
      tester,
    ) async {
      await tester.pumpWidget(
        RouletteApp(
          home: const Text('TABLE'),
          readSeen: () async => throw StateError('prefs unavailable'),
          writeSeen: () async {},
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text("I'm 18 or older"), findsOneWidget);
    });

    testWidgets('a failed write still lets the player in', (tester) async {
      await tester.pumpWidget(
        RouletteApp(
          home: const Text('TABLE'),
          readSeen: () async => false,
          writeSeen: () async => throw StateError('disk full'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text("I'm 18 or older"));
      await tester.pumpAndSettle();

      expect(find.text('TABLE'), findsOneWidget);
    });
  });

  group('showRulesSheet', () {
    late GameController controller;

    setUp(() {
      controller = GameController(MemoryGameStore(), seeds: _seeds);
    });

    tearDown(() => controller.dispose());

    Future<void> openSheet(WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.runAsync(controller.init);
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showRulesSheet(context, controller),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }

    testWidgets(
      'shows payouts from the engine, the disclaimer and the limits',
      (tester) async {
        await openSheet(tester);

        expect(find.text('Rules'), findsOneWidget);
        expect(find.text('35 to 1'), findsOneWidget); // straight
        expect(find.text('8 to 1'), findsNWidgets(2)); // corner, first four
        expect(find.text('1 to 1'), findsOneWidget); // even money
        expect(find.text(_disclaimer), findsOneWidget);
        expect(
          find.text(
            'Minimum chip 10 · Max 5,000 on an inside bet · '
            '10,000 on an outside bet · 50,000 per spin',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets('payout rows keep the label and the value apart', (
      tester,
    ) async {
      await openSheet(tester);
      final label = tester.getRect(find.text('Straight'));
      final value = tester.getRect(find.text('35 to 1'));
      expect(label.overlaps(value), isFalse);
      expect(value.left - label.right, greaterThanOrEqualTo(8));
      expect(value.right, greaterThan(label.right));
    });

    testWidgets('La Partage is on by default and the switch turns it off', (
      tester,
    ) async {
      await openSheet(tester);

      expect(controller.state.laPartage, isTrue);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      expect(
        find.text('House edge: 2.70%, or 1.35% on even money'),
        findsOneWidget,
      );

      await tester.ensureVisible(find.byType(Switch));
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      expect(controller.state.laPartage, isFalse);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      expect(find.text('House edge: 2.70% on every bet'), findsOneWidget);
    });
  });
}
