import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/settings/recovery_sheets.dart';
import 'package:roulette_app/theme/app_theme.dart';

// A pull-down on a showPanel sheet closes it, with iOS bouncing physics:
// from the top of the list, from the header, and not for short or split pulls.

Widget _app({bool enableDrag = true}) => MaterialApp(
  theme: appTheme(),
  home: Builder(
    builder: (context) => Scaffold(
      body: TextButton(
        onPressed: () => showPanel<void>(
          context,
          Scaffold(
            body: ListView(
              children: [
                const PanelHeader('Settings'),
                for (var i = 0; i < 30; i++)
                  SizedBox(height: 56, child: Text('row $i')),
              ],
            ),
          ),
          enableDrag: enableDrag,
        ),
        child: const Text('open'),
      ),
    ),
  ),
);

Future<void> _open(WidgetTester tester, {bool enableDrag = true}) async {
  await tester.pumpWidget(_app(enableDrag: enableDrag));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  expect(find.text('Settings'), findsOneWidget);
}

/// A widget test on iOS, so lists bounce.
void iosTest(String name, Future<void> Function(WidgetTester) body) =>
    platformTest(name, TargetPlatform.iOS, body);

void platformTest(
  String name,
  TargetPlatform platform,
  Future<void> Function(WidgetTester) body,
) => testWidgets(name, (tester) async {
  debugDefaultTargetPlatformOverride = platform;
  try {
    await body(tester);
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
});

void main() {
  // Clamping physics adds each overscroll up, so it needs its own check.
  platformTest(
    'two short pulls on a clamping list do not add up',
    TargetPlatform.android,
    (tester) async {
      await _open(tester);
      final g = await tester.startGesture(tester.getCenter(find.text('row 2')));
      await g.moveBy(const Offset(0, 30)); // taken up by the drag slop
      await g.moveBy(const Offset(0, 60));
      await g.moveBy(const Offset(0, -40)); // back into range: list scrolls
      await g.moveBy(const Offset(0, 100));
      await g.up();
      await tester.pumpAndSettle();
      expect(find.text('Settings'), findsOneWidget);
    },
  );

  iosTest('a pull from a list row closes the sheet', (tester) async {
    await _open(tester);
    await tester.timedDrag(
      find.text('row 2'),
      const Offset(0, 220),
      const Duration(milliseconds: 400),
    );
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsNothing);
  });

  iosTest('a pull from the header closes the sheet', (tester) async {
    await _open(tester);
    await tester.timedDrag(
      find.text('Settings'),
      const Offset(0, 220),
      const Duration(milliseconds: 400),
    );
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsNothing);
  });

  iosTest('a fling down from the top closes the sheet', (tester) async {
    await _open(tester);
    await tester.fling(find.text('row 2'), const Offset(0, 300), 1500);
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsNothing);
  });

  iosTest('a short pull springs back and the sheet stays', (tester) async {
    await _open(tester);
    await tester.timedDrag(
      find.text('row 2'),
      const Offset(0, 40),
      const Duration(milliseconds: 400),
    );
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsOneWidget);
  });

  iosTest('two short pulls in one touch do not add up', (tester) async {
    await _open(tester);
    final g = await tester.startGesture(tester.getCenter(find.text('row 2')));
    // Pull down ~40 pt past the top, back into the list, then ~40 pt again.
    await g.moveBy(const Offset(0, 30)); // taken up by the drag slop
    await g.moveBy(const Offset(0, 70));
    await g.moveBy(const Offset(0, -100));
    await g.moveBy(const Offset(0, 70));
    await g.up();
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsOneWidget);
  });

  iosTest('enableDrag false leaves the sheet alone', (tester) async {
    await _open(tester, enableDrag: false);
    await tester.timedDrag(
      find.text('row 2'),
      const Offset(0, 220),
      const Duration(milliseconds: 400),
    );
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsOneWidget);
  });

  iosTest('the close button still closes it', (tester) async {
    await _open(tester);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsNothing);
  });
}
