import Flutter
import UIKit

/// A zero-size invisible view. UIKit tracks reserved-region reads made in
/// `updateConstraints()`, so reading them here gets a call whenever a region
/// changes, even without a resize (for example the fold activating).
private final class RegionProbe: UIView {
  var onUpdate: (() -> Void)?

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    // Covers the host, so regions overlapping it are the ones reported.
    autoresizingMask = [.flexibleWidth, .flexibleHeight]
    isAccessibilityElement = false
    backgroundColor = .clear
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  override func updateConstraints() {
    // Read in this view's superview space; the host converts to its own.
    _ = readRegions()
    super.updateConstraints()
    onUpdate?()
  }

  /// The regions as seen from the controller view's coordinates.
  func readRegions() -> [[String: Any]] {
    guard #available(iOS 27.1, *), let host = superview else { return [] }
    let kinds: [(String, UIView.ReservedRegion.Kind)] = [
      ("division", .division), ("occlusion", .occlusion),
    ]
    return kinds.flatMap { name, kind in
      reservedRegions(kind: kind).filter(\.isActive).map { region in
        let f = convert(region.frame, to: host)
        return [
          "kind": name, "x": f.origin.x, "y": f.origin.y,
          "w": f.size.width, "h": f.size.height,
        ] as [String: Any]
      }
    }
  }
}

/// Reports the iOS 27.1 reserved regions (the fold and the camera) to Dart on
/// `tableside/reserved_regions`, so the table can split at the fold.
class TablesideViewController: FlutterViewController {
  private var channel: FlutterMethodChannel?
  private var sent: [[String: Any]]?
  private let probe = RegionProbe(frame: .zero)

  override func viewDidLoad() {
    super.viewDidLoad()
    let channel = FlutterMethodChannel(
      name: "tableside/reserved_regions",
      binaryMessenger: engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "get" {
        result(self?.currentRegions() ?? [])
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
    probe.onUpdate = { [weak self] in self?.sendIfChanged() }
    probe.frame = view.bounds
    view.addSubview(probe)
    // A posture change (half-open, flat) can flip a region between active and
    // inactive without any layout pass, so these also re-read the regions.
    if #available(iOS 17.0, *) {
      registerForTraitChanges(
        [UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self,
         UITraitUserInterfaceIdiom.self, UITraitDisplayScale.self]
      ) { (self: TablesideViewController, _: UITraitCollection) in
        self.refresh()
      }
    }
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    sendIfChanged()
  }

  override func viewWillTransition(
    to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator
  ) {
    super.viewWillTransition(to: size, with: coordinator)
    coordinator.animate(alongsideTransition: nil) { [weak self] _ in
      self?.refresh()
    }
  }

  override func traitCollectionDidChange(_ previous: UITraitCollection?) {
    super.traitCollectionDidChange(previous)
    refresh()
  }

  override func viewSafeAreaInsetsDidChange() {
    super.viewSafeAreaInsetsDidChange()
    refresh()
  }

  /// Re-reads the regions now and again once UIKit has settled, and asks the
  /// probe to run `updateConstraints()` again.
  private func refresh() {
    probe.setNeedsUpdateConstraints()
    sendIfChanged()
    DispatchQueue.main.async { [weak self] in self?.sendIfChanged() }
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    sendIfChanged()
  }

  /// Active division and occlusion regions in view points, which are
  /// Flutter's logical pixels. Empty below iOS 27.1.
  private func currentRegions() -> [[String: Any]] {
    return probe.readRegions()
  }

  private func sendIfChanged() {
    let now = currentRegions()
    if let sent, NSArray(array: sent).isEqual(to: now) { return }
    sent = now
    channel?.invokeMethod("update", arguments: now)
  }
}
