import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/app.dart';
import 'package:roulette_app/info/intro_screen.dart';
import 'package:roulette_app/layout/pane_scope.dart';
import 'package:roulette_app/layout/reserved_regions.dart';
import 'package:roulette_app/settings/settings_store.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_app/state/game_store.dart';
import 'package:roulette_app/table/chip_selector.dart';
import 'package:roulette_app/table/table_screen.dart';
import 'package:roulette_app/theme/app_theme.dart';

void _size(WidgetTester tester, double w, double h) {
  tester.view.physicalSize = Size(w, h);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('the gate moves into one pane when the fold turns active', (
    tester,
  ) async {
    _size(tester, 951, 669);
    final regions = ReservedRegions(enabled: true);
    final c = GameController(MemoryGameStore());
    addTearDown(c.dispose);
    await tester.pumpWidget(
      RouletteApp(
        controller: c,
        settings: MemorySettingsStore(),
        readSeen: () async => false,
        writeSeen: () async {},
        regions: regions,
        home: const SizedBox(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    final flat = tester.getRect(find.byType(IntroScreen));
    expect(flat.center.dx, closeTo(951 / 2, 1));

    regions.value = [
      ReservedRegion(
        RegionKind.division,
        const Rect.fromLTRB(455, 0, 495, 669),
      ),
    ];
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      tester.getRect(find.byType(IntroScreen)).left,
      greaterThanOrEqualTo(495),
    );

    regions.value = const [];
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      tester.getRect(find.byType(IntroScreen)).center.dx,
      closeTo(951 / 2, 1),
    );
  });

  for (final w in [300.0, 240.0, 200.0]) {
    testWidgets('the chip row fits or scrolls at $w, never overflows', (
      tester,
    ) async {
      _size(tester, 800, 600);
      final c = GameController(MemoryGameStore());
      addTearDown(c.dispose);
      await c.init();
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: w,
                child: ChipSelector(controller: c),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      for (final chip in tester.widgetList<Semantics>(
        find.bySemanticsLabel(RegExp('^Chip ')),
      )) {
        expect(chip, isNotNull);
      }
      final first = tester.getSize(find.bySemanticsLabel('Chip 10'));
      expect(first.width, greaterThanOrEqualTo(44));
    });
  }

  testWidgets('a phone sheet starts below the status bar inset', (
    tester,
  ) async {
    _size(tester, 390, 500);
    tester.view.padding = const FakeViewPadding(top: 59);
    tester.view.viewPadding = const FakeViewPadding(top: 59);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    final c = GameController(MemoryGameStore());
    addTearDown(c.dispose);
    await c.init();
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: TableScreen(
          controller: c,
          readCoachSeen: () async => true,
          writeCoachSeen: () async {},
          installHintEligible: () => false,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byTooltip('Rules'));
    await tester.pump(const Duration(milliseconds: 600));
    final sheet = tester.getRect(find.byType(Material).last);
    expect(sheet.top, greaterThanOrEqualTo(59));
  });

  testWidgets('a short landscape phone still splits, grid rows stay usable', (
    tester,
  ) async {
    _size(tester, 874, 402);
    tester.view.padding = const FakeViewPadding(left: 62, right: 62);
    tester.view.viewPadding = const FakeViewPadding(left: 62, right: 62);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    final c = GameController(MemoryGameStore());
    addTearDown(c.dispose);
    await tester.pumpWidget(
      RouletteApp(
        controller: c,
        settings: MemorySettingsStore(),
        readSeen: () async => true,
        writeSeen: () async {},
        regions: ReservedRegions(enabled: true),
        home: TableScreen(
          controller: c,
          readCoachSeen: () async => true,
          writeCoachSeen: () async {},
          installHintEligible: () => false,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    final layout = PaneScope.of(tester.element(find.byType(TableScreen)));
    expect(layout.isSplit, isTrue);
    expect(layout.control!.width, greaterThanOrEqualTo(340));
    expect(layout.table!.width, greaterThanOrEqualTo(300));
    // Row pitch (cell plus gap) stays at the 28 pt floor; a short pane scrolls.
    final pitch =
        tester.getTopLeft(find.byKey(const Key('cell-17'))).dy -
        tester.getTopLeft(find.byKey(const Key('cell-14'))).dy;
    expect(pitch.abs(), greaterThanOrEqualTo(28));
    expect(tester.takeException(), isNull);
  });
}
