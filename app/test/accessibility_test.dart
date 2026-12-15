import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/app.dart';
import 'package:roulette_app/layout/reserved_regions.dart';
import 'package:roulette_app/board/recent_spins_board.dart';
import 'package:roulette_app/settings/recovery_sheets.dart';
import 'package:roulette_app/settings/settings_sheet.dart';
import 'package:roulette_app/settings/settings_store.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_app/state/game_store.dart';
import 'package:roulette_app/table/table_layout.dart';
import 'package:roulette_app/table/table_screen.dart';
import 'package:roulette_app/theme/app_theme.dart';
import 'package:roulette_app/theme/tokens.dart';
import 'package:roulette_engine/roulette_engine.dart';

// P4-A: VoiceOver actions and announcements, countdown speech, in-app text
// size, the compact header and Reduce Motion.

SeedSource _seeds() {
  var n = 0;
  return () {
    n++;
    return List<int>.generate(32, (i) => (n * 31 + i * 7 + 3) & 0xFF);
  };
}

void _size(WidgetTester tester, double w, double h) {
  tester.view.physicalSize = Size(w, h);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Duration Function() _clockOf(WidgetTester tester) {
  final origin = tester.binding.clock.now();
  return () => tester.binding.clock.now().difference(origin);
}

Future<GameController> _controller() async {
  final c = GameController(MemoryGameStore(), seeds: _seeds());
  addTearDown(c.dispose);
  await c.init();
  return c;
}

/// The table screen on its own, with the screen reader and motion flags.
Widget _screen(
  GameController c, {
  bool a11y = false,
  bool reduced = true,
  SettingsStore? settings,
  Duration Function()? clock,
}) => MaterialApp(
  theme: appTheme(),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(disableAnimations: reduced, accessibleNavigation: a11y),
    child: child!,
  ),
  home: TableScreen(
    controller: c,
    clock: clock,
    settings: settings ?? MemorySettingsStore(),
    readCoachSeen: () async => true,
    writeCoachSeen: () async {},
    installHintEligible: () => false,
  ),
);

