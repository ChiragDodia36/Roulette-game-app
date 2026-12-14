import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_app/state/game_store.dart';
import 'package:roulette_app/table/table_geometry.dart';
import 'package:roulette_app/table/table_layout.dart';
import 'package:roulette_app/theme/app_theme.dart';
import 'package:roulette_engine/roulette_engine.dart';

const _size = Size(390, 640);
final _geo = TableGeometry(_size);

Future<GameController> _pumpTable(WidgetTester tester) async {
  final c = GameController(MemoryGameStore(), seeds: () => List.filled(32, 7));
  addTearDown(c.dispose);
  await c.init();
  await tester.pumpWidget(
    MaterialApp(
      theme: appTheme(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: _size.width,
            height: _size.height,
            child: TableLayout(controller: c),
          ),
        ),
      ),
    ),
  );
  return c;
}

/// Lets the controller's debounced save fire so no timer is left pending.
Future<void> _settle(WidgetTester tester) =>
    tester.pump(const Duration(milliseconds: 400));

/// Widget point to global point (the table sits at the top-left).
Offset _g(WidgetTester tester, Offset local) =>
    tester.getTopLeft(find.byType(TableLayout)) + local;

Offset _table(WidgetTester tester, double x, double y) =>
    _g(tester, _geo.toWidget(Offset(x, y)));

