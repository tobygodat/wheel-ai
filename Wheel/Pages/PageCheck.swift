import SwiftUI
import WebKit

/// Tries each web page an app shows, out of sight, before anyone sees it: whether it loads, fits the screen, and
/// still works after every control has been used.
enum PageCheck {
  private static let screen = CGSize(width: 393, height: 852)
  /// What the clock and the home indicator cover on it, and any buttons at the top.
  fileprivate static func covered(bar: Bool) -> UIEdgeInsets { UIEdgeInsets(top: bar ? 116 : 62, left: 0, bottom: 34, right: 0) }

  /// `engine` has just been rehearsed and knows its way back to each of these pages.
  static func problems(_ found: [Rehearsal.Page], code: String, engine: Engine, answer: () throws -> Void) async -> [String] {
    let source = Source(code), theme = (try? Theme(engine.info()["theme"])) ?? Theme(), end = ContinuousClock.now + .seconds(6)
    // What's been used on each page, so seeing it again with other data only means trying what's new.
    var problems: [String] = [], tried: [String: [String]] = [:]
    for name in Set(found.map(\.name)).sorted() where source.pages[name] == nil {
      problems.append("Page(\"\(name)\") has no page. Add it in its own ```html \(name) block.")
    }
    guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.windows.first { $0.windowLevel == .normal } }).first else { return problems }
    for (place, page) in found.enumerated() {
      // The phone is asleep or in another app. Pages don't draw then, which says nothing about them.
      guard let html = source.pages[page.name], ContinuousClock.now < end, UIApplication.shared.applicationState != .background else { continue }
      do {
        guard let screen = try engine.visit(place).holding(page.id) else { continue }
        let found = try await attempt(page, html, screen.node, covered: screen.covered, theme, engine, in: window, tried: &tried[page.name, default: []], until: end, answer)
        problems += found.map { "In the page \"\(page.name)\": \($0)" }
      } catch { problems.append("Showing the page \"\(page.name)\": \(error.localizedDescription)") }
    }
    return problems
  }

  private static func attempt(_ page: Rehearsal.Page, _ html: String, _ node: Node, covered: UIEdgeInsets?, _ theme: Theme, _ engine: Engine, in window: UIWindow, tried: inout [String], until limit: ContinuousClock.Instant, _ answer: () throws -> Void) async throws -> [String] {
    var problems: [String] = [], doing = "", inbox: [(name: String, value: JSON)] = [], node = node
    func note(_ text: String) { let text = doing.isEmpty ? text : "After using \"\(doing)\": \(text)"; if !problems.contains(text) { problems.append(text) } }
    let host = PageHost(name: page.name, html: html, data: node["data"] ?? .null, theme: theme.css(tint: .blue))
    host.failed = { problem in note(problem.localizedDescription.replacing("In the page \"\(page.name)\": ", with: "")) }
    host.blocked = { note("It tried to load \($0.isEmpty ? "something" : $0). Pages can only load scripts from cdnjs.cloudflare.com. Get data in the app's script and pass it in.") }
    host.send = { name, value, _ in inbox.append((name, value)) }

    let full = covered != nil
    // It only draws in a window, so it goes in this one, behind everything.
    let tall = node.number("height").map { CGFloat($0) }
    host.view.frame = CGRect(origin: .zero, size: full ? screen : CGSize(width: screen.width - 32, height: tall ?? 300))
    if let covered { host.view.covered = covered }
    // A picture of it needs something behind the words.
    let ground = UIColor(theme.color("background") ?? Color(uiColor: .systemGroupedBackground))
    host.view.isOpaque = true
    host.view.backgroundColor = ground
    host.view.scrollView.backgroundColor = ground
    window.insertSubview(host.view, at: 0)
    defer { host.view.removeFromSuperview() }

    guard try await wait(for: .seconds(4), { host.ready }) else {
      // An error on the way is the reason, and says more.
      return problems.isEmpty ? UIApplication.shared.applicationState == .active ? ["It never finished loading. Look for a loop that never ends."] : [] : problems
    }
    if !full, tall == nil {
      let first = host.height
      host.view.frame.size.height = max(first, 1)
      try await Task.sleep(for: .milliseconds(120))
      if host.height > first + 8 { note("Its height depends on the height it's given, so it keeps growing. Size it by what's in it, not with vh or height: 100%.") }
      if first < 4 { return problems + ["It's empty, so there is nothing to see."] }
    }
    try await Task.sleep(for: .milliseconds(200))
    guard problems.isEmpty, let measured = try await run("return probe.measure(\(covered?.top ?? 0), \(covered?.bottom ?? 0))", host, first: true) as? [String] else { return problems }
    measured.forEach(note)
    if let picture = try? await host.view.takeSnapshot(configuration: nil), picture.isBlank { return problems + ["Nothing shows up on it."] }

    let end = min(limit, .now + .seconds(3))
    while ContinuousClock.now < end, problems.count < 6, let control = try await run("return probe.next(tried)", host, ["tried": tried]) as? [String] {
      tried.append(control[0])
      doing = control[1]
      _ = try await run("probe.use()", host)
      try await Task.sleep(for: .milliseconds(40))
      for message in inbox {
        guard node.handles(message.name) else { note("It sent \"\(message.name)\", but Page(\"\(page.name)\") has no \(message.name) handler."); continue }
        do {
          var commit = try engine.call(node.id + ":" + message.name, message.value)
          if let slip = commit.problem { throw slip.problem }
          try answer()
          commit = try engine.redraw()
          // The app may have moved on to another screen.
          guard let next = commit.holding(page.id)?.node else { return problems }
          node = next
          host.show(node["data"] ?? .null)
        } catch { note("Handling \"\(message.name)\" broke: \(error.localizedDescription)") }
      }
      inbox = []
      try await Task.sleep(for: .milliseconds(40))
    }
    return problems
  }

  /// Nil if the page takes too long, because it may be stuck in a loop.
  private static func run(_ script: String, _ host: PageHost, _ arguments: [String: Any] = [:], first: Bool = false) async throws -> Any? {
    let setup = first ? "globalThis.__probe = \(Engine.resource("probe"));" : "", box = Box()
    host.view.callAsyncJavaScript("\(setup) const probe = globalThis.__probe; \(script)", arguments: arguments, in: nil, in: .page) { box.result = $0 }
    guard try await wait(for: .seconds(2), { box.result != nil }) else { throw Problem(message: "It stopped responding. Look for a loop that never ends.") }
    return try box.result?.get()
  }
  private final class Box { var result: Result<Any, Error>? }

  private static func wait(for limit: Duration, _ test: () -> Bool) async throws -> Bool {
    let end = ContinuousClock.now + limit
    while !test() { guard ContinuousClock.now < end else { return false }; try await Task.sleep(for: .milliseconds(15)) }
    return true
  }
}

private extension Commit {
  /// An element, and what covers it if it has the whole screen to itself.
  func holding(_ id: String) -> (node: Node, covered: UIEdgeInsets?)? {
    // Screens that were opened have a button to go back or close.
    func find(_ node: Node, _ covered: UIEdgeInsets?, opened: Bool) -> (Node, UIEdgeInsets?)? {
      if node.id == id { return (node, covered) }
      let covers = node.kind == "Screen" && node.flag("full") ? PageCheck.covered(bar: opened || node.slots["toolbar"] != nil) : nil
      for kid in node.kids + node.slots.values.joined() { if let found = find(kid, covers, opened: opened) { return found } }
      return nil
    }
    return find(tree, nil, opened: false) ?? screens.values.lazy.compactMap { find($0, nil, opened: true) }.first
  }
}

private extension UIImage {
  /// True if it's one color all over.
  var isBlank: Bool {
    let side = 48
    var pixels = [UInt8](repeating: 0, count: side * side * 4)
    guard let cgImage, let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
    return (0..<4).allSatisfy { channel in
      let values = stride(from: channel, to: pixels.count, by: 4).map { pixels[$0] }
      return Int(values.max() ?? 0) - Int(values.min() ?? 0) < 4
    }
  }
}
