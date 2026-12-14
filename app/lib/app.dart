import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'info/intro_screen.dart';
import 'settings/recovery_sheets.dart';
import 'settings/settings_store.dart';
import 'state/game_controller.dart';
import 'theme/app_theme.dart';
import 'theme/tokens.dart';

/// What the table needs from the root app: the settings and a way back to
/// the 18+ gate after the player's data is deleted.
class AppSession extends InheritedWidget {
  /// Creates the scope around [child].
  const AppSession({
    super.key,
    required this.settings,
    required this.reset,
    required super.child,
  });

  /// Where the player's choices are kept.
  final SettingsStore settings;

  /// Shows the 18+ gate again.
  final VoidCallback reset;

  /// The nearest scope, or null when the table runs without the root app.
  static AppSession? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppSession>();

  @override
  bool updateShouldNotify(AppSession old) =>
      settings != old.settings || reset != old.reset;
}

/// The widest the game gets, in logical pixels. Wider windows (iPad, desktop)
/// show a centred column with black margins.
const double maxColumnWidth = 480;

/// Centres [child] in a column of at most [maxColumnWidth]. Because it sits
/// above the navigator, sheets and dialogs share the column too.
class _Column extends StatelessWidget {
  const _Column({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final width = math.min(mq.size.width, maxColumnWidth);
    return ColoredBox(
      color: RouletteTokens.dark.bg,
      child: Center(
        child: SizedBox(
          width: width,
          child: MediaQuery(
            data: mq.copyWith(size: Size(width, mq.size.height)),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Root widget: theme, 18+ gate, then [home].
///
/// The gate shows until the player confirms, and is remembered in [settings]
/// (`tableside.ageOk`). Tests can replace that with [readSeen] and
/// [writeSeen]. If reading fails the gate shows, and if writing fails the
/// player still gets in. With a server [controller] the gate also offers
/// "I have a recovery phrase".
class RouletteApp extends StatefulWidget {
  /// Creates the app. [home] is the table screen, built by `main.dart`.
  const RouletteApp({
    super.key,
    required this.home,
    this.controller,
    this.settings,
    this.prefs,
    this.readSeen,
    this.writeSeen,
  });

  /// The table screen, shown after the gate.
  final Widget home;

  /// The game behind [home]. Needed for restoring a recovery phrase from the
  /// gate and for starting over after "Delete my data".
  final GameController? controller;

  /// Where the gate flag and settings live. Defaults to preferences.
  final SettingsStore? settings;

  /// Preferences for the default [settings]. Defaults to a new
  /// [SharedPreferencesAsync].
  final SharedPreferencesAsync? prefs;

  /// Reads whether the gate was passed. Replaces [settings] when set.
  final Future<bool> Function()? readSeen;

  /// Records that the gate was passed. Replaces [settings] when set.
  final Future<void> Function()? writeSeen;

  @override
  State<RouletteApp> createState() => _RouletteAppState();
}

/// Where the gate is: waiting for the flag, showing the intro, or the table.
enum _Stage { loading, intro, home }

class _RouletteAppState extends State<RouletteApp> {
  final ThemeData _theme = appTheme();
  late final SettingsStore _settings =
      widget.settings ?? PrefsSettingsStore(prefs: widget.prefs);
  _Stage _stage = _Stage.loading;

  /// True once the controller was started for this pass through the gate. No
  /// server request happens before the player confirms they are 18 or older.
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<bool> _readSeen() async {
    final read = widget.readSeen;
    if (read != null) return read();
    return _settings.loadAgeOk();
  }

  Future<void> _writeSeen() async {
    final write = widget.writeSeen;
    if (write != null) return write();
    await _settings.saveAgeOk(true);
  }

  Future<void> _load() async {
    var seen = false;
    try {
      seen = await _readSeen();
    } on Object {
      // Unreadable flag: show the intro again rather than crash.
      seen = false;
    }
    if (!mounted) return;
    setState(() => _stage = seen ? _Stage.home : _Stage.intro);
    if (seen) _start();
  }

  void _start() {
    if (_started) return;
    _started = true;
    final c = widget.controller;
    if (c != null) unawaited(c.init());
  }

  Future<void> _onContinue() async {
    try {
      await _writeSeen();
    } on Object {
      // Not saved, so the intro returns next launch. Never block play on it.
    }
    _start();
    if (mounted) setState(() => _stage = _Stage.home);
  }

  Future<void> _restoreFromGate(BuildContext context) async {
    final c = widget.controller;
    if (c == null) return;
    final ok = await showRestoreSheet(context, c, fromGate: true);
    if (!ok) return;
    await _onContinue();
  }

  void _reset() {
    _started = false;
    if (mounted) setState(() => _stage = _Stage.intro);
  }

  @override
  Widget build(BuildContext context) {
    final Widget screen = switch (_stage) {
      _Stage.loading => Scaffold(
        key: const ValueKey('loading'),
        backgroundColor: RouletteTokens.dark.bg,
      ),
      _Stage.intro => Builder(
        key: const ValueKey('intro'),
        builder: (context) => IntroScreen(
          onContinue: _onContinue,
          onRestore: widget.controller?.isServer == true
              ? () => _restoreFromGate(context)
              : null,
        ),
      ),
      _Stage.home => KeyedSubtree(
        key: const ValueKey('home'),
        child: widget.home,
      ),
    };
    return AppSession(
      settings: _settings,
      reset: _reset,
      child: MaterialApp(
        title: 'Tableside Roulette',
        theme: _theme,
        debugShowCheckedModeBanner: false,
        builder: (context, child) => _Column(child: child!),
        home: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: screen,
        ),
      ),
    );
  }
}