void main() {
  testWidgets('tap on 17 places a straight', (tester) async {
    final c = await _pumpTable(tester);
    await tester.tapAt(_g(tester, _geo.cellRect(17).center));
    await tester.pump();
    expect(c.state.table.stacks, {BetSpot.straight(17): 10});
    await _settle(tester);
  });

  testWidgets('slide to the 17/20 line places that split', (tester) async {
    final c = await _pumpTable(tester);
    final g = await tester.startGesture(_g(tester, _geo.cellRect(17).center));
    await g.moveTo(_table(tester, 1.5, 6.0));
    await g.up();
    await tester.pump();
    expect(c.state.table.stacks, {BetSpot.split(17, 20): 10});
    await _settle(tester);
  });

  testWidgets('sliding off the table cancels', (tester) async {
    final c = await _pumpTable(tester);
    final g = await tester.startGesture(_g(tester, _geo.cellRect(17).center));
    await g.moveTo(const Offset(380, 700));
    await g.up();
    await tester.pump();
    expect(c.state.table.stacks, isEmpty);
    await _settle(tester);
  });

  testWidgets('outside strips place red and 2nd dozen', (tester) async {
    final c = await _pumpTable(tester);
    await tester.tap(
      find.byKey(
        const Key(
          'spot-red:1-3-5-7-9-12-14-16-18-19-'
          '21-23-25-27-30-32-34-36',
        ),
      ),
    );
    await tester.tap(find.text('2nd 12'));
    await tester.pump();
    expect(c.state.table.stacks, {
      BetSpot.even(BetKind.red): 10,
      BetSpot.dozen(2): 10,
    });
    await _settle(tester);
  });

  testWidgets('does nothing once the round is locked', (tester) async {
    final c = await _pumpTable(tester);
    await tester.tapAt(_g(tester, _geo.cellRect(17).center));
    await tester.pump();
    await c.spin();
    await tester.pump();
    expect(c.state.phase, isNot(Phase.betting));
    final before = c.state.table;
    await tester.tapAt(_g(tester, _geo.cellRect(5).center));
    await tester.pump();
    expect(c.state.table, before);
    expect(c.state.table.stacks.containsKey(BetSpot.straight(5)), isFalse);
    await _settle(tester);
  });

  testWidgets('a second pointer is ignored while the first is down', (
    tester,
  ) async {
    final c = await _pumpTable(tester);
    final a = await tester.startGesture(
      _g(tester, _geo.cellRect(17).center),
      pointer: 1,
    );
    final b = await tester.startGesture(
      _g(tester, _geo.cellRect(5).center),
      pointer: 2,
    );
    await b.up();
    await a.up();
    await tester.pump();
    expect(c.state.table.stacks, {BetSpot.straight(17): 10});
    await _settle(tester);
  });

  testWidgets('label shows during a press and goes after release', (
    tester,
  ) async {
    await _pumpTable(tester);
    final g = await tester.startGesture(_g(tester, _geo.cellRect(17).center));
    await tester.pump();
    expect(find.text('Straight 17 · 35 to 1'), findsOneWidget);
    await g.up();
    await tester.pump();
    expect(find.text('Straight 17 · 35 to 1'), findsNothing);
    await _settle(tester);
  });

  testWidgets('long press previews with a cover count and does not place', (
    tester,
  ) async {
    final c = await _pumpTable(tester);
    final g = await tester.startGesture(_g(tester, _geo.cellRect(17).center));
    await tester.pump(const Duration(milliseconds: 550));
    expect(find.textContaining('covers 1'), findsOneWidget);
    await g.up();
    await tester.pump();
    expect(c.state.table.stacks, isEmpty);
    await _settle(tester);
  });

  testWidgets('moving more than 10 pt before 500 ms still places', (
    tester,
  ) async {
    final c = await _pumpTable(tester);
    final start = _g(tester, _geo.cellRect(17).center);
    final g = await tester.startGesture(start);
    await g.moveTo(start + const Offset(12, 0));
    await tester.pump(const Duration(milliseconds: 600));
    await g.moveTo(start);
    await g.up();
    await tester.pump();
    expect(c.state.table.stacks, {BetSpot.straight(17): 10});
    await _settle(tester);
  });

  testWidgets('dragging over a number never places a bet', (tester) async {
    final c = await _pumpTable(tester);
    final start = _g(tester, _geo.cellRect(17).center);
    final g = await tester.startGesture(start);
    await g.moveTo(start - const Offset(0, 40));
    await g.up();
    await tester.pump();
    expect(c.state.table.stacks, isEmpty);
    // A plain tap still places.
    await tester.tapAt(start);
    await tester.pump();
    expect(c.state.table.stacks, {BetSpot.straight(17): 10});
    await _settle(tester);
  });

  testWidgets('short window scales the table and 17 is still tappable', (
    tester,
  ) async {
    final c = GameController(
      MemoryGameStore(),
      seeds: () => List.filled(32, 7),
    );
    addTearDown(c.dispose);
    await c.init();
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 390,
              height: 300,
              child: TableLayout(controller: c),
            ),
          ),
        ),
      ),
    );
    expect(
      tester.getSize(find.byType(TableLayout)).height,
      lessThanOrEqualTo(300),
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('cell-17')));
    await tester.pump();
    expect(c.state.table.stacks, {BetSpot.straight(17): 10});
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('semantics: number cells place via onTap and report stacks', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final c = await _pumpTable(tester);
    expect(find.bySemanticsLabel('17, black'), findsOneWidget);
    tester.semantics.tap(find.semantics.byLabel('17, black'));
    await tester.pump();
    expect(c.state.table.stacks, {BetSpot.straight(17): 10});
    expect(find.bySemanticsLabel('17, black, 10 on it'), findsOneWidget);
    expect(find.bySemanticsLabel('Red, pays 1 to 1'), findsOneWidget);
    await _settle(tester);
    handle.dispose();
  });

  testWidgets('number label slides left when a straight bet lands', (
    tester,
  ) async {
    final c = await _pumpTable(tester);
    final label = find.descendant(
      of: find.byKey(const Key('cell-17')),
      matching: find.text('17'),
    );
    final cell = tester.getCenter(find.byKey(const Key('cell-17'))).dx;
    expect(tester.getCenter(label).dx, closeTo(cell, 1));
    c.place(BetSpot.straight(17));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.getCenter(label).dx, lessThan(cell - 4));
    await _settle(tester);
  });

  group('TableGeometry', () {
    test('outside chips sit below or right of the label', () {
      final d = _geo.rectOfOutside(BetSpot.dozen(2));
      expect(_geo.anchorOf(BetSpot.dozen(2)).dy, greaterThan(d.center.dy));
      final col = _geo.rectOfOutside(BetSpot.column(1));
      expect(_geo.anchorOf(BetSpot.column(1)).dx, greaterThan(col.center.dx));
    });

    test('toWidget inverts toTable', () {
      for (final p in const [
        Offset(10, 20),
        Offset(200, 333),
        Offset(389, 600),
      ]) {
        final q = _geo.toWidget(_geo.toTable(p));
        expect((q - p).distance, lessThan(1e-9));
      }
    });

    test('every spot resolves back from its anchor', () {
      for (final s in BetSpot.allSpots()) {
        expect(_geo.spotAt(_geo.anchorOf(s)), s, reason: s.id);
      }
    });

    test('straight chips sit right of the cell centre and resolve back', () {
      for (var n = 1; n <= 36; n++) {
        final a = _geo.anchorOf(BetSpot.straight(n));
        expect(a.dx, greaterThan(_geo.cellRect(n).center.dx), reason: '$n');
        expect(_geo.spotAt(a), BetSpot.straight(n), reason: '$n');
      }
    });

    test('the empty corners beside zero and the 2:1 row are not bets', () {
      final w = _geo.size.width, h = _geo.cellH;
      expect(_geo.spotAt(Offset(w - 4, h / 2)), isNull);
      expect(_geo.spotAt(Offset(w - 4, 13.5 * h)), isNull);
    });

    test('names', () {
      expect(TableLayout.betName(BetSpot.corner(17)), 'Corner 17·18·20·21');
      expect(TableLayout.betName(BetSpot.sixLine(4)), 'Six line 13–18');
      expect(TableLayout.betName(BetSpot.dozen(1)), '1st 12');
    });
  });
}
