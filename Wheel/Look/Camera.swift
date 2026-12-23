import SwiftUI
import UIKit

/// Takes pictures of an app nobody has opened yet, for the agent to judge its own work by. The real screens are drawn,
/// by the same code that will show them, in a window behind everything.
enum Camera {
  /// The title of the picture without any data in it.
  static let first = "The first time it's opened"

  /// How the person set it up by hand.
  struct Look { var tint = Color.blue, arrangement = Arrangement() }

  /// In use, and the first time it's opened. Nothing at all if the phone is asleep or in another app, because nothing is drawn then.
  static func shoot(_ code: String, fresh: Tour?, used: Tour?, look: Look = Look()) async -> [Picture] {
    async let first = fresh.asyncMap { tour in await Studio(tour, code, look)?.empty(alone: used == nil) ?? [] }
    async let rest = used.asyncMap { tour in await Studio(tour, code, look)?.used() ?? [] }
    // What it's like to use comes before what it's like to start.
    return (await rest ?? []) + (await first ?? [])
  }

  /// The screen the person has in front of them. `scheme` is the app's own, if it's always light or always dark.
  static func snap(_ scheme: ColorScheme? = nil) -> UIImage? { front.map { draw($0, scheme: scheme) } }

  /// The same, exactly as sharp as it is, to stand in for the screen while something changes behind it.
  static func still() -> UIImage? {
    front.map { window in UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) } }
  }

  fileprivate static var front: UIWindow? {
    UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first { $0.windowLevel == .normal } }.first
  }

  /// Large enough to read the smallest words by, and about a thousand tokens each.
  fileprivate static func draw(_ window: UIWindow, scheme: ColorScheme? = nil, handle: Bool = false) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1.5
    format.opaque = true
    // An agent reads the numbers as they are, and the phone's wider range would make every color look dull.
    format.preferredRange = .standard
    return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
      window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
      frame(window, scheme: scheme, handle: handle)
    }
  }

  /// Just enough of it to tell whether anything is still moving.
  fileprivate static func glance(_ window: UIWindow) -> Data? {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 0.3
    format.opaque = true
    let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
    return image.cgImage?.dataProvider?.data as Data?
  }

  /// What iOS and wheel.ai put on top of every app, so that nothing under it looks free.
  private static func frame(_ window: UIWindow, scheme: ColorScheme?, handle: Bool) {
    let size = window.bounds.size, top = window.safeAreaInsets.top, look = scheme.map { UITraitCollection(userInterfaceStyle: UIUserInterfaceStyle($0)) } ?? window.rootViewController?.traitCollection ?? window.traitCollection
    let ink = UIColor.label.resolvedColor(with: look), pill = { (frame: CGRect, color: UIColor) in
      color.setFill()
      UIBezierPath(roundedRect: frame, cornerRadius: min(frame.width, frame.height) / 2).fill()
    }
    let clock = NSAttributedString(string: "9:41", attributes: [.font: UIFont.systemFont(ofSize: 17, weight: .semibold), .foregroundColor: ink]), room = clock.size()
    clock.draw(at: CGPoint(x: size.width * 0.17 - room.width / 2, y: top * 0.54 - room.height / 2))
    if top > 50 { pill(CGRect(x: size.width / 2 - 62, y: top * 0.52 - 18, width: 124, height: 36), .black) }
    if window.safeAreaInsets.bottom > 0 { pill(CGRect(x: size.width / 2 - 70, y: size.height - 13, width: 140, height: 5), ink) }
    if handle { pill(CGRect(x: size.width - 7, y: size.height / 2 - 22, width: 4, height: 44), .systemGray.resolvedColor(with: look)) }
  }
}

/// One app in its own window, moved from screen to screen.
private final class Studio {
  private let window: UIWindow, app: MiniApp, tour: Tour, home: Commit

