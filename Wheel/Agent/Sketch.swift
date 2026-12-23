import Foundation

/// The first drawing of a new app. The agent sends it ahead of the code, so there's something to arrange while it writes.
nonisolated struct Sketch: Equatable, Sendable {
  var code: String
  var name = "", symbol = "", color = ""
  /// What the app will be made of, in the order it appears.
  var parts: [String] = []

  /// Runs the sketch out of sight. Nil if it doesn't work, which costs nothing: the app itself is still on its way.
  @concurrent static func read(_ code: String) async -> Sketch? {
    guard let engine = try? Engine(code: code, host: Host()), let first = try? engine.start(state: nil), let info = try? engine.info() else { return nil }
    var parts = Arrangement.named(in: first.tree)
    // What the app is for can sit one screen in.
    for link in first.tree.links.prefix(3) {
      guard let inside = try? engine.navigate([link.id]).screens[link.id] else { continue }
      parts += Arrangement.named(in: inside)
    }
    guard !parts.isEmpty else { return nil }
    var seen = Set<String>()
    return Sketch(code: code, name: info["name"]?.string ?? "", symbol: info["symbol"]?.string ?? "", color: info["color"]?.string ?? "", parts: parts.filter { seen.insert($0).inserted })
  }
}

nonisolated extension Node {
  /// Every row here that opens a screen.
  var links: [Node] { (kind == "Link" ? [self] : []) + kids.flatMap(\.links) }
}

/// One line of the list that shows how far along an app is.
nonisolated struct Step: Identifiable, Equatable, Sendable {
  enum State { case waiting, doing, done }
  var id: String
  var name: String
  var state: State
  /// False for parts that turned up in the code without being in the sketch.
  var planned = true
}
