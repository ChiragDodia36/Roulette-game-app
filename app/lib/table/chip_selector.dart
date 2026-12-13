import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/game_controller.dart';
import '../theme/tokens.dart';

/// Row of the five chip values. The selected chip wears a ring; chips the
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
  static const double _face = 48;
  static const double _gap = 3;
  static const double _ring = 2.5;

  bool _down = false;
  bool _focus = false;

  void _set(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final v = widget.value;
    final label = v == 1000 ? '1K' : '$v';
    return Semantics(
      button: true,
      selected: widget.selected,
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
            child: AnimatedOpacity(
              opacity: widget.affordable ? 1 : 0.4,
              duration: const Duration(milliseconds: 150),
              child: AnimatedScale(
                scale: _down ? 0.97 : 1,
                duration: const Duration(milliseconds: 100),
                curve: Curves.easeOut,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  curve: Curves.easeOut,
                  padding: const EdgeInsets.all(_gap),
                  // Selection is the solid ring; keyboard focus adds a
                  // second, outer ring so it shows on the selected chip too.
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
                      color: widget.selected ? t.text : Colors.transparent,
                      width: _ring,
                    ),
                  ),
                  child: Container(
                    width: _face,
                    height: _face,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: t.chipColor(v),
                    ),
                    child: Text(
                      label,
                      style: TypeScale.button.copyWith(
                        color: t.chipLabelColor(v),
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