  init?(_ tour: Tour, _ code: String, _ look: Camera.Look) {
    guard UIApplication.shared.applicationState != .background, let scene = Camera.front?.windowScene, let home = try? tour.engine.reopen(0) else { return nil }
    self.tour = tour
    self.home = home
    app = MiniApp(code: code, state: nil, tint: look.tint, arrangement: look.arrangement, posing: tour.engine)
    app.pose(home)
    window = UIWindow(windowScene: scene)
    window.windowLevel = .normal - 1
    window.isUserInteractionEnabled = false
    window.accessibilityElementsHidden = true
    // Nobody is watching the sheets slide.
    window.layer.speed = 12
    window.rootViewController = UIHostingController(rootView: Posing(app: app))
    window.isHidden = false
  }

  func empty(alone: Bool) async -> [Picture] {
    defer { close() }
    let light = await picture(Camera.first)
    guard alone else { return [light].compactMap(\.self) }
    return [light, await other(Camera.first)].compactMap(\.self)
  }

  func used() async -> [Picture] {
    defer { close() }
    var all = [await picture("In use")]
    if scrollDown() { all.append(await picture("In use, scrolled to the end")); scrollUp() }
    all.append(await other("In use"))
    if home.tree.kind == "Tabs" {
      for tab in home.tree.kids.dropFirst().prefix(3) {
        app.pose(home, tab: tab.id)
        all.append(await picture(tab.string("text") ?? "Another tab"))
      }
    }
    for (place, title) in tour.screens.prefix(max(1, 7 - all.count)).enumerated() {
      guard let commit = try? tour.engine.reopen(place + 1) else { continue }
      // A sheet has to finish closing before another can open.
      if !app.openSheets.allSatisfy({ commit.screens[$0] != nil }) { app.pose(home); await settle() }
      app.pose(commit)
      all.append(await picture(title.isEmpty ? "A screen it opens" : "“\(title)”, a screen it opens"))
    }
    return all.compactMap(\.self)
  }

  /// The look the phone isn't in right now. Nil for an app that looks the same day and night.
  private func other(_ title: String) async -> Picture? {
    guard app.theme.scheme == nil else { return nil }
    let isNight = window.traitCollection.userInterfaceStyle == .dark
    window.overrideUserInterfaceStyle = isNight ? .light : .dark
    defer { window.overrideUserInterfaceStyle = .unspecified }
    return await picture("\(title), in \(isNight ? "light" : "dark") mode")
  }

  private func picture(_ title: String) async -> Picture? {
    await settle()
    guard app.problem == nil, UIApplication.shared.applicationState != .background, !Task.isCancelled else { return nil }
    return Picture(title: title, image: Camera.draw(window, handle: true))
  }

  /// Waits for its web pages, and then until two quick looks in a row are the same. Something that never stops moving gets a second and a half.
  private func settle() async {
    var last: Data?
    let end = ContinuousClock.now + .seconds(5)
    while !app.isDrawn, ContinuousClock.now < end, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(30)) }
    for _ in 0..<12 where !Task.isCancelled {
      try? await Task.sleep(for: .milliseconds(90))
      let now = Camera.glance(window)
      if now == last { return }
      last = now
    }
  }

  private var list: UIScrollView? {
    func find(_ view: UIView) -> UIScrollView? {
      if let scroll = view as? UIScrollView, !(view is UITextView), scroll.bounds.height > window.bounds.height * 0.5 { return scroll }
      return view.subviews.lazy.compactMap(find).first
    }
    return find(window)
  }
  /// True if there's a good deal more below what fits.
  private func scrollDown() -> Bool {
    guard let list else { return false }
    let end = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height, start = -list.adjustedContentInset.top
    guard end - start > 120 else { return false }
    list.setContentOffset(CGPoint(x: 0, y: end), animated: false)
    return true
  }
  private func scrollUp() { if let list { list.setContentOffset(CGPoint(x: 0, y: -list.adjustedContentInset.top), animated: false) } }

  private func close() {
    app.close()
    window.isHidden = true
    window.rootViewController = nil
  }
}

private struct Posing: View {
  let app: MiniApp
  var body: some View {
    if let tree = app.tree {
      Group { if tree.kind == "Tabs" { TabsView(node: tree) } else { StackView(root: tree, stack: "root") } }
        .environment(app).tint(app.tint).preferredColorScheme(app.theme.scheme)
    }
  }
}

private extension Optional {
  func asyncMap<T>(_ change: (Wrapped) async -> T) async -> T? { if let self { await change(self) } else { nil } }
}
