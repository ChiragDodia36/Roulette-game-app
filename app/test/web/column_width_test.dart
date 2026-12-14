import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/app.dart';
import 'package:roulette_app/info/intro_screen.dart';

// P3-C: the intro, table and sheets share a centred column of at most 480.

void _size(WidgetTester tester, double w, double h) {
  tester.view.physicalSize = Size(w, h);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

class _Sheet extends StatelessWidget {
  const _Sheet();
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: TextButton(
        onPressed: () => showModalBottomSheet<void>(
          context: context,
          builder: (_) => const SizedBox(
            key: ValueKey('sheet'),
            height: 200,
            width: double.infinity,
          ),
        ),
        child: const Text('open'),
      ),
    ),
  );
}

void main() {
  for (final (w, h) in [(1024.0, 768.0), (768.0, 1024.0)]) {
    testWidgets('intro is a centred 480 column at ${w}x$h', (tester) async {
      _size(tester, w, h);
      await tester.pumpWidget(
        RouletteApp(
          readSeen: () async => false,
          writeSeen: () async {},
          home: const SizedBox(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      final rect = tester.getRect(find.byType(IntroScreen));
      expect(rect.width, lessThanOrEqualTo(480));
      expect(rect.center.dx, closeTo(w / 2, 0.5));
      final mq = MediaQuery.of(tester.element(find.byType(IntroScreen)));
      expect(mq.size.width, lessThanOrEqualTo(480));
    });

    testWidgets('sheets stay inside the column at ${w}x$h', (tester) async {
      _size(tester, w, h);
      await tester.pumpWidget(
        RouletteApp(
          readSeen: () async => true,
          writeSeen: () async {},
          home: const _Sheet(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('open'));
      await tester.pump(const Duration(milliseconds: 400));
      final rect = tester.getRect(find.byKey(const ValueKey('sheet')));
      expect(rect.width, lessThanOrEqualTo(480));
      expect(rect.center.dx, closeTo(w / 2, 0.5));
    });
  }

  testWidgets('a phone is unchanged (full width)', (tester) async {
    _size(tester, 390, 844);
    await tester.pumpWidget(
      RouletteApp(
        readSeen: () async => false,
        writeSeen: () async {},
        home: const SizedBox(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.getSize(find.byType(IntroScreen)).width, 390);
  });
}
