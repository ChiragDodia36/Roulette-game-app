import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/net/account_store.dart';
import 'package:roulette_app/net/api_client.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_app/state/game_store.dart';
import 'package:roulette_app/table/chip_selector.dart';
import 'package:roulette_app/table/guide_glow.dart';
import 'package:roulette_app/table/table_screen.dart';
import 'package:roulette_app/table/waking_rotor.dart';
import 'package:roulette_app/theme/app_theme.dart';
import 'package:roulette_engine/roulette_engine.dart';

import 'server/fake_server.dart';

// P4-C: the guided first bet and the "Waking the table" rotor.

SeedSource _seeds() {
  var n = 0;
  return () {
    n++;
    return List<int>.generate(32, (i) => (n * 31 + i * 7 + 3) & 0xFF);
  };
}

Duration Function() _clockOf(WidgetTester tester) {
  final origin = tester.binding.clock.now();
  return () => tester.binding.clock.now().difference(origin);
}

Widget _app(Widget home, {bool reduced = false}) => MaterialApp(
  theme: appTheme(),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
    child: child!,
  ),
  home: home,
);

void _size(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

final _red = BetSpot.even(BetKind.red);
final _glow = find.byType(GuideGlow);
final _chipGlow = find.descendant(
  of: find.byType(ChipSelector),
  matching: find.byType(GuideGlow),
);
final _cellGlow = find.byKey(const Key('guide-spot'));
const _step0 = 'Pick a chip: tap the 100 chip.';
const _step1 = 'Now tap Red to place your bet.';
const _plain =
    'Tap a number to bet. Tap a line for a split or corner, › for a row.';
const _done = 'Nice. Press Spin when you\'re ready.';

/// Holds the connection's retry wait until a test opens it.
class _Gate {
  bool open = false;
}

class _Rig {
  _Rig(this.tester, {this.reduced = false, this.coachSeen = false});

  final WidgetTester tester;
  final bool reduced;
  bool coachSeen;
  int written = 0;
  late final GameController c;

  Future<void> pump() async {
    _size(tester);
    c = GameController(MemoryGameStore(), seeds: _seeds());
    addTearDown(c.dispose);
    await c.init();
    await tester.pumpWidget(
      _app(
        TableScreen(
          controller: c,
          clock: _clockOf(tester),
          readCoachSeen: () async => coachSeen,
          writeCoachSeen: () async {
            written++;
            coachSeen = true;
          },
        ),
        reduced: reduced,
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }

  /// Unmounts and lets the debounced save fire.
  Future<void> end() async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }
}

Finder _chipText(String v) =>
    find.descendant(of: find.byType(ChipSelector), matching: find.text(v));

Finder _chip(int v) => find.descendant(
  of: find.byType(ChipSelector),
  matching: find.bySemanticsLabel('Chip $v'),
);

double _glowAlpha(WidgetTester tester) {
  final box = tester.widget<DecoratedBox>(
    find.descendant(of: _glow.first, matching: find.byType(DecoratedBox)).first,
  );
  return ((box.decoration as BoxDecoration).border! as Border).top.color.a;
}

void main() {
  group('guided first bet', () {
    testWidgets('step 1 points at the 100 chip, step 2 at Red', (tester) async {
      final r = _Rig(tester);
      await r.pump();
      expect(find.text(_step0), findsOneWidget);
      expect(_chipGlow, findsOneWidget);
      expect(_cellGlow, findsNothing);
      // The glow sits on the 100 chip.
      expect(
        tester.getCenter(_chipGlow).dx,
        closeTo(tester.getCenter(find.text('100')).dx, 2),
      );

      await tester.tap(find.text('100'));
      await tester.pump();
      expect(r.c.selectedChip, 100);
      expect(find.text(_step1), findsOneWidget);
      expect(_chipGlow, findsNothing);
      expect(_cellGlow, findsOneWidget);
      final redCell = tester.getRect(find.byKey(Key('spot-${_red.id}')));
      expect(tester.getRect(_cellGlow), redCell);

      await tester.tap(find.byKey(Key('spot-${_red.id}')));
      await tester.pump();
      expect(r.c.state.table.stacks, {_red: 100});
      expect(find.text(_done), findsOneWidget);
      expect(_glow, findsNothing);
      await r.end();
    });

    testWidgets('no countdown in round one, however it goes', (tester) async {
      final r = _Rig(tester);
      await r.pump();
      await tester.tap(find.text('100'));
      await tester.pump();
      await tester.tap(find.byKey(Key('spot-${_red.id}')));
      await tester.pump();
      expect(find.textContaining(RegExp(r'Spin · \d+s')), findsNothing);
      await tester.pump(const Duration(seconds: 25));
      expect(find.textContaining(RegExp(r'Spin · \d+s')), findsNothing);
      expect(r.c.state.phase, Phase.betting, reason: 'never spins on its own');
      expect(find.text('Spin'), findsOneWidget);
      await r.end();
    });

    testWidgets('Got it skips at any step and keeps the bet; no countdown', (
      tester,
    ) async {
      final r = _Rig(tester);
      await r.pump();
      r.c.selectChip(50);
      r.c.place(BetSpot.straight(17));
      await tester.pump();
      await tester.tap(find.text('Got it'));
      await tester.pump();
      expect(find.text('Got it'), findsNothing);
      expect(_glow, findsNothing);
      expect(r.written, 1);
      expect(r.c.state.table.stacks, {BetSpot.straight(17): 50});
      await tester.pump(const Duration(seconds: 25));
      expect(find.textContaining(RegExp(r'Spin · \d+s')), findsNothing);
      await r.end();
    });

    testWidgets('Got it on the first step ends the glow', (tester) async {
      final r = _Rig(tester);
      await r.pump();
      await tester.tap(find.text('Got it'));
      await tester.pump();
      expect(_glow, findsNothing);
      expect(find.text(_step0), findsNothing);
      await r.end();
    });

    testWidgets('anything else ends the guide and keeps their own bet', (
      tester,
    ) async {
      final r = _Rig(tester);
      await r.pump();
      await tester.tap(find.byKey(const Key('cell-17')));
      await tester.pump();
      expect(r.c.state.table.stacks, {BetSpot.straight(17): 10});
      expect(find.text(_plain), findsOneWidget);
      expect(_glow, findsNothing);
      await r.end();
    });

    testWidgets('picking another chip ends it too', (tester) async {
      final r = _Rig(tester);
      await r.pump();
      await tester.tap(find.text('500'));
      await tester.pump();
      expect(r.c.selectedChip, 500);
      expect(find.text(_plain), findsOneWidget);
      expect(_glow, findsNothing);
      await r.end();
    });

    testWidgets('a 100 chip already selected starts at Red', (tester) async {
      _size(tester);
      final c = GameController(MemoryGameStore(), seeds: _seeds());
      addTearDown(c.dispose);
      await c.init();
      c.selectChip(100);
      await tester.pumpWidget(
        _app(
          TableScreen(
            controller: c,
            readCoachSeen: () async => false,
            writeCoachSeen: () async {},
          ),
        ),
      );
      await tester.pump();
      expect(find.text(_step1), findsOneWidget);
      expect(_cellGlow, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('not shown to a player who has seen it', (tester) async {
      final r = _Rig(tester, coachSeen: true);
      await r.pump();
      expect(find.text(_step0), findsNothing);
      expect(_glow, findsNothing);
      // And round one with the tip seen counts down as before.
      r.c.place(BetSpot.straight(17));
      await tester.pump();
      expect(find.textContaining(RegExp(r'Spin · \d+s')), findsOneWidget);
      await r.end();
    });

    testWidgets('never again after the first spin: no card, countdown back', (
      tester,
    ) async {
      final r = _Rig(tester, reduced: true);
      await r.pump();
      await tester.tap(find.text('100'));
      await tester.pump();
      await tester.tap(find.byKey(Key('spot-${_red.id}')));
      await tester.pump();
      await tester.tap(find.text('Spin'));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1400)),
      );
      await tester.pump(const Duration(milliseconds: 16));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Next round'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(r.written, 1, reason: 'remembered');
      expect(find.text('Got it'), findsNothing);
      expect(_glow, findsNothing);

      r.c.place(BetSpot.straight(17));
      await tester.pump();
      expect(find.textContaining(RegExp(r'Spin · \d+s')), findsOneWidget);
      await r.end();
    });

    testWidgets('glows three times over 1.8 s, then rests', (tester) async {
      final r = _Rig(tester);
      await r.pump();
      await tester.pump(); // the ticker's first frame is t = 0
      await tester.pump(const Duration(milliseconds: 300)); // first peak
      expect(_glowAlpha(tester), greaterThan(0.95));
      await tester.pump(const Duration(milliseconds: 300)); // between swells
      expect(_glowAlpha(tester), lessThan(0.6));
      await tester.pump(const Duration(milliseconds: 300)); // second peak
      expect(_glowAlpha(tester), greaterThan(0.95));
      await tester.pump(const Duration(milliseconds: 600)); // third peak
      expect(_glowAlpha(tester), greaterThan(0.95));
      await tester.pump(const Duration(milliseconds: 400)); // done
      expect(_glowAlpha(tester), closeTo(0.55, 0.01));
      await tester.pump(const Duration(seconds: 2));
      expect(_glowAlpha(tester), closeTo(0.55, 0.01), reason: 'no 4th swell');
      await r.end();
    });

    testWidgets('Reduce Motion: a static highlight', (tester) async {
      final r = _Rig(tester, reduced: true);
      await r.pump();
      expect(_chipGlow, findsOneWidget);
      expect(_glowAlpha(tester), closeTo(0.55, 0.01));
      await tester.pump(const Duration(milliseconds: 300));
      expect(_glowAlpha(tester), closeTo(0.55, 0.01));
      await r.end();
    });

    testWidgets(
      'the chip row keeps 44 pt targets and has no overflow at 200%',
      (tester) async {
        _size(tester);
        final c = GameController(MemoryGameStore(), seeds: _seeds());
        addTearDown(c.dispose);
        await c.init();
        await tester.pumpWidget(
          MaterialApp(
            theme: appTheme(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(2),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: TableScreen(
              controller: c,
              readCoachSeen: () async => false,
              writeCoachSeen: () async {},
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        final got = tester.getSize(find.widgetWithText(TextButton, 'Got it'));
        expect(got.height, greaterThanOrEqualTo(44));
        expect(tester.getSize(_chip(100)).height, greaterThanOrEqualTo(44));
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      },
    );
  });

  group('guide review fixes', () {
    testWidgets('"Nice" is announced to a screen reader', (tester) async {
      final said = <String>[];
      tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<dynamic>(SystemChannels.accessibility, (
            m,
          ) async {
            if (m is Map && m['data'] is Map) {
              said.add((m['data'] as Map)['message'] as String);
            }
            return null;
          });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<dynamic>(
              SystemChannels.accessibility,
              null,
            ),
      );
      final r = _Rig(tester);
      await r.pump();
      await tester.tap(find.text('100'));
      await tester.pump();
      await tester.tap(find.byKey(Key('spot-${_red.id}')));
      await tester.pump();
      expect(said, contains(_done));
      expect(
        said.where((m) => m == _done),
        hasLength(1),
        reason: 'once, not on every change',
      );
      await r.end();
    });

    for (final undo in [true, false]) {
      testWidgets(
        '${undo ? 'Undo' : 'Clear'} at the last step asks for Red again',
        (tester) async {
          final r = _Rig(tester);
          await r.pump();
          await tester.tap(find.text('100'));
          await tester.pump();
          await tester.tap(find.byKey(Key('spot-${_red.id}')));
          await tester.pump();
          expect(find.text(_done), findsOneWidget);

          // A second bet keeps the step while any chips are down.
          undo ? r.c.undo() : r.c.clear();
          await tester.pump();
          expect(r.c.state.table.stacks, isEmpty);
          expect(find.text(_step1), findsOneWidget);
          expect(find.text(_plain), findsNothing);
          expect(_cellGlow, findsOneWidget);
          await r.end();
        },
      );
    }

    testWidgets('the last step stays while its bet is down', (tester) async {
      final r = _Rig(tester);
      await r.pump();
      await tester.tap(find.text('100'));
      await tester.pump();
      await tester.tap(find.byKey(Key('spot-${_red.id}')));
      await tester.pump();
      await tester.tap(find.byKey(Key('spot-${_red.id}')));
      await tester.pump();
      expect(find.text(_done), findsOneWidget);
      await r.end();
    });

    testWidgets('a resumed first round ends round one when it settles', (
      tester,
    ) async {
      _size(tester);
      final backing = MemoryBacking();
      final first = GameController(
        MemoryGameStore(backing: backing),
        seeds: _seeds(),
      );
      await first.init();
      first.place(BetSpot.straight(17));
      await tester.runAsync(first.spin);
      first.dispose();

      final c = GameController(
        MemoryGameStore(backing: backing),
        seeds: _seeds(),
      );
      addTearDown(c.dispose);
      await c.init();
      expect(c.needsResume, isTrue);
      var written = 0;
      await tester.pumpWidget(
        _app(
          TableScreen(
            controller: c,
            clock: _clockOf(tester),
            readCoachSeen: () async => false,
            writeCoachSeen: () async => written++,
          ),
          reduced: true,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1700)),
      );
      await tester.pump(const Duration(milliseconds: 16));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Next round'));
      await tester.pump(const Duration(milliseconds: 500));

      expect(c.state.history, hasLength(1));
      expect(written, 1, reason: 'tip remembered');
      expect(find.text('Got it'), findsNothing);
      c.place(BetSpot.straight(17));
      await tester.pump();
      expect(find.textContaining(RegExp(r'Spin · \d+s')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets(
      'Clear after picking another chip sends the guide back to the 100 chip',
      (tester) async {
        final r = _Rig(tester);
        await r.pump();
        await tester.tap(_chipText('100'));
        await tester.pump();
        await tester.tap(find.byKey(Key('spot-${_red.id}')));
        await tester.pump();
        await tester.tap(_chipText('500'));
        await tester.pump();
        expect(
          find.text(_done),
          findsOneWidget,
          reason: 'its bet is still down',
        );
        r.c.clear();
        await tester.pump();
        expect(find.text(_step0), findsOneWidget);
        expect(_chipGlow, findsOneWidget);
        expect(_cellGlow, findsNothing);
        expect(
          tester.getCenter(_chipGlow).dx,
          closeTo(tester.getCenter(_chipText('100')).dx, 2),
        );
        await tester.tap(_chipText('100'));
        await tester.pump();
        expect(find.text(_step1), findsOneWidget);
        await r.end();
      },
    );

    testWidgets(
      'a round-one bet placed before the answer still saves "seen" at the spin',
      (tester) async {
        _size(tester);
        final c = GameController(MemoryGameStore(), seeds: _seeds());
        addTearDown(c.dispose);
        await c.init();
        c.place(BetSpot.straight(17)); // restored table: the card won't show
        var written = 0;
        await tester.pumpWidget(
          _app(
            TableScreen(
              controller: c,
              clock: _clockOf(tester),
              readCoachSeen: () async => false,
              writeCoachSeen: () async => written++,
            ),
            reduced: true,
          ),
        );
        await tester.pump();
        expect(find.text('Got it'), findsNothing);
        await tester.tap(find.text('Spin'));
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 1400)),
        );
        await tester.pump(const Duration(milliseconds: 16));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 400));
        expect(written, 1);
        await tester.tap(find.text('Next round'));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      },
    );

    testWidgets('Reduce Motion turned on mid-glow stops it at the outline', (
      tester,
    ) async {
      _size(tester);
      final c = GameController(MemoryGameStore(), seeds: _seeds());
      addTearDown(c.dispose);
      await c.init();
      final screen = TableScreen(
        controller: c,
        readCoachSeen: () async => false,
        writeCoachSeen: () async {},
      );
      await tester.pumpWidget(_app(screen));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(_glowAlpha(tester), greaterThan(0.95));
      await tester.pumpWidget(_app(screen, reduced: true));
      await tester.pump();
      expect(_glowAlpha(tester), closeTo(0.55, 0.01));
      await tester.pump(const Duration(milliseconds: 300));
      expect(_glowAlpha(tester), closeTo(0.55, 0.01));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    Future<GameController> slowRead(
      WidgetTester tester,
      Completer<bool> read,
    ) async {
      _size(tester);
      final c = GameController(MemoryGameStore(), seeds: _seeds());
      addTearDown(c.dispose);
      await c.init();
      await tester.pumpWidget(
        _app(
          TableScreen(
            controller: c,
            clock: _clockOf(tester),
            readCoachSeen: () => read.future,
            writeCoachSeen: () async {},
          ),
        ),
      );
      await tester.pump();
      return c;
    }

    testWidgets(
      'a bet placed before the answer arrives: no countdown in round one',
      (tester) async {
        final read = Completer<bool>();
        final c = await slowRead(tester, read);
        c.place(BetSpot.straight(17));
        await tester.pump();
        expect(find.textContaining(RegExp(r'Spin · \d+s')), findsNothing);
        read.complete(false); // never seen: this is round one
        await tester.pump();
        await tester.pump(const Duration(seconds: 25));
        expect(find.textContaining(RegExp(r'Spin · \d+s')), findsNothing);
        expect(c.state.phase, Phase.betting);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      },
    );

    testWidgets(
      'a returning player still gets auto-spin once the answer is in',
      (tester) async {
        final read = Completer<bool>();
        final c = await slowRead(tester, read);
        c.place(BetSpot.straight(17));
        await tester.pump();
        expect(find.textContaining(RegExp(r'Spin · \d+s')), findsNothing);
        read.complete(true);
        await tester.pump();
        await tester.pump();
        expect(find.textContaining(RegExp(r'Spin · \d+s')), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      },
    );
  });

  group('Waking the table', () {
    /// A server game whose first connection stalls long enough to wake.
    Future<(ServerGameController, _Gate)> waking(WidgetTester tester) async {
      final server = FakeServer();
      final a = server.createAccount();
      final accounts = MemoryAccountStore();
      await accounts.saveAccount(a.token, a.phrase);
      server.injectNetworkErrors(2, when: isSession);
      final gate = _Gate();
      var elapsed = Duration.zero;
      // The first failure arrives 6 s in: past the 5 s mark.
      server.onRequest = (r) {
        if (isSession(r)) elapsed = const Duration(seconds: 6);
      };
      final c = ServerGameController(
        api: TablesideApi(
          Uri.parse('https://tableside.test'),
          client: server.client,
        ),
        accounts: accounts,
        clock: () => elapsed,
        // Polls in the real zone, where the connection runs.
        sleep: (_) async {
          while (!gate.open) {
            await Future<void>.delayed(const Duration(milliseconds: 1));
          }
        },
      );
      addTearDown(c.dispose);
      await tester.runAsync(() async {
        unawaited(c.init());
        for (var i = 0; i < 30; i++) {
          await Future<void>.delayed(Duration.zero);
        }
      });
      return (c, gate);
    }

    testWidgets('the rotor and the line show only while waking', (
      tester,
    ) async {
      _size(tester);
      final (c, gate) = await waking(tester);
      expect(c.waking, isTrue);
      await tester.pumpWidget(
        _app(
          TableScreen(
            controller: c,
            readCoachSeen: () async => true,
            writeCoachSeen: () async {},
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(WakingRotor), findsOneWidget);
      // The status line and the Spin button both say it.
      expect(find.text('Waking the table…'), findsNWidgets(2));
      // It turns: one turn takes 4 s.
      final turns = tester
          .widget<RotationTransition>(
            find.descendant(
              of: find.byType(WakingRotor),
              matching: find.byType(RotationTransition),
            ),
          )
          .turns;
      await tester.pump(const Duration(seconds: 1));
      expect(turns.value, closeTo(0.25, 0.05));

      await tester.runAsync(() async {
        gate.open = true;
        for (var i = 0; i < 500 && !c.connected; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
      });
      await tester.pump(const Duration(milliseconds: 100));
      expect(c.waking, isFalse);
      expect(find.byType(WakingRotor), findsNothing);
      expect(find.text('Waking the table…'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('never for the on-device game', (tester) async {
      final r = _Rig(tester, coachSeen: true);
      await r.pump();
      expect(find.byType(WakingRotor), findsNothing);
      await r.end();
    });

    testWidgets('Reduce Motion: the rotor stands still', (tester) async {
      _size(tester);
      await tester.pumpWidget(
        _app(const Scaffold(body: Center(child: WakingRotor())), reduced: true),
      );
      final turns = tester
          .widget<RotationTransition>(
            find.descendant(
              of: find.byType(WakingRotor),
              matching: find.byType(RotationTransition),
            ),
          )
          .turns;
      await tester.pump(const Duration(seconds: 2));
      expect(turns.value, 0);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('the status line stays tall enough at 200% text', (
      tester,
    ) async {
      _size(tester);
      final (c, gate) = await waking(tester);
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: TableScreen(
            controller: c,
            readCoachSeen: () async => true,
            writeCoachSeen: () async {},
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      expect(find.byType(WakingRotor), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        gate.open = true;
        for (var i = 0; i < 100 && !c.connected; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
      });
    });
  });
}
