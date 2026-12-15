import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:roulette_engine/roulette_engine.dart';

import '../board/recent_spins_board.dart';
import '../fairness/fairness_sheet.dart';
import '../info/rules_sheet.dart';
import '../layout/pane_scope.dart';
import '../app.dart';
import '../settings/settings_sheet.dart';
import '../settings/settings_store.dart';
import '../stats/stats_sheet.dart';
import '../state/game_controller.dart';
import '../theme/tokens.dart';
import '../web/install_guide.dart';
import '../web/install_hint.dart'
    if (dart.library.js_interop) '../web/install_hint_web.dart'
    as hint;
import '../wheel/wheel_sheet.dart';
import 'action_bar.dart';
import 'chip_selector.dart';
import 'result_strip.dart';
import 'table_fx.dart';
import 'table_geometry.dart';
import 'table_layout.dart';
import 'waking_rotor.dart';

String _n(int v) =>
    v.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

/// The wait shown while the server refuses new tables from this network.
String _rateLimitedText(Duration wait) {
  final min = wait.inSeconds <= 60 ? 1 : (wait.inSeconds / 60).ceil();
  return 'Too many new tables from this network. Try again in $min min.';
}

/// The playable screen: balance, commitment, results, table, chips, Spin.
class TableScreen extends StatefulWidget {
  /// Creates the screen for [controller].
  const TableScreen({
    super.key,
    required this.controller,
    this.readCoachSeen,
    this.writeCoachSeen,
    this.clock,
    this.settings,
    this.installHintEligible,
    this.readInstallHintSeen,
    this.writeInstallHintSeen,
  });

  /// Where the auto-spin choice lives. Defaults to the root app's store.
  final SettingsStore? settings;

  /// Monotonic time source for the betting countdown. Defaults to a
  /// [Stopwatch]; tests replace it with the test clock.
  final Duration Function()? clock;

  /// Reads whether the bet-tips card was dismissed. Defaults to shared
  /// preferences; a failed read hides the card rather than nag.
  final Future<bool> Function()? readCoachSeen;

  /// Records that the bet-tips card was dismissed (defaults to preferences).
  final Future<void> Function()? writeCoachSeen;

  static const _coachKey = 'roulette.betCoachSeen';
  static const _hintKey = 'tableside.installHintSeen';

  /// Whether the Add to Home Screen hint applies here (iOS Safari tab). Defaults
  /// to the browser check; false outside the web build.
  final bool Function()? installHintEligible;

  /// Reads whether the install hint was dismissed. Defaults to preferences; a
  /// failed read hides the hint.
  final Future<bool> Function()? readInstallHintSeen;

  /// Records that the install hint was dismissed (defaults to preferences).
  final Future<void> Function()? writeInstallHintSeen;

  /// The game this screen shows and drives.
  final GameController controller;

  /// How long betting stays open after the first chip before the table spins
  /// on its own.
  static const betWindow = Duration(seconds: 20);

  @override
  State<TableScreen> createState() => _TableScreenState();
}

/// Windows shorter than this (in points) get the compact header.
const double compactHeaderBelow = 700;

