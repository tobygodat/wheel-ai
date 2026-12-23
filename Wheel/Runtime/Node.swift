import Foundation

nonisolated enum JSON: Codable, Hashable, Sendable {
  case null, bool(Bool), number(Double), string(String), array([JSON]), object([String: JSON])

  init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if c.decodeNil() { self = .null }
    else if let v = try? c.decode(Bool.self) { self = .bool(v) }
    else if let v = try? c.decode(Double.self) { self = .number(v) }
    else if let v = try? c.decode(String.self) { self = .string(v) }
    else if let v = try? c.decode([JSON].self) { self = .array(v) }
    else { self = .object(try c.decode([String: JSON].self)) }
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.singleValueContainer()
    switch self {
    case .null: try c.encodeNil()
    case .bool(let v): try c.encode(v)
    case .number(let v): if let whole = Int(exactly: v) { try c.encode(whole) } else { try c.encode(v) }
    case .string(let v): try c.encode(v)
    case .array(let v): try c.encode(v)
    case .object(let v): try c.encode(v)
    }
  }

  subscript(key: String) -> JSON? { if case .object(let o) = self { o[key] } else { nil } }

  var string: String? {
    switch self {
    case .string(let v): v
    case .number(let v): v.formatted(.number.grouping(.never).precision(.fractionLength(0...6)))
    case .bool(let v): v ? "true" : "false"
    default: nil
    }
  }
  var number: Double? { switch self { case .number(let v): v; case .string(let v): Double(v); default: nil } }
  var bool: Bool? { switch self { case .bool(let v): v; case .number(let v): v != 0; default: nil } }
  var fields: [String: JSON] { if case .object(let v) = self { v } else { [:] } }
  var array: [JSON]? { if case .array(let v) = self { v } else { nil } }

  /// The same shape with nothing in it: one of each list, no words or numbers, and no names that aren't in the code.
  func blank(in code: String) -> JSON {
    switch self {
    case .null: .null
    case .bool: .bool(false)
    case .number: .number(0)
    case .string: .string(inside?.blank(in: code).text ?? "")
    case .array(let v): .array(v.prefix(1).map { $0.blank(in: code) })
    case .object(let v): .object(Dictionary(v.map { (code.contains($0) ? $0 : "…", $1.blank(in: code)) }) { first, _ in first })
    }
  }

  /// Web pages keep what they save as JSON inside a piece of text.
  private var inside: JSON? {
    guard case .string(let v) = self, v.hasPrefix("{") || v.hasPrefix("[") else { return nil }
    return try? JSONDecoder().decode(JSON.self, from: Data(v.utf8))
  }

  /// Every word in it, names included.
  var words: Set<String> {
    switch self {
    case .string(let v): (inside?.words ?? []).union([v])
    case .array(let v): Set(v.flatMap(\.words))
    case .object(let v): Set(v.keys).union(v.values.flatMap(\.words))
    default: []
    }
  }

  var text: String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return (try? String(decoding: encoder.encode(self), as: UTF8.self)) ?? "null"
  }
}

/// One element of a mini app's screen, as plain data. The JavaScript side decides what to show;
/// `NodeView` decides which SwiftUI control shows it.
nonisolated struct Node: Decodable, Equatable, Identifiable, Sendable {
  let id: String
  let kind: String
  var props: [String: JSON]
  var kids: [Node]
  var slots: [String: [Node]]
  let on: [String]

  subscript(_ name: String) -> JSON? { props[name] }
  func string(_ name: String) -> String? { props[name]?.string }
  func number(_ name: String) -> Double? { props[name]?.number }
  func points(_ name: String) -> CGFloat? { number(name).map { CGFloat($0) } }
  func flag(_ name: String) -> Bool { props[name]?.bool ?? false }
  func handles(_ event: String) -> Bool { on.contains(event) }
  /// Every element of a kind in here, wherever it is.
  func all(_ kind: String) -> [Node] { (self.kind == kind ? [self] : []) + (kids + slots.values.joined()).flatMap { $0.all(kind) } }
}

/// What the JavaScript side hands back after anything runs.
nonisolated struct Commit: Decodable, Sendable {
  var tree: Node
  var screens: [String: Node]
  /// The app's data as JSON text, only when it changed.
  var state: String?
  /// One line for the library, such as "5 of 8 glasses".
  var glance: String?
  /// Every notification it wants sent, only when the list changed.
  var reminders: [Reminder]?
  /// What went wrong, if this is the app as it was before that.
  var problem: Slip?

  struct Slip: Decodable, Sendable {
    var message: String, line: Int
    /// True if everything is as it was. False if it broke after a wait, or on its own, and some of it may have gone through.
    var undone: Bool
    var problem: Problem { Problem(message: message, line: line) }
  }
}

/// What an app says without being opened.
nonisolated struct Glance: Decodable, Sendable {
  var line: String
  var reminders: [Reminder]
}

/// What came out of trying every control: what broke, each web page that turned up, and the titles of the screens it opened.
nonisolated struct Rehearsal: Decodable, Sendable {
  struct Page: Decodable, Sendable { var id: String; var name: String }
  var problems: [String]
  var pages: [Page]
  var screens: [String]
}

nonisolated struct Problem: Error, Equatable, Codable, Sendable, LocalizedError {
  var message: String
  var line = 0
  var errorDescription: String? { line > 0 ? "\(message) (line \(line))" : message }
}