/// Records what the app asks the platform to announce.
List<String> _listen(WidgetTester tester) {
  final said = <String>[];
  tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(
    SystemChannels.accessibility,
    (m) async {
      final map = m as Map<Object?, Object?>;
      if (map['type'] == 'announce') {
        said.add((map['data']! as Map<Object?, Object?>)['message']! as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler(
      SystemChannels.accessibility,
      null,
    ),
  );
  return said;
}

SemanticsOwner get _owner =>
    RendererBinding.instance.renderViews.first.owner!.semanticsOwner!;

/// Labels of the custom actions on number cell [n].
List<String> _actions(WidgetTester tester, int n) {
  final node = tester.getSemantics(find.byKey(Key('cell-$n')));
  return [
    for (final id
        in node.getSemanticsData().customSemanticsActionIds ?? <int>[])
      CustomSemanticsAction.getAction(id)!.label!,
  ];
}

/// Runs the custom action called [label] on cell [n], like VoiceOver would.
void _perform(WidgetTester tester, int n, String label) {
  final node = tester.getSemantics(find.byKey(Key('cell-$n')));
  final id = node.getSemanticsData().customSemanticsActionIds!.firstWhere(
    (i) => CustomSemanticsAction.getAction(i)!.label == label,
  );
  _owner.performAction(node.id, SemanticsAction.customAction, id);
}

Future<void> _finish(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  // The default test font is as wide as it is tall; the real Roboto gives
  // the text widths players actually get.
  setUpAll(() async {
    final loader = FontLoader('Roboto');
    for (final w in ['Thin', 'Light', 'Regular', 'Medium', 'Bold']) {
      loader.addFont(rootBundle.load('assets/fonts/Roboto-$w.ttf'));
    }
    await loader.load();
  });

  group('line bets by custom action', () {
    testWidgets('every number lists the line bets it is part of', (
      tester,
    ) async {
      _size(tester, 390, 844);
      final handle = tester.ensureSemantics();
      final c = await _controller();
      await tester.pumpWidget(_screen(c));

      expect(
        _actions(tester, 17),
        unorderedEquals([
          'Split 16 and 17',
          'Split 17 and 18',
          'Split 14 and 17',
          'Split 17 and 20',
          'Street 16 to 18',
          'Corner 13, 14, 16, 17',
          'Corner 14, 15, 17, 18',
          'Corner 16, 17, 19, 20',
          'Corner 17, 18, 20, 21',
          'Six line 13 to 18',
          'Six line 16 to 21',
        ]),
      );
      expect(
        _actions(tester, 0),
        unorderedEquals([
          'Split 0 and 1',
          'Split 0 and 2',
          'Split 0 and 3',
          'Trio 0, 1, 2',
          'Trio 0, 2, 3',
          'First four 0, 1, 2, 3',
        ]),
      );
      expect(_actions(tester, 1), hasLength(8));
      expect(
        _actions(tester, 36),
        unorderedEquals([
          'Split 35 and 36',
          'Split 33 and 36',
          'Street 34 to 36',
          'Corner 32, 33, 35, 36',
          'Six line 31 to 36',
        ]),
      );
      // Straight-up taps are unchanged.
      for (var n = 0; n <= 36; n++) {
        expect(_actions(tester, n), isNotEmpty);
      }
      handle.dispose();
      await _finish(tester);
    });

    testWidgets('the action places the selected chip like a tap would', (
      tester,
    ) async {
      _size(tester, 390, 844);
      final handle = tester.ensureSemantics();
      final c = await _controller();
      await tester.pumpWidget(_screen(c));
      c.selectChip(50);

      _perform(tester, 17, 'Split 17 and 20');
      await tester.pump();
      expect(c.state.table.stacks, {BetSpot.split(17, 20): 50});

      _perform(tester, 0, 'Trio 0, 2, 3');
      await tester.pump();
      expect(c.state.table.stacks[BetSpot.trio023()], 50);
      handle.dispose();
      await _finish(tester);
    });

    testWidgets('limits refuse with the same message as a tap', (tester) async {
      _size(tester, 390, 844);
      final handle = tester.ensureSemantics();
      final c = await _controller();
      await tester.pumpWidget(_screen(c));
      c.selectChip(1000);
      for (var i = 0; i < 5; i++) {
        _perform(tester, 17, 'Split 17 and 20');
        await tester.pump();
      }
      expect(c.state.table.stacks[BetSpot.split(17, 20)], 5000);
      _perform(tester, 17, 'Split 17 and 20');
      await tester.pump();
      expect(c.state.table.stacks[BetSpot.split(17, 20)], 5000);
      final viaAction = c.message;
      expect(viaAction, 'Limit reached on this bet.');

      // The tap path says the same on the same limit.
      final c2 = await _controller();
      c2.selectChip(1000);
      for (var i = 0; i < 6; i++) {
        c2.place(BetSpot.split(17, 20));
      }
      expect(c2.message, viaAction);
      handle.dispose();
      await tester.pump(const Duration(milliseconds: 3000));
      await _finish(tester);
    });

    testWidgets('no actions while betting is closed', (tester) async {
      _size(tester, 390, 844);
      final handle = tester.ensureSemantics();
      final c = await _controller();
      await tester.pumpWidget(_screen(c));
      c.place(BetSpot.straight(5));
      await tester.runAsync(c.spin);
      await tester.pump();
      expect(_actions(tester, 17), isEmpty);
      handle.dispose();
      await tester.pump(const Duration(milliseconds: 400));
    });
  });

  group('labels and announcements', () {
    testWidgets('cells say their colour, zero says Zero', (tester) async {
      _size(tester, 390, 844);
      final handle = tester.ensureSemantics();
      final c = await _controller();
      await tester.pumpWidget(_screen(c));
      expect(find.bySemanticsLabel('17, black'), findsOneWidget);
      expect(find.bySemanticsLabel('32, red'), findsOneWidget);
      expect(find.bySemanticsLabel('Zero'), findsOneWidget);
      expect(find.bySemanticsLabel('Red, pays 1 to 1'), findsOneWidget);
      expect(find.bySemanticsLabel('1st 12, pays 2 to 1'), findsOneWidget);
      handle.dispose();
      await _finish(tester);
    });

    testWidgets('a placement is announced with the screen reader on', (
      tester,
    ) async {
      _size(tester, 390, 844);
      final handle = tester.ensureSemantics();
      final said = _listen(tester);
      final c = await _controller();
      await tester.pumpWidget(_screen(c, a11y: true));
      _perform(tester, 17, 'Split 17 and 20');
      await tester.pump();
      expect(said, contains('10 on split 17 and 20. 9,990 available.'));
      handle.dispose();
      await _finish(tester);
    });

    testWidgets('nothing is announced without a screen reader', (tester) async {
      _size(tester, 390, 844);
      final said = _listen(tester);
      final c = await _controller();
      await tester.pumpWidget(_screen(c));
      await tester.tap(find.byKey(const Key('cell-17')));
      await tester.pump();
      expect(said, isEmpty);
      await _finish(tester);
    });

    testWidgets('reading order: header, table, then chips and Spin', (
      tester,
    ) async {
      _size(tester, 390, 844);
      final handle = tester.ensureSemantics();
      final c = await _controller();
      await tester.pumpWidget(_screen(c));
      double top(Finder f) => tester.getRect(f).top;
      final order = <String>[];
      final root = _owner.rootSemanticsNode!;
      void walk(SemanticsNode n) {
        final label = n.label;
        if (label.startsWith('Balance ') ||
            label == 'Zero' ||
            label == '17, black' ||
            label == 'Chip 10' ||
            label.startsWith('Place a bet')) {
          order.add(label.split(' ').take(2).join(' '));
        }
        // Traversal order is what VoiceOver reads, not the stored order.
        for (final child in n.debugListChildrenInOrder(
          DebugSemanticsDumpOrder.traversalOrder,
        )) {
          walk(child);
        }
      }

      walk(root);
      expect(order.first, startsWith('Balance'));
      expect(order.indexOf('Zero'), lessThan(order.indexOf('17, black')));
      expect(order.indexOf('17, black'), lessThan(order.indexOf('Chip 10')));
      expect(order.indexOf('Chip 10'), lessThan(order.indexOf('Place a')));
      expect(top(find.byKey(const Key('cell-0'))), greaterThan(0));
      handle.dispose();
      await _finish(tester);
    });
  });

  group('countdown announcements', () {
    Future<List<String>> run(WidgetTester tester, {required bool a11y}) async {
      _size(tester, 390, 844);
      final said = _listen(tester);
      final c = await _controller();
      await tester.pumpWidget(
        _screen(
          c,
          a11y: a11y,
          settings: MemorySettingsStore(autoSpin: true),
          clock: _clockOf(tester),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('cell-17')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 9));
      expect(said.where((s) => s.contains('second')), isEmpty);
      await tester.pump(const Duration(seconds: 2)); // 11 s in, 9 s left
      await tester.pump(const Duration(seconds: 6)); // 17 s in, 3 s left
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      return said.where((s) => s.contains('second')).toList();
    }

    testWidgets('once at 10 s and once at 3 s with a screen reader', (
      tester,
    ) async {
      final said = await run(tester, a11y: true);
      expect(said, ['Bets close in 10 seconds', '3 seconds']);
    });

    testWidgets('never without one', (tester) async {
      final said = await run(tester, a11y: false);
      expect(said, isEmpty);
    });
  });

  group('text size', () {
    test('scaledTextScaler multiplies, then caps at 2.0', () {
      const base = TextScaler.linear(1.2);
      expect(scaledTextScaler(base, 1).scale(10), closeTo(12, 0.001));
      expect(scaledTextScaler(base, 1.3).scale(10), closeTo(15.6, 0.001));
      expect(scaledTextScaler(base, 1.6).scale(10), closeTo(19.2, 0.001));
      expect(
        scaledTextScaler(const TextScaler.linear(1.6), 1.6).scale(10),
        closeTo(20, 0.001),
      );
      expect(
        scaledTextScaler(const TextScaler.linear(3), 1).scale(10),
        closeTo(20, 0.001),
      );
    });

    Future<MemorySettingsStore> open(
      WidgetTester tester, {
      double? scale,
      Size size = const Size(390, 844),
      bool split = false,
    }) async {
      _size(tester, size.width, size.height);
      final c = await _controller();
      final store = MemorySettingsStore(ageOk: true, textScale: scale);
      await tester.pumpWidget(
        RouletteApp(
          controller: c,
          settings: store,
          readSeen: () async => true,
          writeSeen: () async {},
          regions: ReservedRegions(
            enabled: split,
            initial: split
                ? [
                    ReservedRegion(
                      RegionKind.division,
                      const Rect.fromLTRB(464, 0, 488, 669),
                    ),
                  ]
                : const [],
          ),
          home: TableScreen(
            controller: c,
            settings: store,
            readCoachSeen: () async => true,
            writeCoachSeen: () async {},
            installHintEligible: () => false,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      return store;
    }

    testWidgets('the slider saves the factor and rescales the app', (
      tester,
    ) async {
      final store = await open(tester);
      final ctx = tester.element(find.byType(TableScreen));
      expect(MediaQuery.textScalerOf(ctx).scale(10), 10);

      await tester.tap(find.byTooltip('Settings'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Text size'), findsOneWidget);
      expect(find.text('100%'), findsOneWidget);
      await tester.drag(find.byType(Slider), const Offset(600, 0));
      await tester.pump(const Duration(milliseconds: 500));

      expect(store.textScale, 1.6);
      expect(find.text('160%'), findsOneWidget);
      final after = tester.element(find.byType(Slider));
      expect(MediaQuery.textScalerOf(after).scale(10), closeTo(16, 0.001));
    });

    testWidgets('a saved factor is applied on launch', (tester) async {
      await open(tester, scale: 1.3);
      final ctx = tester.element(find.byType(TableScreen));
      expect(MediaQuery.textScalerOf(ctx).scale(10), closeTo(13, 0.001));
    });

    testWidgets('Delete my data resets the factor to the system size', (
      tester,
    ) async {
      final store = MemorySettingsStore(ageOk: true, textScale: 1.45);
      await store.clear();
      expect(store.textScale, isNull);
      expect(await store.loadTextScale(), isNull);
    });

    // Every screen at 160% on the three window shapes: no overflow, and the
    // key actions stay on screen or reachable by scrolling.
    final shapes = {
      'phone 390x844': (const Size(390, 844), false),
      'small phone 375x667': (const Size(375, 667), false),
      'split 951x669': (const Size(951, 669), true),
    };
    for (final MapEntry(key: name, value: (size, split)) in shapes.entries) {
      testWidgets('160% text, table and sheets, $name', (tester) async {
        final store = await open(tester, scale: 1.6, size: size, split: split);
        expect(tester.takeException(), isNull, reason: 'table');
        final view = Offset.zero & size;
        expect(find.byKey(const Key('cell-17')), findsOneWidget);
        expect(
          view.contains(tester.getCenter(find.text('Place a bet to spin'))),
          isTrue,
        );

        // A bet, so Spin is live and the countdown shows.
        await tester.tap(find.byKey(const Key('cell-17')));
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'bet placed');

        for (final tip in ['Settings', 'Rules', 'Fairness']) {
          await tester.tap(find.byTooltip(tip));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          expect(tester.takeException(), isNull, reason: tip);
          final close = find.byTooltip('Close');
          expect(close, findsOneWidget, reason: '$tip has Close');
          expect(view.contains(tester.getCenter(close)), isTrue, reason: tip);
          await tester.tap(close);
          await tester.pump(const Duration(milliseconds: 500));
        }
        expect(store.textScale, 1.6);
        await tester.pump(const Duration(milliseconds: 400));
      });
    }

    testWidgets('160% text, recovery sheets and dialogs', (tester) async {
      await open(tester, scale: 1.6, size: const Size(375, 667));
      final ctx = tester.element(find.byType(TableScreen));
      final c = await _controller();
      unawaited(showRestoreSheet(ctx, c));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull, reason: 'restore sheet');
      await tester.tap(find.byTooltip('Close').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      unawaited(showRecoveryPhraseSheet(ctx, c));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull, reason: 'phrase sheet');
      await tester.tap(find.byTooltip('Close').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      await tester.tap(find.byTooltip('Settings'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.scrollUntilVisible(
        find.text('Delete my data'),
        100,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('Delete my data'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull, reason: 'delete dialog');
      expect(find.text('Cancel'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 400));
    });

    testWidgets('160% text, the age gate', (tester) async {
      for (final size in [const Size(390, 844), const Size(375, 667)]) {
        _size(tester, size.width, size.height);
        final c = await _controller();
        await tester.pumpWidget(
          RouletteApp(
            controller: c,
            settings: MemorySettingsStore(textScale: 1.6),
            readSeen: () async => false,
            writeSeen: () async {},
            regions: ReservedRegions(),
            home: const SizedBox(),
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull, reason: '$size');
        final button = find.textContaining('18');
        expect(button, findsWidgets);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('160% text, result sheet and Fairness verify', (tester) async {
      await open(tester, scale: 1.6, size: const Size(375, 667));
      // Disable motion so the wheel lands in 0.8 s.
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('cell-17')));
      await tester.pump();
      await tester.tap(find.textContaining('Spin ·'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1000)),
      );
      await tester.pump(const Duration(milliseconds: 16));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull, reason: 'result');
      final next = find.text('Next round');
      expect(next, findsOneWidget);
      expect(
        (Offset.zero & const Size(375, 667)).contains(tester.getCenter(next)),
        isTrue,
      );
      await tester.tap(next);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));

      await tester.tap(find.byTooltip('Fairness'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('Verify last spin'));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'verify');
      expect(find.text('Matches'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400));
    });

    testWidgets('bold text and high contrast do not overflow', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(
            boldText: true,
            highContrast: true,
            disableAnimations: true,
          );
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await open(tester, scale: 1.6, size: const Size(375, 667));
      await tester.tap(find.byKey(const Key('cell-17')));
      await tester.pump();
      expect(tester.takeException(), isNull);
      final ctx = tester.element(find.byType(TableScreen));
      expect(ctx.tokens.text2, ctx.tokens.text);
      await tester.pump(const Duration(milliseconds: 400));
    });
  });

  group('action row at 160% text', () {
    for (final size in [const Size(390, 844), const Size(375, 667)]) {
      testWidgets('icons and labels never overlap, $size', (tester) async {
        _size(tester, size.width, size.height);
        final c = await _controller();
        await tester.pumpWidget(
          MaterialApp(
            theme: appTheme(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.6)),
              child: child!,
            ),
            home: TableScreen(
              controller: c,
              settings: MemorySettingsStore(),
              readCoachSeen: () async => true,
              writeCoachSeen: () async {},
              installHintEligible: () => false,
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        final glyphs = {
          'Undo': find.byIcon(Icons.undo_rounded),
          'Clear': find.byIcon(Icons.delete_outline_rounded),
          'Double': find.text('×2'),
          'Rebet': find.byIcon(Icons.replay_rounded),
        };
        for (final e in glyphs.entries) {
          final icon = tester.getRect(e.value);
          final label = tester.getRect(find.text(e.key));
          expect(icon.overlaps(label), isFalse, reason: e.key);
          // The whole action keeps a 44 pt target.
          final target = tester.getRect(
            find
                .ancestor(
                  of: find.text(e.key),
                  matching: find.byType(ConstrainedBox),
                )
                .first,
          );
          expect(target.height, greaterThanOrEqualTo(44), reason: e.key);
        }
        await _finish(tester);
      });
    }
  });

  group('compact header', () {
    double balanceSize(WidgetTester tester) =>
        tester.widget<Text>(find.text(',').first).style!.fontSize!;

    Future<void> at(WidgetTester tester, double h) async {
      _size(tester, 390, h);
      final c = await _controller();
      await tester.pumpWidget(_screen(c));
      await tester.pump();
    }

    testWidgets('below 700 pt the balance is one line and smaller', (
      tester,
    ) async {
      await at(tester, 699);
      expect(balanceSize(tester), 32);
      // "Balance" sits level with the digits instead of above them.
      final label = tester.getCenter(find.text('Balance')).dy;
      final digits = tester.getCenter(find.text(',').first).dy;
      expect((label - digits).abs(), lessThan(30));
      expect(tester.getTopRight(find.byTooltip('Fairness')).dy, lessThan(60));
      expect(find.byTooltip('Settings'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('at 700 pt and up it is today\'s header', (tester) async {
      await at(tester, 700);
      expect(balanceSize(tester), 56);
      final label = tester.getBottomLeft(find.text('Balance')).dy;
      final digits = tester.getTopLeft(find.text(',').first).dy;
      expect(label, lessThanOrEqualTo(digits + 8));
      await _finish(tester);
    });
  });

  group('reduce motion', () {
    testWidgets('chips and number labels snap, no AnimatedAlign runs', (
      tester,
    ) async {
      _size(tester, 390, 844);
      final c = await _controller();
      await tester.pumpWidget(_screen(c));
      await tester.tap(find.byKey(const Key('cell-17')));
      await tester.pump();
      final aligns = tester.widgetList<AnimatedAlign>(
        find.byType(AnimatedAlign),
      );
      expect(aligns, isNotEmpty);
      for (final a in aligns) {
        expect(a.duration, Duration.zero);
      }
      await _finish(tester);
    });

    testWidgets('the result is up within a second', (tester) async {
      _size(tester, 390, 844);
      final c = await _controller();
      await tester.pumpWidget(_screen(c));
      await tester.tap(find.byKey(const Key('cell-17')));
      await tester.pump();
      await tester.tap(find.textContaining('Spin ·'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 900)),
      );
      await tester.pump(const Duration(milliseconds: 16));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 400));
      expect(c.state.phase, Phase.settled);
      expect(find.text('Next round'), findsOneWidget);
      await tester.tap(find.text('Next round'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
    });
  });

  group('review fixes', () {
    testWidgets('iOS Reduce Motion alone turns animations off', (tester) async {
      _size(tester, 390, 844);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(reduceMotion: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final c = await _controller();
      final store = MemorySettingsStore(ageOk: true);
      await tester.pumpWidget(
        RouletteApp(
          controller: c,
          settings: store,
          readSeen: () async => true,
          writeSeen: () async {},
          regions: ReservedRegions(),
          home: TableScreen(
            controller: c,
            settings: store,
            readCoachSeen: () async => true,
            writeCoachSeen: () async {},
            installHintEligible: () => false,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      final ctx = tester.element(find.byType(TableScreen));
      expect(MediaQuery.disableAnimationsOf(ctx), isTrue);

      await tester.tap(find.byKey(const Key('cell-17')));
      await tester.pump();
      await tester.tap(find.textContaining('Spin ·'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 900)),
      );
      await tester.pump(const Duration(milliseconds: 16));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 400));
      expect(c.state.phase, Phase.settled);
      expect(find.text('Next round'), findsOneWidget);
      await tester.tap(find.text('Next round'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
    });

    testWidgets('recovery word numbers 10 to 12 are never clipped', (
      tester,
    ) async {
      _size(tester, 390, 844);
      final c = await _controller();
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => showRecoveryPhraseSheet(ctx, c),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('Show phrase'));
      await tester.pump();
      final one = tester.getSize(find.text('1')).height;
      for (final n in ['10', '11', '12']) {
        expect(find.text(n), findsOneWidget);
        expect(tester.getSize(find.text(n)).height, one, reason: n);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('board labels wrap at 160% and are never ellipsized', (
      tester,
    ) async {
      _size(tester, 951, 669);
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.6)),
            child: child!,
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 330,
                height: 600,
                child: RecentSpinsBoard(
                  history: const [17, 4, 0, 36, 5, 12, 9, 30, 21, 2],
                  pocketCounts: null,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      for (final f in [
        find.textContaining('Black '),
        find.textContaining('Red '),
      ]) {
        expect(f, findsOneWidget);
        final text = tester.widget<Text>(f);
        expect(text.overflow, isNot(TextOverflow.ellipsis));
        expect(tester.getRect(f).right, lessThanOrEqualTo(330));
      }
    });

    testWidgets('Lucky phrase value goes under the label at large text', (
      tester,
    ) async {
      _size(tester, 390, 844);
      final c = await _controller();
      final long = 'a very long lucky phrase that would never fit one line';
      await c.setClientSeed(long);
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.6)),
            child: child!,
          ),
          home: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => showSettingsSheet(
                ctx,
                controller: c,
                settings: MemorySettingsStore(),
                autoSpin: true,
                onAutoSpin: (_) {},
                onReset: () {},
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final value = find.text(long);
      expect(value, findsOneWidget);
      expect(tester.widget<Text>(value).overflow, isNot(TextOverflow.ellipsis));
      expect(
        tester.getTopLeft(value).dy,
        greaterThan(tester.getBottomLeft(find.text('Lucky phrase')).dy - 1),
      );
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(milliseconds: 400));
    });
  });

  test('the table spells a spot the way the actions do', () {
    expect(TableLayout.spokenName(BetSpot.split(17, 20)), 'Split 17 and 20');
    expect(TableLayout.spokenName(BetSpot.street(0)), 'Street 1 to 3');
    expect(TableLayout.spokenName(BetSpot.sixLine(4)), 'Six line 13 to 18');
    expect(TableLayout.spokenName(BetSpot.even(BetKind.red)), 'Red');
    expect(
      TableLayout.lineBetsOn(17).every((s) => s.kind != BetKind.straight),
      isTrue,
    );
  });
}