class _TableScreenState extends State<TableScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  static const _tick = Duration(milliseconds: 250);

  int _seenMessage = 0;
  bool _resumed = false;
  bool _statsAsked = false;

  /// Toast text (kept while it fades out), visibility and hide timer.
  String _toast = '';
  bool _toastShown = false;
  Timer? _toastTimer;

  /// Betting countdown: null when idle. Counts only while the app is in the
  /// foreground and this route is on top.
  Duration? _left;
  Timer? _countdown;

  /// Fraction of the betting window left, for the capsule's ring. Follows
  /// the real deadline every frame; once a second under Reduce Motion.
  final ValueNotifier<double> _progress = ValueNotifier(1);
  late final Ticker _ring = createTicker((_) {
    _updateActive();
    _progress.value = _fraction();
  });
  bool _reduced = false;

  /// Chip toss and payout ghosts, drawn over the screen.
  final TableFx _fx = TableFx();

  /// Which spoken countdown warnings were already made this round.
  bool _said10 = false;
  bool _said3 = false;
  late final Stopwatch _watch = Stopwatch()..start();

  /// Active time already counted, and when the current active stretch began
  /// (null while paused).
  Duration _accrued = Duration.zero;
  Duration? _activeSince;
  bool _foreground = true;

  /// Last settlement seen, and the net win badge next to the balance.
  Object? _seenSettlement;
  int _win = 0;
  int _winId = 0;

  /// The round just played, shown in the capsule for 4 s.
  int? _recentNet;
  Timer? _recentTimer;

  /// Whether the row of last results under the capsule is open.
  bool _historyOpen = false;

  /// True while a finger is on the table; the countdown holds still.
  bool _tablePressedValue = false;

  void _setPressed(bool v) {
    _tablePressedValue = v;
    _updateActive();
  }

  /// The first-use bet tips card.
  bool _coachVisible = false;

  /// The guide's place in the first round: 0 pick the 100 chip, 1 tap Red,
  /// 2 ended (the plain tip stays), 3 Red was placed.
  int _guide = 0;
  int _guideStartChip = 10;

  /// True only in the player's first round ever: no auto-spin countdown, the
  /// player presses Spin themselves.
  bool _firstRound = false;

  /// False until the saved "tips seen" answer is in; no countdown before.
  bool _coachRead = false;

  /// The Add to Home Screen hint. Never shows while the bet tips do.
  bool _hintDue = false;

  /// Anchors for the history panel and the toast.
  final LayerLink _capsuleLink = LayerLink();
  final LayerLink _tableLink = LayerLink();

  GameController get _c => widget.controller;

  /// The player's auto-spin choice; null until they choose.
  bool? _autoChoice;
  bool _a11yNav = false;
  SettingsStore? _store;

  /// Auto-spin is on by default, except for screen-reader users who never
  /// chose: a countdown that spins on its own is hard to follow.
  bool get _autoSpin => _autoChoice ?? !_a11yNav;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _a11yNav = MediaQuery.accessibleNavigationOf(context);
    _reduced = MediaQuery.disableAnimationsOf(context);
    _syncRing();
    if (_store == null) {
      _store =
          widget.settings ??
          AppSession.maybeOf(context)?.settings ??
          MemorySettingsStore();
      _loadAutoSpin(_store!);
    }
  }

  Future<void> _loadAutoSpin(SettingsStore store) async {
    try {
      final v = await store.loadAutoSpin();
      if (!mounted || v == null || _autoChoice != null) return;
      _autoChoice = v;
      _syncCountdown();
    } on Object {
      // Unreadable: keep the default.
    }
  }

  void _setAutoSpin(bool on) {
    _autoChoice = on;
    _syncCountdown();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _seenMessage = _c.messageId;
    _seenSettlement = _c.state.lastSettlement;
    _c.addListener(_onChange);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onChange());
    _loadCoach().whenComplete(_loadHint);
  }

  Future<void> _loadCoach() async {
    var seen = true;
    try {
      seen =
          await (widget.readCoachSeen?.call() ??
              SharedPreferencesAsync()
                  .getBool(TableScreen._coachKey)
                  .then((v) => v ?? false));
    } on Object {
      seen = true;
    }
    if (!mounted) return;
    // Round one has no countdown, whether or not the card can show (a bet
    // may already be down), and nothing counts down before this is known.
    final first = !seen && _c.state.history.isEmpty;
    _coachRead = true;
    _firstRound = first;
    if (first && _c.state.table.total == 0) {
      _guideStartChip = _c.selectedChip;
      _guide = _guideStartChip == _guideChip ? 1 : 0;
      setState(() => _coachVisible = true);
      _announceGuide();
    }
    _syncCountdown();
  }

  static const _guideChip = 100;
  static final _red = BetSpot.even(BetKind.red);

  /// Moves the guide on when the player did what it asked, and ends it (the
  /// plain tip stays) as soon as they do something else. Their own bet stays.
  void _syncGuide() {
    if (!_coachVisible) return;
    // Undo or Clear took the bet away: ask for Red again.
    if (_guide == 3 &&
        _c.state.phase == Phase.betting &&
        _c.state.table.stacks.isEmpty) {
      // Red with another chip would be the wrong bet: pick 100 first.
      if (_c.selectedChip == _guideChip) {
        _setGuide(1);
      } else {
        _guideStartChip = _c.selectedChip;
        _setGuide(0);
      }
      return;
    }
    if (_guide >= 2) return;
    final stacks = _c.state.table.stacks;
    if (stacks.isNotEmpty) {
      _setGuide(_guide == 1 && stacks.containsKey(_red) ? 3 : 2);
      return;
    }
    final chip = _c.selectedChip;
    if (_guide == 0 && chip == _guideChip) {
      _setGuide(1);
    } else if (_guide == 0 ? chip != _guideStartChip : chip != _guideChip) {
      _setGuide(2);
    }
  }

  void _setGuide(int step) {
    if (_guide == step) return;
    setState(() => _guide = step);
    _announceGuide();
  }

  /// Says the guide's current line to a screen reader.
  void _announceGuide() {
    if (!mounted || _guide == 2) return;
    SemanticsService.sendAnnouncement(
      View.of(context),
      _CoachCard.lines[_guide],
      TextDirection.ltr,
    );
  }

  Future<void> _loadHint() async {
    final eligible = widget.installHintEligible ?? hint.installHintEligible;
    if (!mounted || !eligible()) return;
    var seen = true;
    try {
      seen =
          await (widget.readInstallHintSeen?.call() ??
              SharedPreferencesAsync()
                  .getBool(TableScreen._hintKey)
                  .then((v) => v ?? false));
    } on Object {
      seen = true;
    }
    if (mounted && !seen) setState(() => _hintDue = true);
  }

  Future<void> _dismissHint() async {
    setState(() => _hintDue = false);
    try {
      await (widget.writeInstallHintSeen?.call() ??
          SharedPreferencesAsync().setBool(TableScreen._hintKey, true));
    } on Object {
      // Not saved: the hint may show once more next launch.
    }
  }

  /// Hides the card and remembers it was seen. With [always] the answer is
  /// saved even when the card never showed (a round-one bet was already down).
  Future<void> _dismissCoach({bool always = false}) async {
    if (!_coachVisible && !always) return;
    if (_coachVisible) setState(() => _coachVisible = false);
    try {
      await (widget.writeCoachSeen?.call() ??
          SharedPreferencesAsync().setBool(TableScreen._coachKey, true));
    } on Object {
      // Not saved: the tips may show once more next launch.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _c.removeListener(_onChange);
    _countdown?.cancel();
    _toastTimer?.cancel();
    _recentTimer?.cancel();
    _ring.dispose();
    _progress.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _updateActive();
  }

  void _showToast(String m) {
    SemanticsService.sendAnnouncement(View.of(context), m, TextDirection.ltr);
    _toastTimer?.cancel();
    setState(() {
      _toast = m;
      _toastShown = true;
    });
    _toastTimer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _toastShown = false);
    });
  }

  /// Starts the countdown on the first chip, cancels it when the table
  /// empties or a spin begins.
  void _syncCountdown() {
    final armed =
        _autoSpin &&
        _coachRead &&
        !_firstRound &&
        _c.ready &&
        _c.state.phase == Phase.betting &&
        !_c.busy &&
        _c.connected &&
        _c.state.table.stacks.isNotEmpty;
    if (armed && _countdown == null) {
      _left = TableScreen.betWindow;
      _said10 = false;
      _said3 = false;
      _accrued = Duration.zero;
      _activeSince = null;
      _progress.value = 1;
      _updateActive();
      _countdown = Timer.periodic(_tick, _onTick);
      _syncRing();
      setState(() {});
    } else if (!armed && _countdown != null) {
      _stopCountdown();
      if (mounted) setState(() {});
    }
  }

  void _stopCountdown() {
    _countdown?.cancel();
    _countdown = null;
    _left = null;
    _accrued = Duration.zero;
    _activeSince = null;
    // _progress keeps its last value: the old capsule body is still fading
    // out and listening. It resets when the next countdown starts.
    _syncRing();
  }

  /// Runs the ring's frame ticker only while a countdown is on and motion is
  /// allowed.
  void _syncRing() {
    final want = _countdown != null && !_reduced;
    if (want && !_ring.isActive) {
      _ring.start();
    } else if (!want && _ring.isActive) {
      _ring.stop();
    }
  }

  /// Active time spent in the betting window so far.
  Duration _elapsed() =>
      _accrued +
      (_activeSince == null ? Duration.zero : _now() - _activeSince!);

  double _fraction() =>
      (1 - _elapsed().inMicroseconds / TableScreen.betWindow.inMicroseconds)
          .clamp(0.0, 1.0);

  Duration _now() => widget.clock?.call() ?? _watch.elapsed;

  /// Starts or pauses the active-time stretch: time only counts while the app
  /// is in the foreground, this route is on top and no finger is on the table.
  void _updateActive() {
    if (_countdown == null) return;
    final active =
        _foreground &&
        mounted &&
        ModalRoute.of(context)?.isCurrent == true &&
        !_tablePressedValue;
    if (active && _activeSince == null) {
      _activeSince = _now();
    } else if (!active && _activeSince != null) {
      _accrued += _now() - _activeSince!;
      _activeSince = null;
    }
  }

  void _onTick(Timer _) {
    if (!mounted) return;
    _updateActive();
    final left = TableScreen.betWindow - _elapsed();
    if (left > Duration.zero) {
      _announceCountdown(left);
      if (_reduced) {
        // Whole seconds: the ring is information, but it doesn't glide.
        _progress.value =
            (left.inMilliseconds / 1000).ceil() /
            TableScreen.betWindow.inSeconds;
      }
      setState(() => _left = left);
      return;
    }
    if (_activeSince == null) {
      // Time ran out while covered (a sheet opened between ticks, or the app
      // went to the background): never spin under it. Hold one second of
      // grace for when the player is back on the table.
      const grace = Duration(seconds: 1);
      _accrued = TableScreen.betWindow - grace;
      setState(() => _left = grace);
      return;
    }
    _stopCountdown();
    setState(() {});
    _spin();
  }

  /// With a screen reader: "Bets close in 10 seconds" at 10 s and "3 seconds"
  /// at 3 s, once each per round. The Spin button's own label stays quiet.
  void _announceCountdown(Duration left) {
    if (!_a11yNav) return;
    String? say;
    if (left <= const Duration(seconds: 3) && !_said3) {
      _said3 = _said10 = true;
      say = '3 seconds';
    } else if (left <= const Duration(seconds: 10) && !_said10) {
      _said10 = true;
      say = 'Bets close in 10 seconds';
    }
    if (say != null) {
      SemanticsService.sendAnnouncement(
        View.of(context),
        say,
        TextDirection.ltr,
      );
    }
  }

  void _onChange() {
    if (!mounted) return;
    if (_c.messageId != _seenMessage) {
      _seenMessage = _c.messageId;
      final m = _c.message;
      if (m != null) _showToast(m);
    }
    final st = _c.state;
    if (st.phase == Phase.betting &&
        !identical(st.lastSettlement, _seenSettlement)) {
      _seenSettlement = st.lastSettlement;
      final net = st.lastSettlement?.net;
      if (net != null) {
        if (!MediaQuery.disableAnimationsOf(context)) {
          _fx.payout(st.lastSettlement!);
        }
        _recentTimer?.cancel();
        _recentTimer = Timer(const Duration(seconds: 4), () {
          if (mounted) setState(() => _recentNet = null);
        });
        setState(() {
          _recentNet = net;
          if (net > 0 && !MediaQuery.disableAnimationsOf(context)) {
            _win = net;
            _winId++;
          }
        });
      }
    }
    // Counts for the Recent spins board: once per connection.
    if (_c.connected && !_statsAsked) {
      _statsAsked = true;
      unawaited(_c.refreshStats());
    } else if (!_c.connected) {
      _statsAsked = false;
    }
    // A first round that settled, here or after a resume, is over for good.
    if (_firstRound && st.history.isNotEmpty) {
      _firstRound = false;
      unawaited(_dismissCoach(always: true));
    }
    _syncGuide();
    _syncCountdown();
    if (!_c.needsResume) _resumed = false;
    if (!_resumed && _c.ready && _c.needsResume) {
      _resumed = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) showWheelSheet(context, _c, resume: true);
      });
    }
  }

  Future<void> _spin() async {
    final pocket = await _c.spin();
    final wasFirst = _firstRound;
    if (pocket != null) _firstRound = false;
    if (pocket != null && mounted) {
      // The wheel sheet covers the table, so the tip's reflow is unseen.
      unawaited(_dismissCoach(always: wasFirst));
      await showWheelSheet(context, _c);
    }
    // Dismissed after the result without "Next round" (e.g. Back).
    if (_c.state.phase == Phase.settled) _c.nextRound();
  }

  CapsuleMode _capsuleMode() {
    if (_c.state.phase != Phase.betting || _c.busy) return CapsuleMode.spinning;
    if (_recentNet != null) return CapsuleMode.result;
    if (_left != null) return CapsuleMode.countdown;
    return CapsuleMode.idle;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        if (!_c.ready) return Scaffold(backgroundColor: t.bg);
        final s = _c.state;
        final onTable = s.table.total;
        final solid = MediaQuery.highContrastOf(context);
        final progress = _left == null
            ? 1.0
            : _left!.inMilliseconds / TableScreen.betWindow.inMilliseconds;
        final pane = PaneScope.of(context);
        final split = pane.isSplit;
        // Short windows (landscape phones, small phones, Safari with its
        // toolbars) get a one-line balance; the split control pane goes by
        // its own height.
        final compact =
            (split ? pane.control!.height : MediaQuery.sizeOf(context).height) <
            compactHeaderBelow;
        final balance = Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: _RollingNumber(
                  key: _fx.balance,
                  value: s.balance,
                  fontSize: compact ? 32 : 56,
                ),
              ),
            ),
            if (_win > 0)
              _WinBadge(
                key: ValueKey(_winId),
                amount: _win,
                onEnd: () {
                  if (mounted) {
                    setState(() => _win = 0);
                  }
                },
              ),
          ],
        );
        final header = _order(
          0,
          Row(
            children: [
              Expanded(
                child: compact
                    ? Row(
                        children: [
                          Text(
                            'Balance',
                            style: TypeScale.caption.copyWith(color: t.text2),
                          ),
                          const SizedBox(width: Space.s),
                          Expanded(child: balance),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Balance',
                            style: TypeScale.caption.copyWith(color: t.text2),
                          ),
                          balance,
                        ],
                      ),
              ),
              _OutlineIcon(
                tooltip: 'Fairness',
                icon: Icons.shield_outlined,
                onPressed: () => showFairnessSheet(context, _c),
              ),
              _OutlineIcon(
                tooltip: 'Rules',
                icon: Icons.info_outline,
                onPressed: () => showRulesSheet(context, _c),
              ),
              _OutlineIcon(
                tooltip: 'Settings',
                icon: Icons.tune,
                onPressed: () => showSettingsSheet(
                  context,
                  controller: _c,
                  settings: _store!,
                  autoSpin: _autoSpin,
                  onAutoSpin: _setAutoSpin,
                  onReset: AppSession.maybeOf(context)?.reset ?? () {},
                ),
              ),
            ],
          ),
        );
        // Fixed height, so the broke state never shifts the table; two lines
        // tall once text is enlarged.
        final showRotor = !_c.offline && _c.waking;
        final status = _order(
          0,
          SizedBox(
            height: math.max(
              44.0,
              2 * MediaQuery.textScalerOf(context).scale(13) * 1.4,
            ),
            child: Row(
              children: [
                if (showRotor) ...[
                  const WakingRotor(),
                  const SizedBox(width: Space.s),
                ],
                Expanded(
                  child: Text(
                    _c.offline
                        ? _c.rateLimitedFor != null
                              ? _rateLimitedText(_c.rateLimitedFor!)
                              : 'You\'re offline. Your chips are safe.'
                        : _c.waking
                        ? 'Waking the table\u2026'
                        : s.canTopUp
                        ? 'Out of chips'
                        : onTable > 0
                        ? '${_n(onTable)} on the table · '
                              '${_n(s.available < 0 ? 0 : s.available)} available'
                        : 'Tap a number to place a bet',
                    style: TypeScale.caption.copyWith(color: t.text2),
                  ),
                ),
                if (_c.offline && !_c.busy)
                  TextButton(
                    onPressed: _c.retry,
                    style: TextButton.styleFrom(
                      foregroundColor: t.accent,
                      minimumSize: const Size(44, 44),
                      padding: const EdgeInsets.symmetric(horizontal: Space.s),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      textStyle: TypeScale.caption,
                    ),
                    child: const Text('Try again'),
                  )
                else if (s.canTopUp && _c.connected)
                  TextButton(
                    onPressed: _c.topUp,
                    style: TextButton.styleFrom(
                      foregroundColor: t.accent,
                      minimumSize: const Size(44, 44),
                      padding: const EdgeInsets.symmetric(horizontal: Space.s),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      textStyle: TypeScale.caption,
                    ),
                    child: const Text('Get 10,000 free chips'),
                  ),
              ],
            ),
          ),
        );
        final capsule = _order(
          0,
          CompositedTransformTarget(
            link: _capsuleLink,
            child: Row(
              children: [
                Expanded(
                  child: RoundCapsule(
                    mode: _capsuleMode(),
                    lastResult: s.history.isEmpty ? null : s.history.first,
                    secondsLeft: _left == null
                        ? 0
                        : (_left!.inMilliseconds / 1000).ceil(),
                    progress: progress,
                    liveProgress: _progress,
                    net: _recentNet ?? 0,
                    onTap: s.history.isEmpty
                        ? null
                        : () => setState(() => _historyOpen = !_historyOpen),
                  ),
                ),
                _FairChip(onTap: () => showFairnessSheet(context, _c)),
              ],
            ),
          ),
        );
        final tableArea = _order(
          2,
          LayoutBuilder(
            builder: (context, _) {
              // The table card draws 10 pt outside the
              // grid, plus 8 pt above and below.
              const chrome = 2 * (Space.s + 10);
              // The grid never renders with number rows
              // under 28 pt (TableGeometry.minCellH). A
              // shorter area scrolls instead of scaling.
              final floor = chrome + TableGeometry.minCellH * 14;
              final table = Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.s),
                child: CompositedTransformTarget(
                  link: _tableLink,
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Center(
                      child: TableLayout(
                        controller: _c,
                        onPressChanged: _setPressed,
                        fx: _fx,
                        guideSpot: _coachVisible && _guide == 1 ? _red : null,
                      ),
                    ),
                  ),
                ),
              );
              return Column(
                children: [
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, box) => box.maxHeight >= floor
                          ? table
                          : SingleChildScrollView(
                              child: SizedBox(height: floor, child: table),
                            ),
                    ),
                  ),
                  // One card at a time: the tip first,
                  // then the install hint.
                  if (_coachVisible)
                    _CoachCard(step: _guide, onDismiss: _dismissCoach)
                  else if (_hintDue)
                    _InstallHint(
                      onDismiss: _dismissHint,
                      onShow: () => showInstallGuide(context),
                    ),
                ],
              );
            },
          ),
        );
        final controls = _order(
          3,
          _ControlLayer(
            solid: solid,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ChipSelector(
                  controller: _c,
                  fx: _fx,
                  guideChip: _coachVisible && _guide == 0 ? _guideChip : null,
                ),
                ActionBar(
                  controller: _c,
                  onSpin: _spin,
                  autoSpinIn: _left,
                  autoSpinProgress: progress,
                ),
              ],
            ),
          ),
        );
        final histLeft = split ? pane.control!.left + Space.l : Space.l;
        final histWidth = split
            ? pane.control!.width - 2 * Space.l
            : MediaQuery.sizeOf(context).width - 2 * Space.l;
        // The root already caps text at maxTextScale; this keeps the screen
        // safe when it is shown without the root app.
        final stack = MediaQuery.withClampedTextScaling(
          maxScaleFactor: maxTextScale,
          child: Stack(
            children: [
              if (split) ...[
                // Table on one side of the fold, everything else on the other.
                Positioned.fromRect(
                  rect: pane.table!,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Space.l),
                    child: tableArea,
                  ),
                ),
                Positioned.fromRect(
                  rect: pane.control!,
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: Space.l,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [header, status, capsule],
                        ),
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(
                            Space.l,
                            Space.s,
                            Space.l,
                            Space.s,
                          ),
                          child: _order(
                            1,
                            RecentSpinsBoard(
                              history: s.history,
                              pocketCounts: _c.pocketCounts,
                              latestKey: s.rounds.isEmpty
                                  ? null
                                  : s.rounds.first.nonce,
                              onStats: () => showStatsSheet(context, _c),
                            ),
                          ),
                        ),
                      ),
                      controls,
                    ],
                  ),
                ),
              ] else
                Column(
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: Space.l,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            header,
                            status,
                            capsule,
                            Expanded(child: tableArea),
                          ],
                        ),
                      ),
                    ),
                    controls,
                  ],
                ),
              if (_historyOpen && s.history.isNotEmpty) ...[
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _historyOpen = false),
                  ),
                ),
                Positioned(
                  left: histLeft,
                  top: 0,
                  child: CompositedTransformFollower(
                    link: _capsuleLink,
                    targetAnchor: Alignment.bottomLeft,
                    followerAnchor: Alignment.topLeft,
                    offset: const Offset(0, Space.xs),
                    child: _order(
                      1,
                      SizedBox(
                        width: histWidth,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: t.surface,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: t.line),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(Space.m),
                            child: ResultStrip(history: s.history),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              Positioned.fill(child: GhostLayer(key: _fx.layer)),
              Positioned(
                left: 0,
                top: 0,
                child: CompositedTransformFollower(
                  link: _tableLink,
                  targetAnchor: Alignment.topCenter,
                  followerAnchor: Alignment.bottomCenter,
                  offset: const Offset(0, -Space.xs),
                  child: _order(4, _Toast(text: _toast, shown: _toastShown)),
                ),
              ),
            ],
          ),
        );
        return Scaffold(
          backgroundColor: t.bg,
          body: split
              ? MediaQuery.removePadding(
                  context: context,
                  removeLeft: true,
                  removeTop: true,
                  removeRight: true,
                  removeBottom: true,
                  child: stack,
                )
              : SafeArea(child: stack),
        );
      },
    );
  }
}

