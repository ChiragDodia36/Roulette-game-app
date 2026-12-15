import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/game_controller.dart';
import '../theme/tokens.dart';
import 'casino_chip.dart';
import 'guide_glow.dart';
import 'table_fx.dart';

/// Row of the five chips. The selected chip grows and wears a white ring; chips the
/// balance can't cover are dimmed but still tappable, so the controller can
/// explain why they're refused.
class ChipSelector extends StatelessWidget {
  /// Creates the selector for [controller].
  const ChipSelector({
    super.key,
    required this.controller,
    this.fx,
    this.guideChip,
  });

  /// The chip the first-bet guide points at, or null.
  final int? guideChip;

  /// Where a placed chip's toss starts; null when no ghosts are drawn.
  final TableFx? fx;

  /// Source of the selected chip and balance.
  final GameController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          // Each chip gets a 44 to 56 pt cell; the face shrinks with it. Under
          // 5 x 44 the row scrolls sideways rather than clip a chip.
          final n = GameController.chipValues.length;
          final cell = (box.maxWidth / n).clamp(_minCell, _maxCell);
          final row = Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              for (final v in GameController.chipValues)
                _Chip(
                  cell: cell,
                  value: v,
                  faceKey: fx?.chipKey(v),
                  guided: guideChip == v,
                  selected: controller.selectedChip == v,
                  affordable: controller.canAfford(v),
                  onTap: () {
                    if (controller.selectedChip != v &&
                        controller.canAfford(v)) {
                      HapticFeedback.selectionClick();
                    }
                    controller.selectChip(v);
                  },
                ),
            ],
          );
          return cell * n > box.maxWidth + 0.01
              ? SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: row,
                )
              : row;
        },
      ),
    );
  }
}

const double _minCell = 44;
const double _maxCell = 56;

class _Chip extends StatefulWidget {
  const _Chip({
    required this.cell,
    required this.value,
    required this.faceKey,
    required this.guided,
    required this.selected,
    required this.affordable,
    required this.onTap,
  });

  final double cell;
  final int value;

  /// Marks the chip face for the toss ghost.
  final GlobalKey? faceKey;

  /// Wears the first-bet guide's glow.
  final bool guided;
  final bool selected;
  final bool affordable;
  final VoidCallback onTap;

  @override
  State<_Chip> createState() => _ChipState();
}

class _ChipState extends State<_Chip> {
  double get _face => widget.cell - 12;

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
              width: widget.cell,
              height: widget.cell,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (widget.guided)
                    const Positioned.fill(
                      child: Padding(
                        padding: EdgeInsets.all(2),
                        child: GuideGlow(circle: true),
                      ),
                    ),
                  AnimatedOpacity(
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
                        child: CasinoChip(
                          key: widget.faceKey,
                          value: v,
                          diameter: _face,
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
    );
  }
}
