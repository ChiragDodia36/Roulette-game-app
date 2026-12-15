import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/app.dart';
import 'package:roulette_app/layout/pane_scope.dart';
import 'package:roulette_app/layout/reserved_regions.dart';
import 'package:roulette_app/settings/settings_store.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_app/state/game_store.dart';
import 'package:roulette_app/table/table_screen.dart';

final _fold = Rect.fromLTRB(464, 0, 488, 669);

void _size(WidgetTester tester, double w, double h) {
  tester.view.physicalSize = Size(w, h);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<GameController> _open(
  WidgetTester tester, {
  List<ReservedRegion>? regions,
}) async {
  final c = GameController(MemoryGameStore());
  addTearDown(c.dispose);
  await tester.pumpWidget(
    RouletteApp(
      controller: c,
      settings: MemorySettingsStore(),
      readSeen: () async => true,
      writeSeen: () async {},
      regions: ReservedRegions(
        enabled: true,
        initial: regions ?? [ReservedRegion(RegionKind.division, _fold)],
      ),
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
  return c;
}

void main() {
  testWidgets('split: a sheet matches the control pane edges exactly', (
    tester,
  ) async {
    _size(tester, 951, 669);
    tester.view.padding = const FakeViewPadding(right: 84, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(right: 84, bottom: 34);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    await _open(tester);
    final pane = PaneScope.of(
      tester.element(find.byType(TableScreen)),
    ).control!;
    expect(pane.right, 951 - 84);
    for (final tip in ['Settings', 'Rules']) {
      await tester.tap(find.byTooltip(tip));
      await tester.pump(const Duration(milliseconds: 500));
      final sheet = tester.getRect(
        find
            .descendant(
              of: find.byType(InControlPane),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(sheet.left, closeTo(pane.left, 1), reason: tip);
      expect(sheet.right, closeTo(pane.right, 1), reason: tip);
      Navigator.of(tester.element(find.byType(InControlPane).first)).pop();
      await tester.pump(const Duration(milliseconds: 500));
    }
  });

  testWidgets('split: grid left of the fold, Spin right, nothing on the fold', (
    tester,
  ) async {
    _size(tester, 951, 669);
    await _open(tester);
    await tester.tap(find.byKey(const Key('cell-17')));
    await tester.pump();

    final cell = tester.getRect(find.byKey(const Key('cell-17')));
    final spin = tester.getRect(find.textContaining('Spin ·'));
    expect(cell.right, lessThanOrEqualTo(_fold.left));
    expect(spin.left, greaterThanOrEqualTo(_fold.right));

    final taps = find.byWidgetPredicate(
      (w) => w is GestureDetector || w is InkResponse,
    );
    for (final e in taps.evaluate()) {
      final r = tester.getRect(find.byElementPredicate((x) => x == e));
      expect(
        r.overlaps(_fold),
        isFalse,
        reason: '${e.widget} crosses the fold',
      );
    }
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('split: sheets open inside the control pane', (tester) async {
    _size(tester, 951, 669);
    await _open(tester);
    for (final tip in ['Rules', 'Fairness', 'Settings']) {
      await tester.tap(find.byTooltip(tip));
      await tester.pump(const Duration(milliseconds: 500));
      final sheet = tester.getRect(
        find
            .descendant(
              of: find.byType(InControlPane),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(sheet.left, greaterThanOrEqualTo(_fold.right), reason: tip);
      expect(sheet.right, lessThanOrEqualTo(951 - 0.0), reason: tip);
      Navigator.of(tester.element(find.byType(InControlPane).first)).pop();
      await tester.pump(const Duration(milliseconds: 500));
    }
  });

  testWidgets('a phone width keeps the single column, split follows resize', (
    tester,
  ) async {
    _size(tester, 390, 844);
    final c = await _open(tester);
    expect(
      PaneScope.of(tester.element(find.byType(TableScreen))).isSplit,
      isFalse,
    );
    await tester.tap(find.byKey(const Key('cell-17')));
    await tester.pump();
    expect(c.state.table.total, greaterThan(0));

    _size(tester, 951, 669);
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      PaneScope.of(tester.element(find.byType(TableScreen))).isSplit,
      isTrue,
    );
    expect(find.textContaining('on the table'), findsOneWidget);
    expect(c.state.table.total, greaterThan(0));
    await tester.pump(const Duration(milliseconds: 400));
  });
}
