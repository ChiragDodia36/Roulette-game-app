import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/fairness/fairness_sheet.dart';
import 'package:roulette_app/fairness/verify_screen.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_app/state/game_store.dart';
import 'package:roulette_app/theme/app_theme.dart';
import 'package:roulette_engine/roulette_engine.dart';

SeedSource _seeds() {
  var n = 0;
  return () {
    n++;
    return List<int>.generate(32, (i) => (n * 31 + i * 7 + 3) & 0xFF);
  };
}

Future<GameController> _played() async {
  final c = GameController(MemoryGameStore(), seeds: _seeds());
  addTearDown(c.dispose);
  await c.init();
  c.place(BetSpot.straight(17));
  await c.spin();
  await c.finishSpin();
  c.nextRound();
  return c;
}

const _debounce = Duration(milliseconds: 400);

Widget _app(Widget home) => MaterialApp(theme: appTheme(), home: home);

void main() {
  const honesty =
      'Right now Tableside runs on your device, so the device also makes '
      'the server seed. The code is open source, so you can check exactly '
      'how every spin is made.';

  test('cliCommand shell-quotes the client seed', () {
    const r = RoundRecord(
      nonce: 4,
      clientSeed: "it's 🎲 ok",
      serverSeedHex: 'ab',
      commitment: 'cd',
      pocket: 9,
      staked: 0,
      returned: 0,
    );
    final cmd = VerifyScreen.cliCommand(r);
    expect(cmd, contains("--client-seed 'it'\\''s 🎲 ok'"));
    for (final f in [
      '--server-seed ab',
      '--commitment cd',
      '--nonce 4',
      '--pocket 9',
    ]) {
      expect(cmd, contains(f));
    }
  });

  testWidgets('VerifyScreen passes for a real round', (tester) async {
    final c = await _played();
    await tester.pumpWidget(_app(VerifyScreen(record: c.state.rounds.first)));
    // Headline plus two detail rows, all icons (no glyph characters).
    expect(find.byIcon(Icons.check_circle_rounded), findsNWidgets(3));
    expect(find.byIcon(Icons.cancel_rounded), findsNothing);
    expect(find.textContaining('✓'), findsNothing);
    expect(find.text('Matches'), findsOneWidget);
    // Spin N is 1-based; the raw nonce is labelled as such.
    final n = c.state.rounds.first.nonce;
    expect(
      find.text(
        'Spin ${n + 1} came out exactly as it was locked in '
        'before you bet.',
      ),
      findsOneWidget,
    );
    expect(find.text('Nonce', skipOffstage: false), findsOneWidget);
    expect(find.text('Spin number', skipOffstage: false), findsNothing);
    await tester.pump(_debounce);
  });

  testWidgets('VerifyScreen flags a tampered pocket', (tester) async {
    final c = await _played();
    final r = c.state.rounds.first;
    final bad = RoundRecord(
      nonce: r.nonce,
      clientSeed: r.clientSeed,
      serverSeedHex: r.serverSeedHex,
      commitment: r.commitment,
      pocket: (r.pocket + 1) % 37,
      staked: r.staked,
      returned: r.returned,
    );
    final sem = tester.ensureSemantics();
    await tester.pumpWidget(_app(VerifyScreen(record: bad)));
    expect(
      find.bySemanticsLabel(RegExp("^Pocket ${r.pocket}: doesn't match")),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp('^Hash matches commitment: matches')),
      findsOneWidget,
    );
    sem.dispose();
    expect(find.byIcon(Icons.cancel_rounded), findsNWidgets(2));
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    expect(find.textContaining('✗'), findsNothing);
    await tester.pump(_debounce);
  });

  testWidgets('Verify last spin shows a plain result inline', (tester) async {
    final c = await _played();
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (ctx) => TextButton(
            onPressed: () => showFairnessSheet(ctx, c),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Matches'), findsNothing);
    await tester.tap(find.text('Verify last spin'));
    await tester.pump();
    expect(find.text('Matches'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    expect(find.textContaining('✓'), findsNothing);
    await tester.pump(_debounce);
  });

  testWidgets('Fairness sheet shows proof info and gates editing', (
    tester,
  ) async {
    final c = GameController(MemoryGameStore(), seeds: _seeds());
    addTearDown(c.dispose);
    await c.init();
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (ctx) => TextButton(
            onPressed: () => showFairnessSheet(ctx, c),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Every spin is fair'), findsOneWidget);
    // The technical details start collapsed.
    expect(find.text(c.state.fairness.commitment), findsNothing);
    await tester.tap(find.text('Advanced'));
    await tester.pumpAndSettle();
    expect(find.text(c.state.fairness.commitment), findsOneWidget);
    // Spin N is 1-based; the raw nonce is a labelled input.
    expect(find.text('Next spin', skipOffstage: false), findsOneWidget);
    expect(find.text('Spin 1', skipOffstage: false), findsOneWidget);
    expect(
      find.text('Nonce 0, the count the check uses.', skipOffstage: false),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(find.text(honesty), 200);
    expect(find.text(honesty), findsOneWidget);
    expect(
      find.text(
        'No rounds yet. Spin once to check a result here.',
        skipOffstage: false,
      ),
      findsOneWidget,
    );

    TextButton edit() =>
        tester.widget<TextButton>(find.widgetWithText(TextButton, 'Edit'));
    expect(edit().onPressed, isNotNull);

    await tester.ensureVisible(find.text('Edit'));
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Use 1 to 64 characters.'), findsOneWidget);
    // The error clears as soon as the text is valid, and the table never
    // got its own message.
    expect(c.message, isNull);
    // 33 emoji are 33 characters, even though they are 66 UTF-16 units.
    await tester.enterText(find.byType(TextField), '🎲' * 33);
    await tester.pump();
    expect(find.text('Use 1 to 64 characters.'), findsNothing);
    await tester.enterText(find.byType(TextField), 'lucky');
    await tester.pump();
    expect(find.text('Use 1 to 64 characters.'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    c.place(BetSpot.straight(5));
    await tester.runAsync(c.spin);
    await tester.pump();
    expect(edit().onPressed, isNull);
    await tester.runAsync(c.finishSpin);
    await tester.pump(_debounce);
  });
}
