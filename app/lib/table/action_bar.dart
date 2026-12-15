import 'package:flutter/material.dart';
import 'package:roulette_engine/roulette_engine.dart';

import '../state/game_controller.dart';
import '../theme/tokens.dart';

/// The press-feedback fade and scale: instant under Reduce Motion.
Duration _press(BuildContext context) => MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : const Duration(milliseconds: 100);

/// Undo, Clear, Double, Rebet and the Spin button for the betting phase.
class ActionBar extends StatelessWidget {
  /// Creates the bar. [onSpin] runs when Spin is tapped; the screen does the
  /// rest (lock, animate, settle).
  const ActionBar({
    super.key,
    required this.controller,
    required this.onSpin,
    this.autoSpinIn,
    this.autoSpinProgress = 1,
  });

  /// Source of table state and the action handlers.
  final GameController controller;

  /// Called once per spin when Spin is tapped.
  final VoidCallback onSpin;

  /// Time left before the table spins on its own, or null when no countdown
  /// is running. Shown in the Spin label.
  final Duration? autoSpinIn;

  /// Fraction of the betting window left (1 down to 0), drawn as the thin bar
  /// along the bottom of the Spin button while [autoSpinIn] is set.
  final double autoSpinProgress;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final s = controller.state;
        final betting = s.phase == Phase.betting;
        final idle = betting && !controller.busy;
        final can = idle && controller.ready;
        final empty = s.table.stacks.isEmpty;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                _TextAction(
                  label: 'Undo',
                  icon: Icons.undo_rounded,
                  onTap: can && s.table.canUndo ? controller.undo : null,
                ),
                _TextAction(
                  label: 'Clear',
                  icon: Icons.delete_outline_rounded,
                  onTap: can && !empty ? controller.clear : null,
                ),
                _TextAction(
                  label: 'Double',
                  icon: null,
                  glyph: '×2',
                  // Doubling needs as many free chips as are on the table.
                  onTap: can && !empty && s.available >= s.table.total
                      ? controller.doubleBets
                      : null,
                ),
                _TextAction(
                  label: 'Rebet',
                  icon: Icons.replay_rounded,
                  // Only on an empty table, so a rebet can never stack silently.
                  onTap: can && empty && s.lastBets.isNotEmpty
                      ? controller.rebet
                      : null,
                ),
              ],
            ),
            const SizedBox(height: Space.xs),
            _SpinButton(
              idle: idle,
              canSpin: can && !empty && controller.connected,
              blocked: controller.offline
                  ? 'Offline'
                  : controller.waking
                  ? 'Waking the table…'
                  : controller.connected
                  ? null
                  : 'Connecting…',
              onSpin: onSpin,
              autoSpinIn: autoSpinIn,
              autoSpinProgress: autoSpinProgress,
            ),
          ],
        );
      },
    );
  }
}

/// Icon over a small label; ivory when enabled, dim when not.
class _TextAction extends StatefulWidget {
  const _TextAction({
    required this.label,
    required this.icon,
    this.glyph,
    required this.onTap,
  });

  final String label;
  final IconData? icon;

  /// Text glyph drawn in place of [icon].
  final String? glyph;
  final VoidCallback? onTap;

  @override
  State<_TextAction> createState() => _TextActionState();
}

class _TextActionState extends State<_TextAction> {
  bool _down = false;
  bool _focus = false;

