import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_app/state/game_store.dart';
import 'package:roulette_app/table/table_screen.dart';
import 'package:roulette_app/theme/app_theme.dart';
import 'package:roulette_app/web/install_hint.dart';
import 'package:roulette_engine/roulette_engine.dart';

// P3-C: the Add to Home Screen hint on the table screen.

const _hintText =
    'Add Tableside to your Home Screen: tap Share, then Add to Home Screen.';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

class _Rig {
  _Rig({this.eligible = true, this.seen = false, this.coachSeen = true});
  final bool eligible;
  bool seen;
  final bool coachSeen;
  late final GameController c;

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    c = GameController(MemoryGameStore());
    addTearDown(c.dispose);
    await c.init();
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: TableScreen(
          controller: c,
          readCoachSeen: () async => coachSeen,
          writeCoachSeen: () async {},
          installHintEligible: () => eligible,
          readInstallHintSeen: () async => seen,
          writeInstallHintSeen: () async => seen = true,
        ),
      ),
    );
    await _settle(tester);
  }
}

void main() {
  testWidgets('shown in an iOS Safari tab that has not seen it', (
    tester,
  ) async {
    await _Rig().pump(tester);
    expect(find.text(_hintText), findsOneWidget);
    final box = tester.getSize(find.byTooltip('Dismiss'));
    expect(box.width, greaterThanOrEqualTo(44));
    expect(box.height, greaterThanOrEqualTo(44));
  });

  testWidgets('hidden when not eligible (standalone or other browser)', (
    tester,
  ) async {
    await _Rig(eligible: false).pump(tester);
    expect(find.text(_hintText), findsNothing);
  });

  testWidgets('hidden once seen', (tester) async {
    await _Rig(seen: true).pump(tester);
    expect(find.text(_hintText), findsNothing);
  });

  testWidgets('dismiss hides it and stores the flag', (tester) async {
    final rig = _Rig();
    await rig.pump(tester);
    await tester.tap(find.byTooltip('Dismiss'));
    await _settle(tester);
    expect(find.text(_hintText), findsNothing);
    expect(rig.seen, isTrue);
  });

  testWidgets('waits for the bet tips to go, never overlapping them', (
    tester,
  ) async {
    final rig = _Rig(coachSeen: false);
    await rig.pump(tester);
    expect(find.text('Got it'), findsOneWidget);
    expect(find.text(_hintText), findsNothing);

    // Placing a chip leaves the tip alone; only "Got it" removes it.
    rig.c.selectChip(10);
    rig.c.place(BetSpot.even(BetKind.red));
    await _settle(tester);
    expect(find.text(_hintText), findsNothing);
    await tester.tap(find.text('Got it'));
    await _settle(tester);
    expect(find.text('Got it'), findsNothing);
    expect(find.text(_hintText), findsOneWidget);
  });

  group('isIosSafariTab', () {
    const safari =
        'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) '
        'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 '
        'Mobile/15E148 Safari/604.1';
    bool check(
      String ua, {
      String platform = 'iPhone',
      int touch = 5,
      bool standalone = false,
    }) => isIosSafariTab(
      userAgent: ua,
      platform: platform,
      touchPoints: touch,
      standalone: standalone,
    );

    test('iPhone Safari tab', () => expect(check(safari), isTrue));
    test(
      'Home Screen app',
      () => expect(check(safari, standalone: true), isFalse),
    );
    test(
      'iPadOS posing as a Mac',
      () => expect(
        check(
          'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 '
          '(KHTML, like Gecko) Version/18.0 Safari/605.1.15',
          platform: 'MacIntel',
        ),
        isTrue,
      ),
    );
    test(
      'a real Mac (no touch)',
      () => expect(
        check(
          'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15',
          platform: 'MacIntel',
          touch: 0,
        ),
        isFalse,
      ),
    );
    test(
      'in-app web view (no Safari token)',
      () => expect(
        check(
          'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) '
          'AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148',
        ),
        isFalse,
      ),
    );
    test(
      'Chrome on iPhone',
      () => expect(check('$safari CriOS/120.0 Mobile'), isFalse),
    );
    test(
      'Android Chrome',
      () => expect(
        check(
          'Mozilla/5.0 (Linux; Android 14) Chrome/120',
          platform: 'Linux armv8l',
        ),
        isFalse,
      ),
    );
  });
}
