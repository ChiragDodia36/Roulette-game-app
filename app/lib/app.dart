import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'info/intro_screen.dart';
import 'theme/app_theme.dart';
import 'theme/tokens.dart';

/// Preference key: true once the player has seen the intro.
const String _introSeenKey = 'roulette.introSeen';

/// Root widget: theme, intro gate, then [home].
///
/// The intro shows on first launch only. Storage is [prefs] by default; tests
/// can replace it with [readSeen] and [writeSeen]. If reading fails the intro
/// shows, and if writing fails the player still gets in.
class RouletteApp extends StatefulWidget {
  /// Creates the app. [home] is the table screen, built by `main.dart`.
  const RouletteApp({
    super.key,
    required this.home,
    this.prefs,
    this.readSeen,
    this.writeSeen,
  });

  /// The table screen, shown after the intro.
  final Widget home;

  /// Preferences that hold the intro flag. Defaults to a new
  /// [SharedPreferencesAsync].
  final SharedPreferencesAsync? prefs;

  /// Reads whether the intro was seen. Replaces [prefs] when set (for tests).
  final Future<bool> Function()? readSeen;

  /// Records that the intro was seen. Replaces [prefs] when set (for tests).
  final Future<void> Function()? writeSeen;

  @override
  State<RouletteApp> createState() => _RouletteAppState();
}

/// Where the gate is: waiting for the flag, showing the intro, or the table.
enum _Stage { loading, intro, home }

class _RouletteAppState extends State<RouletteApp> {
  final ThemeData _theme = appTheme();
  _Stage _stage = _Stage.loading;

  @override
  void initState() {
    super.initState();
    _load();
  }

  SharedPreferencesAsync get _prefs => widget.prefs ?? SharedPreferencesAsync();

  Future<bool> _readSeen() async {
    final read = widget.readSeen;
    if (read != null) return read();
    return (await _prefs.getBool(_introSeenKey)) ?? false;
  }

  Future<void> _writeSeen() async {
    final write = widget.writeSeen;
    if (write != null) return write();
    await _prefs.setBool(_introSeenKey, true);
  }

  Future<void> _load() async {
    var seen = false;
    try {
      seen = await _readSeen();
    } on Object {
      // Unreadable flag: show the intro again rather than crash.
      seen = false;
    }
    if (mounted) setState(() => _stage = seen ? _Stage.home : _Stage.intro);
  }

  Future<void> _onContinue() async {
    try {
      await _writeSeen();
    } on Object {
      // Not saved, so the intro returns next launch. Never block play on it.
    }
    if (mounted) setState(() => _stage = _Stage.home);
  }

  @override
  Widget build(BuildContext context) {
    final Widget screen = switch (_stage) {
      _Stage.loading => Scaffold(
        key: const ValueKey('loading'),
        backgroundColor: RouletteTokens.dark.bg,
      ),
      _Stage.intro => IntroScreen(
        key: const ValueKey('intro'),
        onContinue: _onContinue,
      ),
      _Stage.home => KeyedSubtree(
        key: const ValueKey('home'),
        child: widget.home,
      ),
    };
    return MaterialApp(
      title: 'Roulette (prototype)',
      theme: _theme,
      debugShowCheckedModeBanner: false,
      home: AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        child: screen,
      ),
    );
  }
}