  void _set(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final enabled = widget.onTap != null;
    final ink = t.text.withValues(alpha: enabled ? 1 : 0.3);
    return Expanded(
      child: Semantics(
        button: true,
        enabled: enabled,
        label: widget.label,
        excludeSemantics: true,
        onTap: widget.onTap,
        child: FocusableActionDetector(
          enabled: enabled,
          onShowFocusHighlight: (v) => setState(() => _focus = v),
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                widget.onTap?.call();
                return null;
              },
            ),
          },
          child: Listener(
            onPointerDown: (_) => enabled ? _set(true) : null,
            onPointerUp: (_) => _set(false),
            onPointerCancel: (_) => _set(false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: _FocusRing(
                  show: _focus,
                  radius: Radii.button,
                  child: AnimatedOpacity(
                    opacity: _down ? 0.6 : 1,
                    duration: _press(context),
                    curve: Curves.easeOut,
                    child: Center(
                      child: MediaQuery.withClampedTextScaling(
                        // Like the grid: bigger, but the row stays compact.
                        maxScaleFactor: 1.3,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minHeight: 22,
                                ),
                                child: widget.icon != null
                                    ? Icon(widget.icon, size: 20, color: ink)
                                    : Text(
                                        widget.glyph!,
                                        style: TextStyle(
                                          fontSize: 18,
                                          height: 1.2,
                                          fontWeight: FontWeight.w600,
                                          color: ink,
                                        ),
                                      ),
                              ),
                              Text(
                                widget.label,
                                style: TypeScale.caption.copyWith(
                                  fontSize: 11,
                                  color: ink,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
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

/// Full-width Spin pill. Disables itself on the first tap (R7) and re-arms
/// once the controller is idle in the betting phase again.
class _SpinButton extends StatefulWidget {
  const _SpinButton({
    required this.idle,
    required this.canSpin,
    this.blocked,
    required this.onSpin,
    required this.autoSpinIn,
    required this.autoSpinProgress,
  });

  /// Betting phase and not busy.
  final bool idle;

  /// Idle, ready and the table has chips.
  final bool canSpin;

  /// Why spinning is off even with chips down (e.g. offline), or null.
  final String? blocked;
  final VoidCallback onSpin;
  final Duration? autoSpinIn;
  final double autoSpinProgress;

  @override
  State<_SpinButton> createState() => _SpinButtonState();
}

class _SpinButtonState extends State<_SpinButton> {
  static const double _radius = 999;

  bool _pressed = false;
  bool _down = false;
  bool _focus = false;

  @override
  void didUpdateWidget(_SpinButton old) {
    super.didUpdateWidget(old);
    if (_pressed && widget.idle) _pressed = false;
  }

  void _set(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  void _tap() {
    if (_pressed) return;
    setState(() => _pressed = true);
    widget.onSpin();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final enabled = widget.canSpin && !_pressed;
    final left = widget.autoSpinIn;
    final counting = enabled && left != null;
    final secs = counting ? (left.inMilliseconds / 1000).ceil() : 0;
    // Empty table: a quiet raised pill instead of a dimmed gradient.
    final empty = widget.idle && !_pressed && !widget.canSpin;
    final label = empty
        ? (widget.blocked ?? 'Place a bet to spin')
        : widget.idle && !_pressed
        ? (counting ? 'Spin · ${secs}s' : 'Spin')
        : 'Spinning…';
    return Semantics(
      button: true,
      enabled: enabled,
      label: counting
          ? 'Spin, auto-spins in $secs ${secs == 1 ? 'second' : 'seconds'}'
          : label,
      excludeSemantics: true,
      onTap: enabled ? _tap : null,
      child: FocusableActionDetector(
        enabled: enabled,
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _tap();
              return null;
            },
          ),
        },
        child: Listener(
          onPointerDown: (_) => enabled ? _set(true) : null,
          onPointerUp: (_) => _set(false),
          onPointerCancel: (_) => _set(false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: enabled ? _tap : null,
            child: AnimatedOpacity(
              opacity: enabled || empty ? 1 : 0.5,
              duration: _press(context),
              child: AnimatedScale(
                scale: _down && _press(context) > Duration.zero ? 0.97 : 1,
                duration: _press(context),
                curve: Curves.easeOut,
                child: _FocusRing(
                  show: _focus,
                  inset: true, // black on the pastel fill, so it shows
                  radius: _radius,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(_radius),
                    child: AnimatedSwitcher(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 200),
                      child: Container(
                        key: ValueKey(empty),
                        width: double.infinity,
                        height: 54,
                        alignment: Alignment.center,
                        decoration: empty
                            ? BoxDecoration(color: t.cardRaised)
                            : BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [t.accent, t.accentEnd],
                                ),
                              ),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Center(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  label,
                                  style: TypeScale.button.copyWith(
                                    color: empty ? t.text2 : t.ink,
                                  ),
                                ),
                              ),
                            ),
                            if (counting)
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                height: 2,
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  child: FractionallySizedBox(
                                    widthFactor: widget.autoSpinProgress.clamp(
                                      0.0,
                                      1.0,
                                    ),
                                    heightFactor: 1,
                                    child: ColoredBox(
                                      color: t.ink.withValues(alpha: 0.2),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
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

/// 2 pt outline in the text colour, drawn only while keyboard-focused.
class _FocusRing extends StatelessWidget {
  const _FocusRing({
    required this.show,
    required this.child,
    this.inset = false,
    this.radius = Radii.button,
  });

  final bool show;

  /// Draw in ink inside a light button instead of in the text colour.
  final bool inset;
  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(radius),
      border: show
          ? Border.all(
              color: inset ? context.tokens.ink : context.tokens.text,
              width: 2,
              strokeAlign: inset
                  ? BorderSide.strokeAlignInside
                  : BorderSide.strokeAlignOutside,
            )
          : null,
    ),
    child: child,
  );
}
