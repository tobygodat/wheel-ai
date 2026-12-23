import Foundation

/// What the person arranged by hand. It's kept apart from the code and goes on top each time the app draws,
/// so it's still there after the agent rewrites the app.
nonisolated struct Arrangement: Codable, Hashable, Sendable {
  /// Something typed or picked over what the code says. It counts while the code still says that,
  /// so a button renamed from "Start" can still turn into "Pause".
  struct Swap: Codable, Hashable, Sendable {
    /// Nil on a sketch. The finished app fills it in the first time that part is on screen.
    var was: String?
    var now: String
    func over(_ text: String) -> String { was == nil || was == text ? now : text }
  }

  struct Part: Codable, Hashable, Sendable {
    var hidden: Bool?
    var title: Swap?
    var chart: String?
    var size: Double?
    var button: String?
    var picker: String?
  }

  var name: Swap?
  var color: Swap?
  /// Part names in the order they should appear, from every screen that has been rearranged.
  var order: [String] = []
  var parts: [String: Part] = [:]

  /// A swap for something on screen, remembering what the code says under it. Nil if it's back to that.
  static func swap(_ old: Swap?, shown: String, to new: String) -> Swap? {
    let was = old.flatMap { $0.now == shown ? $0.was : nil } ?? shown
    return new.isEmpty || new == was ? nil : Swap(was: was, now: new)
  }
  /// What's on screen once one swap has taken the place of another.
  static func moved(_ shown: String, from old: Swap?, to new: Swap?) -> String {
    let was = old.flatMap { $0.now == shown ? $0.was : nil } ?? shown
    return new?.over(was) ?? was
  }

  // MARK: Parts

  /// The name of each child of a screen, or nil if it can't be arranged. The agent names them with `part`.
  /// Anything it left unnamed goes by where it is.
  static func keys(of screen: Node) -> [String?] {
    // Screens opened from a list are all the same screen, whichever item they show.
    let place = screen.id.split(separator: "/").map { Int($0.prefix { $0 != ">" }) == nil ? "*" : String($0) }.joined(separator: "/")
    var counts: [String: Int] = [:]
    func numbered(_ name: String) -> Int { counts[name, default: 0] += 1; return counts[name]! }
    return screen.kids.map { kid in
      if ["Sheet", "Spacer", "Divider"].contains(kid.kind) { return nil }
      if let name = kid.string("part") { let n = numbered(name); return n == 1 ? name : "\(name) \(n)" }
      // Loose rows come and go with the data, so a place among them means nothing.
      return ["Row", "Link"].contains(kid.kind) ? nil : "\(place)|\(kid.kind) \(numbered(kid.kind))"
    }
  }

  /// What to call a part in front of the person.
  static func label(_ part: Node) -> String {
    guard let name = part.string("part"), !name.contains("|") else { return part.string("text") ?? part.kind }
    return name
  }

  /// The names the agent gave the parts of this screen, or of each tab.
  static func named(in node: Node) -> [String] {
    guard node.kind == "Screen" else { return node.kids.flatMap(named) }
    return (node.kids + (node.slots["bottom"] ?? [])).compactMap { $0.kind == "Sheet" ? nil : $0.string("part") }
  }

  // MARK: Drawing

  /// The same screen as the person arranged it. While they're arranging, what they hid stays in, marked.
  func applied(to node: Node, arranging: Bool = false) -> Node {
    guard arranging || self != Arrangement() else { return node }
    var node = node
    guard node.kind == "Screen" else {
      if ["Tabs", "Tab"].contains(node.kind) { node.kids = node.kids.map { applied(to: $0, arranging: arranging) } }
      return node
    }
    if let name, let text = node.string("text"), text == name.was { node.props["text"] = .string(name.now) }
    let keys = Self.keys(of: node), kids = zip(node.kids, keys).map { kid, key in key.map { dressed(kid, $0) } ?? kid }
    node.kids = kids
    // Only parts that have been moved trade places. New ones stay where the code puts them.
    let slots = keys.indices.filter { keys[$0].map(order.contains) == true }
    for (slot, from) in zip(slots, slots.sorted { order.firstIndex(of: keys[$0]!)! < order.firstIndex(of: keys[$1]!)! }) { node.kids[slot] = kids[from] }
    if let bottom = node.slots["bottom"] { node.slots["bottom"] = bottom.map { dressed($0, $0.string("part") ?? "\(node.id)|bottom") } }
    if !arranging {
      node.kids.removeAll(where: \.isHidden)
      node.slots["bottom"]?.removeAll(where: \.isHidden)
      if node.slots["bottom"]?.isEmpty == true { node.slots["bottom"] = nil }
    }
    return node
  }

  private func dressed(_ node: Node, _ key: String) -> Node {
    var node = node
    node.props["part"] = .string(key)
    guard let part = parts[key] else { return node }
    if part.hidden == true { node.props[Node.hiddenMark] = .bool(true) }
    if let title = part.title, let text = node.string("text") { node.props["text"] = .string(title.over(text)) }
    return Self.styled(node, part)
  }

  private static func styled(_ node: Node, _ part: Part) -> Node {
    var node = node
    switch node.kind {
    case "Chart":
      let type = node.string("type") ?? "bar"
      // A pie holds different data, and a line needs more than the one point that "point" is used for.
      if let chart = part.chart, type != "pie", type != "point" || chart == "bar" { node.props["type"] = .string(chart) }
      if let size = part.size { node.props["height"] = .number((node.number("height") ?? 180) * size) }
    case "Ring": if let size = part.size { node.props[Node.scaleMark] = .number(size) }
    case "Button": if let button = part.button { node.props["style"] = .string(button) }
    case "Picker": if let picker = part.picker { node.props["style"] = .string(picker) }
    default: break
    }
    node.kids = node.kids.map { styled($0, part) }
    return node
  }

  // MARK: Changing

  /// Puts a part at a new place among the ones on the same screen.
  mutating func move(_ part: String, to place: Int, among shown: [String]) {
    var now = shown.filter { $0 != part }
    now.insert(part, at: min(max(place, 0), now.count))
    let slots = order.indices.filter { shown.contains(order[$0]) }
    // Parts that aren't on screen right now keep their place between the others.
    if slots.count == shown.count { for (slot, name) in zip(slots, now) { order[slot] = name } }
    else { order = order.filter { !shown.contains($0) } + now }
  }

  /// Ties titles typed on the sketch to what the finished app says in the same place.
  func settled(on screen: Node) -> Arrangement {
    var new = self
    guard parts.values.contains(where: { $0.title != nil && $0.title?.was == nil }) else { return self }
    guard screen.kind == "Screen" else { return screen.kids.reduce(self) { $0.settled(on: $1) } }
    for (node, key) in zip(screen.kids, Self.keys(of: screen)) + (screen.slots["bottom"] ?? []).map({ ($0, $0.string("part")) }) {
      if let key, let text = node.string("text"), new.parts[key]?.title != nil, new.parts[key]?.title?.was == nil { new.parts[key]?.title?.was = text }
    }
    return new
  }

  // MARK: The agent

  /// Takes `resetLook: ["Progress"]` out of new code and says which parts it named. The agent sends it
  /// when the person asks for something that goes against what they set by hand.
  static func resets(in code: String) -> (code: String, parts: [String]) {
    guard let found = code.firstMatch(of: /resetLook:\s*\[([^\]]*)\]\s*,?/) else { return (code, []) }
    return (code.replacing(/resetLook:\s*\[([^\]]*)\]\s*,?/, with: ""), found.1.matches(of: /"([^"]*)"|'([^']*)'/).compactMap { ($0.1 ?? $0.2).map(String.init) })
  }

  mutating func forget(_ names: [String]) {
    order.removeAll { names.contains($0) }
    for name in names { parts[name] = nil }
  }

  /// Only the parts that are named in the code. The other names come from the person's data.
  func known(in code: String) -> Arrangement {
    var known = self
    known.order.removeAll { !code.contains($0) }
    known.parts = parts.filter { code.contains($0.key) }
    // A new title is kept with the one it stands in for, which can come from the data too.
    for (name, part) in known.parts { if let was = part.title?.was, !code.contains(was) { known.parts[name]?.title = nil } }
    return known
  }

  /// The same thing in words, so the agent knows what it will be shown as.
  var brief: String? {
    var lines: [String] = []
    if let name { lines.append("The app is called \"\(name.now)\".") }
    if let color { lines.append("Its color is \(color.now.lowercased()).") }
    if order.count > 1 { lines.append("Parts go in this order: " + order.filter { !$0.contains("|") }.map { "\"\($0)\"" }.joined(separator: ", ") + ".") }
    for (name, part) in parts.sorted(by: { $0.key < $1.key }) where !name.contains("|") {
      var facts: [String] = []
      if part.hidden == true { facts.append("hidden") }
      if let title = part.title { facts.append("titled \"\(title.now)\"") }
      if let chart = part.chart { facts.append("drawn as \(chart == "area" ? "an" : "a") \(chart) chart") }
      if let size = part.size, size != 1 { facts.append(size > 1 ? "larger" : "smaller") }
      if let button = part.button { facts.append("a \(button) button") }
      if let picker = part.picker { facts.append("a \(picker) picker") }
      if !facts.isEmpty { lines.append("\"\(name)\" is \(facts.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))).") }
    }
    return lines.isEmpty ? nil : lines.map { "- \($0)" }.joined(separator: "\n")
  }
}

nonisolated extension Node {
  fileprivate static let hiddenMark = "#hidden"
  static let scaleMark = "#scale"
  var isHidden: Bool { flag(Self.hiddenMark) }
}
