import 'package:flutter/material.dart';
import 'package:roulette_engine/roulette_engine.dart';

import '../state/game_controller.dart';
import '../theme/tokens.dart';

/// Undo, Clear, Double, Rebet and the Spin button for the betting phase.
class ActionBar extends StatelessWidget {
  /// Creates the bar. [onSpin] runs when Spin is tapped; the screen does the
  /// rest (lock, animate, settle).
  const ActionBar({super.key, required this.controller, required this.onSpin});

  /// Source of table state and the action handlers.
  final GameController controller;

  /// Called once per spin when Spin is tapped.
  final VoidCallback onSpin;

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
                  onTap: can && s.table.canUndo ? controller.undo : null,
                ),
                _TextAction(
                  label: 'Clear',
                  onTap: can && !empty ? controller.clear : null,
                ),
                _TextAction(
                  label: 'Double',
                  onTap: can && !empty ? controller.doubleBets : null,
                ),
                _TextAction(
                  label: 'Rebet',
                  onTap: can && s.lastBets.isNotEmpty ? controller.rebet : null,
                ),
              ],
            ),
            const SizedBox(height: Space.s),
            _SpinButton(idle: idle, canSpin: can && !empty, onSpin: onSpin),
          ],
        );
      },
    );
  }
}

/// Pressed-on-pointer-down wrapper: a quick darken while the finger is down.
class _TextAction extends StatefulWidget {
  const _TextAction({required this.label, required this.onTap});

  final String label;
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
    final enabled = widget.onTap != null;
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
                constraints: const BoxConstraints(minHeight: 44),
                child: _FocusRing(
                  show: _focus,
                  child: Center(
                    child: AnimatedOpacity(
                      opacity: !enabled ? 0.4 : (_down ? 0.6 : 1),
                      duration: const Duration(milliseconds: 100),
                      curve: Curves.easeOut,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          widget.label,
                          style: TypeScale.button.copyWith(
                            color: context.tokens.text,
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

/// Full-width Spin button. Disables itself on the first tap (R7) and re-arms
/// once the controller is idle in the betting phase again.
class _SpinButton extends StatefulWidget {
  const _SpinButton({
    required this.idle,
    required this.canSpin,
    required this.onSpin,
  });

  /// Betting phase and not busy.
  final bool idle;

  /// Idle, ready and the table has chips.
  final bool canSpin;
  final VoidCallback onSpin;

  @override
  State<_SpinButton> createState() => _SpinButtonState();
}

class _SpinButtonState extends State<_SpinButton> {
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
    final label = widget.idle && !_pressed ? 'Spin' : 'Spinning…';
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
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
              opacity: enabled ? 1 : 0.4,
              duration: const Duration(milliseconds: 100),
              child: AnimatedScale(
                scale: _down ? 0.97 : 1,
                duration: const Duration(milliseconds: 100),
                curve: Curves.easeOut,
                child: _FocusRing(
                  show: _focus,
                  inset: true, // ink on the chalk fill, so it shows
                  child: Container(
                    width: double.infinity,
                    height: 56,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: t.chalk,
                      borderRadius: BorderRadius.circular(Radii.button),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        label,
                        style: TypeScale.button.copyWith(color: t.ink),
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
  });

  final bool show;

  /// Draw in ink inside a light button instead of in the text colour.
  final bool inset;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(Radii.button),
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
