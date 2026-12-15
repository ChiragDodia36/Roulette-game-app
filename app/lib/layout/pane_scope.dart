import 'package:flutter/material.dart';

import '../theme/tokens.dart';
import 'pane_layout.dart';

/// Tells the screens how the window is laid out right now.
class PaneScope extends InheritedWidget {
  /// Creates the scope around [child].
  const PaneScope({super.key, required this.layout, required super.child});

  /// The current layout.
  final PaneLayout layout;

  /// The layout in force here; a single phone column without a scope.
  static PaneLayout of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PaneScope>()?.layout ??
      const PaneLayout.single(phoneColumnWidth);

  @override
  bool updateShouldNotify(PaneScope old) => layout != old.layout;
}

/// Keeps [child] inside the control pane (both axes) when the window is
/// split, so nothing opens across the fold. In a single column it passes [child]
/// through. With [sheet] the child gets the standard sheet surface.
class InControlPane extends StatelessWidget {
  /// Creates the wrapper.
  const InControlPane({
    super.key,
    required this.child,
    this.sheet = false,
    this.topInset = 0,
  });

  /// The sheet, dialog or page to confine.
  final Widget child;

  /// Whether to draw the standard sheet surface (colour, rounded top).
  final bool sheet;

  /// Space kept above [child] in a single column: the status bar height,
  /// for sheets (the route strips it, and its own safe area would also
  /// shift the pane edges in a split window).
  final double topInset;

  @override
  Widget build(BuildContext context) {
    final body = sheet
        ? Material(
            color: context.tokens.surface,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(Radii.sheet),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: child,
          )
        : child;
    final pane = PaneScope.of(context).control;
    if (pane == null) {
      // One column: a sheet keeps to the same side edges as the table (a
      // side status bar or camera cutout), with the insets then spent.
      final side = sheet ? MediaQuery.paddingOf(context) : EdgeInsets.zero;
      final inset = EdgeInsets.fromLTRB(side.left, topInset, side.right, 0);
      if (inset == EdgeInsets.zero) return body;
      return Padding(
        padding: inset,
        child: sheet
            ? MediaQuery.removePadding(
                context: context,
                removeLeft: true,
                removeRight: true,
                child: body,
              )
            : body,
      );
    }
    final mq = MediaQuery.of(context);
    // The pane rect is already inside the safe area, so no insets inside it.
    return Padding(
      padding: EdgeInsets.fromLTRB(
        pane.left,
        pane.top,
        mq.size.width - pane.right,
        mq.size.height - pane.bottom,
      ),
      child: MediaQuery(
        data: mq.copyWith(
          size: pane.size,
          padding: EdgeInsets.zero,
          viewPadding: EdgeInsets.zero,
        ),
        child: body,
      ),
    );
  }
}

/// Opens [builder] as the app's standard bottom sheet. In a split window it
/// sits inside the control pane (and moves with it when the window changes).
/// With [sheet] false the content draws its own surface.
Future<T?> showPaneSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool sheet = true,
  bool enableDrag = true,
  bool isDismissible = true,
}) {
  final topInset = MediaQuery.paddingOf(context).top;
  return showModalBottomSheet<T>(
    context: context,
    enableDrag: enableDrag,
    isDismissible: isDismissible,
    isScrollControlled: true,
    // Reduce Motion: the sheet appears and leaves without sliding.
    sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : null,
    // Off: the route's own safe area would shift the pane edges. The sheet
    // keeps the top inset itself.
    useSafeArea: false,
    backgroundColor: Colors.transparent,
    elevation: 0,
    // The default 640 cap would fight the pane's own width.
    constraints: const BoxConstraints(),
    builder: (ctx) =>
        InControlPane(sheet: sheet, topInset: topInset, child: builder(ctx)),
  );
}
