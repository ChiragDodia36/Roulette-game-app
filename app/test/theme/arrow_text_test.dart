import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/theme/arrow_text.dart';

void main() {
  testWidgets('draws the arrow from the icon font and reads "a to b"', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: ArrowText('100', '200', style: TextStyle())),
      ),
    );
    final text = tester.widget<Text>(find.byType(Text));
    final plain = text.textSpan!.toPlainText();
    expect(plain, isNot(contains('→')));
    expect(plain, startsWith('100 '));
    expect(plain, endsWith(' 200'));
    expect(find.bySemanticsLabel('100 to 200'), findsOneWidget);
    handle.dispose();
  });
}
