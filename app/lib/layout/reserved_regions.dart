import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What a reserved region is for.
enum RegionKind {
  /// Where the layout should divide in two (the fold).
  division,

  /// Something that hides content, such as the camera.
  occlusion,
}

/// An area of the window the layout has to respect, in logical pixels.
@immutable
class ReservedRegion {
  /// Creates a region of [kind] covering [rect].
  const ReservedRegion(this.kind, this.rect);

  /// What the region is for.
  final RegionKind kind;

  /// Where it is, in window coordinates (margins included).
  final Rect rect;

  @override
  bool operator ==(Object other) =>
      other is ReservedRegion && other.kind == kind && other.rect == rect;

  @override
  int get hashCode => Object.hash(kind, rect);
}

/// The reserved regions iOS 27.1 reports (fold and camera), fed by the
/// `tableside/reserved_regions` channel. Two-pane layouts only apply when
/// [enabled], which is true on iOS and false on the web and elsewhere.
class ReservedRegions extends ValueNotifier<List<ReservedRegion>> {
  /// Creates the notifier. Tests pass [initial] and [enabled] directly.
  ReservedRegions({
    this.enabled = false,
    List<ReservedRegion> initial = const [],
  }) : super(initial);

  /// The notifier the app uses: enabled on iOS only.
  factory ReservedRegions.platform() => ReservedRegions(
    enabled: !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS,
  );

  /// Whether the window may split into two panes.
  final bool enabled;

  static const _channel = MethodChannel('tableside/reserved_regions');
  bool _listening = false;

  /// Starts listening to the native side and asks for the current regions.
  /// Does nothing unless [enabled]; a missing native side leaves no regions.
  Future<void> listen() async {
    if (!enabled || _listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'update') value = _parse(call.arguments);
    });
    try {
      value = _parse(await _channel.invokeMethod<Object>('get'));
    } on PlatformException {
      // Keep what we have.
    } on MissingPluginException {
      // No native side (older iOS build): no regions.
    }
  }

  /// Parses `[{kind, x, y, w, h}]`; anything unreadable is dropped.
  static List<ReservedRegion> _parse(Object? raw) {
    if (raw is! List) return const [];
    final out = <ReservedRegion>[];
    for (final e in raw) {
      if (e is! Map) continue;
      final kind = switch (e['kind']) {
        'division' => RegionKind.division,
        'occlusion' => RegionKind.occlusion,
        _ => null,
      };
      final x = e['x'], y = e['y'], w = e['w'], h = e['h'];
      if (kind == null || x is! num || y is! num || w is! num || h is! num) {
        continue;
      }
      out.add(
        ReservedRegion(
          kind,
          Rect.fromLTWH(x.toDouble(), y.toDouble(), w.toDouble(), h.toDouble()),
        ),
      );
    }
    return out;
  }
}