/// Groups [child] for VoiceOver and TalkBack and fixes where it comes in the
/// reading order: header and status (0), results and board (1), the table
/// (2), chips, actions and Spin (3), then the toast (4).
Widget _order(double position, Widget child) => Semantics(
  container: true,
  explicitChildNodes: true,
  sortKey: OrdinalSortKey(position),
  child: child,
);

/// The floating bottom layer holding chips, actions and Spin: the only
/// glass on screen. Flutter has no reduced-transparency API, so high
/// contrast is the signal for a solid fill.
class _ControlLayer extends StatelessWidget {
  const _ControlLayer({required this.solid, required this.child});

  final bool solid;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final box = DecoratedBox(
      decoration: BoxDecoration(
        color: solid ? t.surface : t.surface.withValues(alpha: 0.72),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.m),
        child: child,
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.m),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: solid
            ? box
            : BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                child: box,
              ),
      ),
    );
  }
}

/// Small "Fair" chip that opens the fairness sheet.
class _FairChip extends StatelessWidget {
  const _FairChip({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      button: true,
      label: 'Provably fair, opens fairness',
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          child: Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: t.cardRaised,
                borderRadius: BorderRadius.circular(999),
              ),
              child: SizedBox(
                height: 32,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Space.m),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.verified_outlined, size: 14, color: t.text2),
                      const SizedBox(width: Space.xs),
                      Text(
                        'Fair',
                        style: TypeScale.caption.copyWith(color: t.text2),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One-time card above the chips. In the first round it is the guide: one
/// line for each step, then the plain tip once the guide has ended.
class _CoachCard extends StatelessWidget {
  const _CoachCard({required this.step, required this.onDismiss});

  /// 0 and 1 are the guide's steps, 2 the plain tip, 3 after Red was placed.
  final int step;
  final VoidCallback onDismiss;

  /// The line for each [step].
  static const lines = [
    'Pick a chip: tap the 100 chip.',
    'Now tap Red to place your bet.',
    'Tap a number to bet. Tap a line for a split or corner, \u203a for a row.',
    'Nice. Press Spin when you\'re ready.',
  ];

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: t.cardRaised,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Padding(
          padding: const EdgeInsets.only(left: Space.l, right: Space.xs),
          child: Row(
            children: [
              Expanded(
                // The announcement speaks it; the card only shows it.
                child: AnimatedSwitcher(
                  duration: reduced
                      ? Duration.zero
                      : const Duration(milliseconds: 150),
                  child: Align(
                    key: ValueKey(step),
                    alignment: Alignment.centerLeft,
                    child: Text(
                      lines[step],
                      style: TypeScale.caption.copyWith(color: t.text),
                    ),
                  ),
                ),
              ),
              TextButton(
                onPressed: onDismiss,
                style: TextButton.styleFrom(
                  foregroundColor: t.accent,
                  minimumSize: const Size(44, 44),
                ),
                child: const Text('Got it'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Quiet card above the chips: how to install the game from iOS Safari.
class _InstallHint extends StatelessWidget {
  const _InstallHint({required this.onDismiss, required this.onShow});

  final VoidCallback onDismiss;

  /// Opens the illustrated guide.
  final VoidCallback onShow;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    // Large text: "Show me" goes under the words instead of squeezing them.
    final stacked = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final text = Text(
      'Add Tableside to your Home Screen: tap Share, then Add to '
      'Home Screen.',
      style: TypeScale.caption.copyWith(color: t.text),
    );
    final show = TextButton(
      onPressed: onShow,
      style: TextButton.styleFrom(
        foregroundColor: t.accent,
        minimumSize: const Size(44, 44),
      ),
      child: const Text('Show me'),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: t.cardRaised,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Padding(
          padding: const EdgeInsets.only(left: Space.l),
          child: Row(
            children: [
              Expanded(
                child: stacked
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [text, show],
                      )
                    : text,
              ),
              if (!stacked) show,
              IconButton(
                tooltip: 'Dismiss',
                onPressed: onDismiss,
                icon: Icon(Icons.close, size: 18, color: t.text2),
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Refusal message pill under the status bar. Never intercepts taps.
class _Toast extends StatelessWidget {
  const _Toast({required this.text, required this.shown});

  final String text;
  final bool shown;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final d = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 150);
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: shown ? 1 : 0,
        duration: d,
        child: AnimatedSlide(
          offset: shown ? Offset.zero : const Offset(0, -0.3),
          duration: d,
          curve: Curves.easeOut,
          child: Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: t.surface,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: Space.l,
                  vertical: Space.s + 2,
                ),
                child: Text(
                  text,
                  textAlign: TextAlign.center,
                  style: TypeScale.body.copyWith(fontSize: 15, color: t.text),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The balance as big thin digits; each digit that changes rolls vertically
/// inside a slot exactly one line tall. Commas and unchanged digits stay put.
class _RollingNumber extends StatefulWidget {
  const _RollingNumber({super.key, required this.value, this.fontSize = 56});

  final int value;
  final double fontSize;

  @override
  State<_RollingNumber> createState() => _RollingNumberState();
}

class _RollingNumberState extends State<_RollingNumber>
    with SingleTickerProviderStateMixin {
  /// Reduce Motion: the digits don't roll; a change cross-fades instead.
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 150),
    // Already the reduced version: OS Reduce Motion must not shorten it.
    animationBehavior: AnimationBehavior.preserve,
    value: 1,
  );

  @override
  void didUpdateWidget(_RollingNumber old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && MediaQuery.disableAnimationsOf(context)) {
      _fade.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  static const _style = TextStyle(
    fontWeight: FontWeight.w200,
    letterSpacing: -1.5,
    height: 1.1,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final value = widget.value;
    final style = _style.copyWith(color: t.text, fontSize: widget.fontSize);
    final chars = _n(value).split('');
    final reduced = MediaQuery.disableAnimationsOf(context);
    final d = reduced ? Duration.zero : const Duration(milliseconds: 300);
    final probe = TextPainter(
      text: TextSpan(text: '0', style: style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final slot = probe.size;
    probe.dispose();
    return FadeTransition(
      opacity: Tween<double>(begin: 0.4, end: 1).animate(_fade),
      child: Semantics(
        label: 'Balance ${_n(value)}',
        excludeSemantics: true,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < chars.length; i++)
              if (chars[i] == ',')
                Text(',', style: style)
              else
                // Keyed from the right so units stay units as the length grows.
                ClipRect(
                  key: ValueKey(chars.length - i),
                  child: SizedBox(
                    width: slot.width,
                    height: slot.height,
                    child: AnimatedSwitcher(
                      duration: d,
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeOutCubic,
                      layoutBuilder: (current, previous) => Stack(
                        alignment: Alignment.center,
                        children: [...previous, ?current],
                      ),
                      transitionBuilder: (child, anim) {
                        final incoming = child.key == ValueKey(chars[i]);
                        return SlideTransition(
                          position: Tween(
                            begin: Offset(0, incoming ? 1 : -1),
                            end: Offset.zero,
                          ).animate(anim),
                          child: child,
                        );
                      },
                      child: Center(
                        key: ValueKey(chars[i]),
                        child: Text(chars[i], style: style),
                      ),
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

/// "+N" badge in the win colour that rises 12 pt and fades over 1.8 s.
class _WinBadge extends StatelessWidget {
  const _WinBadge({super.key, required this.amount, required this.onEnd});

  final int amount;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 1800),
      curve: Curves.easeOutCubic,
      onEnd: onEnd,
      builder: (_, p, child) => Opacity(
        opacity: (1 - p).clamp(0.0, 1.0),
        child: Transform.translate(offset: Offset(0, -12 * p), child: child),
      ),
      child: Padding(
        padding: const EdgeInsets.only(left: Space.s, bottom: Space.s),
        child: Text(
          '+${_n(amount)}',
          style: TypeScale.button.copyWith(
            fontSize: 20,
            color: t.win,
            fontWeight: FontWeight.w300,
          ),
        ),
      ),
    );
  }
}

/// Plain 44 pt outline icon button.
class _OutlineIcon extends StatelessWidget {
  const _OutlineIcon({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
      icon: Icon(icon, size: 22),
      color: context.tokens.text2,
      onPressed: onPressed,
    );
  }
}
