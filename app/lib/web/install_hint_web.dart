import 'dart:js_interop';

import 'install_hint.dart' show isIosSafariTab;

@JS('navigator')
external _Navigator get _navigator;

@JS('matchMedia')
external _MediaQueryList _matchMedia(String query);

extension type _Navigator._(JSObject _) implements JSObject {
  external String get userAgent;
  external String get platform;
  external int get maxTouchPoints;

  /// Safari only: true inside a Home Screen app, undefined elsewhere.
  external bool? get standalone;
}

extension type _MediaQueryList._(JSObject _) implements JSObject {
  external bool get matches;
}

/// True in iOS Safari when the game runs in a tab, not as a Home Screen app.
bool installHintEligible() {
  try {
    final n = _navigator;
    return isIosSafariTab(
      userAgent: n.userAgent,
      platform: n.platform,
      touchPoints: n.maxTouchPoints,
      standalone:
          n.standalone == true ||
          _matchMedia('(display-mode: standalone)').matches,
    );
  } on Object {
    return false;
  }
}
