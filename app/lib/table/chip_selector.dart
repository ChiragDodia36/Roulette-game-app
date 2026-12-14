import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/game_controller.dart';
import '../theme/tokens.dart';
import 'casino_chip.dart';

/// Row of the five chips. The selected chip grows and wears a white ring; chips the
/// balance can't cover are dimmed but still tappable, so the controller can
/// explain why they're refused.
class ChipSelector extends StatelessWidget {
  /// Creates the selector for [controller].
  const ChipSelector({super.key, required this.controller});

  /// Source of the selected chip and balance.
  final GameController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          for (final v in GameController.chipValues)
            _Chip(
              value: v,
              selected: controller.selectedChip == v,
              affordable: controller.canAfford(v),
              onTap: () {
                if (controller.selectedChip != v && controller.canAfford(v)) {
                  HapticFeedback.selectionClick();
                }
                controller.selectChip(v);
              },
            ),
        ],
      ),
    );
  }
}

class _Chip extends StatefulWidget {
  const _Chip({
    required this.value,
    required this.selected,
    required this.affordable,
    required this.onTap,
  });

  final int value;
  final bool selected;
  final bool affordable;
  final VoidCallback onTap;

  @override
  State<_Chip> createState() => _ChipState();
}

class _ChipState extends State<_Chip> {
  static const double _face = 44;

  bool _down = false;
  bool _focus = false;

  void _set(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final v = widget.value;
    final sel = widget.selected;
    final d = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 250);
    return Semantics(
      button: true,
      selected: sel,
      label: 'Chip $v',
      excludeSemantics: true,
      onTap: widget.onTap,
      child: FocusableActionDetector(
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap();
              return null;
            },
          ),
        },
        child: Listener(
          onPointerDown: (_) => _set(true),
          onPointerUp: (_) => _set(false),
          onPointerCancel: (_) => _set(false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: SizedBox(
              width: 56,
              height: 56,
              child: Center(
                child: AnimatedOpacity(
                  opacity: widget.affordable ? 1 : 0.35,
                  duration: d,
                  child: AnimatedScale(
                    scale: (sel ? 1.12 : 1) * (_down ? 0.97 : 1),
                    duration: _down && d > Duration.zero
                        ? const Duration(milliseconds: 100)
                        : d,
                    curve: Curves.easeOutBack,
                    child: AnimatedContainer(
                      duration: d,
                      curve: Curves.easeOutCubic,
                      padding: const EdgeInsets.all(3),
                      // Selection is the white ring; keyboard focus adds an
                      // outer one so it shows on the selected chip too.
                      foregroundDecoration: _focus
                          ? BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: t.text2,
                                width: 2,
                                strokeAlign: BorderSide.strokeAlignOutside,
                              ),
                            )
                          : null,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: sel ? t.text : Colors.transparent,
                          width: 2,
                        ),
                      ),
                      child: CasinoChip(value: v, diameter: _face),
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
