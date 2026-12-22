import Foundation

/// A service the person has connected, such as Linear, and what it lets apps do.
nonisolated struct Connector: Codable, Identifiable, Hashable, Sendable {
  /// What code calls it: `tool("linear", …)`.
  var id: String
  var name: String
  var url: URL
  var tools: [Tool] = []
  var checked = Date.now
  /// An older server that wants a handshake before anything else.
  var old = false
  var signedOut = false
  /// Whether the agent may see real results while it makes an app.
  var agentCanLook = false

  /// Services that let an app sign itself up, so connecting is one tap. Any other server can be added by address.
  static let known: [Known] = [
    ("Airtable", "https://mcp.airtable.com/mcp"), ("Atlassian", "https://mcp.atlassian.com/v1/mcp"), ("Canva", "https://mcp.canva.com/mcp"),
    ("ClickUp", "https://mcp.clickup.com/mcp"), ("Evernote", "https://mcp.evernote.com/mcp"), ("Granola", "https://mcp.granola.ai/mcp"),
    ("Linear", "https://mcp.linear.app/mcp"), ("Notion", "https://mcp.notion.com/mcp"), ("Raindrop", "https://api.raindrop.io/rest/v2/ai/mcp"),
    ("Readwise", "https://mcp2.readwise.io/mcp"), ("Supermemory", "https://mcp.supermemory.ai/mcp"), ("Todoist", "https://ai.todoist.net/mcp"),
    ("Zapier", "https://mcp.zapier.com/api/v1/connect"),
  ].map { Known(name: $0, url: URL(string: $1)!) }

  struct Known: Identifiable, Hashable, Sendable {
    var name: String, url: URL
    var id: String { Connector.id(for: name) }
  }

  static func id(for name: String) -> String {
    let words = name.lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
    return words.isEmpty ? "service" : words.joined(separator: "-")
  }
}

nonisolated struct Tool: Codable, Hashable, Sendable {
  var name: String
  var title: String
  var about: String
  var input: JSON
  var output: JSON?
  /// True only when the service says the tool changes nothing. Anything else counts as a change.
  var reads: Bool
  /// The service didn't say either way.
  var unlabelled: Bool?

  /// Nil for a tool that can't be called safely, as the spec asks.
  init?(_ json: JSON) {
    guard let name = json["name"]?.string else { return nil }
    self.name = name
    title = json["title"]?.string ?? json["annotations"]?["title"]?.string ?? name.replacing("_", with: " ").replacing("-", with: " ").capitalizedFirst
    about = json["description"]?.string ?? ""
    input = json["inputSchema"] ?? .object([:])
    output = json["outputSchema"]
    reads = json["annotations"]?["readOnlyHint"]?.bool ?? false
    unlabelled = json["annotations"]?["readOnlyHint"] == nil
    let marked = input.text.components(separatedBy: "\"x-mcp-header\":").count - 1
    let usable = Self.mirrors(in: input).filter { $0.header.wholeMatch(of: /[!#$%&'*+.^_`|~0-9A-Za-z-]+/) != nil && ["string", "integer", "boolean"].contains($0.type) }
    guard usable.count == marked, Set(usable.map { $0.header.lowercased() }).count == marked else { return nil }
  }

  /// Some servers want certain arguments repeated as headers.
  func headers(for arguments: JSON) -> [String: String] {
    var found: [String: String] = [:]
    for mirror in Self.mirrors(in: input) {
      if let value = mirror.path.reduce(arguments as JSON?, { $0?[$1] }), let text = value.string { found["Mcp-Param-\(mirror.header)"] = Self.header(text) }
    }
    return found
  }

  /// Anything that isn't plain printable ASCII travels as Base64.
  static func header(_ text: String) -> String {
    let plain = text.utf8.allSatisfy { (0x20...0x7E).contains($0) } && text.trimmingCharacters(in: .whitespaces) == text && !(text.hasPrefix("=?base64?") && text.hasSuffix("?="))
    return plain ? text : "=?base64?\(Data(text.utf8).base64EncodedString())?="
  }

  private static func mirrors(in schema: JSON, path: [String] = []) -> [(header: String, path: [String], type: String)] {
    guard case .object(let fields)? = schema["properties"] else { return [] }
    return fields.sorted { $0.key < $1.key }.flatMap { name, field in
      let here = field["x-mcp-header"]?.string.map { [(header: $0, path: path + [name], type: field["type"]?.string ?? "")] } ?? []
      return here + mirrors(in: field, path: path + [name])
    }
  }

  /// What's wrong with a call, judged by the tool's own description of its arguments.
  func complaint(about arguments: JSON) -> String? {
    guard case .object(let given) = arguments else { return "\(name) takes an object of arguments." }
    let missing = (input["required"]?.array ?? []).compactMap(\.string).filter { given[$0] == nil || given[$0] == .null }
    if !missing.isEmpty { return "\(name) needs \(missing.joined(separator: ", "))." }
    if case .object(let fields)? = input["properties"], input["additionalProperties"]?.bool != true {
      let extra = given.keys.filter { fields[$0] == nil }.sorted()
      if !extra.isEmpty { return "\(name) has no argument called \(extra.joined(separator: ", ")). It takes \(fields.keys.sorted().joined(separator: ", "))." }
    }
    return nil
  }
}

// MARK: What the agent is told

nonisolated extension Connector {
  /// The end of the agent's instructions: what's connected, what each tool takes, and what else could be connected.
  static func brief(_ connected: [Connector]) -> String {
    let others = known.filter { one in !connected.contains { $0.id == one.id } }.map(\.id).joined(separator: ", ")
    let rest = "# Not connected, but available\n\n\(others)"
    // Long descriptions help until there are hundreds of them.
    for room in [400, 120, 40] {
      let text = connected.map { $0.brief(room) }.joined(separator: "\n\n")
      if text.count < 60_000 || room == 40 { return connected.isEmpty ? "# Connected now\n\nNothing yet.\n\n\(rest)" : "# Connected now\n\n\(text)\n\n\(rest)" }
    }
    return rest
  }

  private func brief(_ room: Int) -> String {
    "## \"\(id)\" is \(name)\n\n" + tools.map { tool in
      var text = "- `\(tool.name)` \(tool.reads ? "reads" : "changes"). \(tool.about.oneLine(room))"
      if case .object(let fields)? = tool.input["properties"] {
        let required = Set((tool.input["required"]?.array ?? []).compactMap(\.string))
        for (name, field) in fields.sorted(by: { (required.contains($0.key) ? 0 : 1, $0.key) < (required.contains($1.key) ? 0 : 1, $1.key) }) {
          let about = field["description"]?.string?.oneLine(room / 2) ?? ""
          text += "\n  - \(name)\(required.contains(name) ? "" : "?"): \(Self.type(field))\(about.isEmpty ? "" : ", \(about)")"
        }
      }
      if let output = tool.output { text += "\n  - returns \(Self.type(output))" }
      return text
    }.joined(separator: "\n")
  }

  /// A JSON Schema written the way a programmer would jot it down: `{ id: string, due?: string }`.
  static func type(_ schema: JSON, depth: Int = 0) -> String {
    if let options = schema["enum"]?.array { return options.prefix(16).map(\.text).joined(separator: " | ") }
    if let options = (schema["anyOf"] ?? schema["oneOf"])?.array {
      return options.map { type($0, depth: depth) }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: " | ")
    }
    if let kinds = schema["type"]?.array { return kinds.compactMap(\.string).joined(separator: " | ") }
    switch schema["type"]?.string {
    case "integer": return "number"
    case "array": return schema["items"].map { let item = type($0, depth: depth); return item.contains(" ") && !item.hasPrefix("{") ? "(\(item))[]" : "\(item)[]" } ?? "any[]"
    case "object":
      guard depth < 4, case .object(let fields)? = schema["properties"], !fields.isEmpty else { return "object" }
      let required = Set((schema["required"]?.array ?? []).compactMap(\.string))
      return "{ " + fields.sorted { $0.key < $1.key }.map { "\($0)\(required.contains($0) ? "" : "?"): \(type($1, depth: depth + 1))" }.joined(separator: ", ") + " }"
    case let kind?: return kind
    case nil: return "any"
    }
  }
}

nonisolated extension JSON {
  /// Enough of a result to see its shape: the first few of every list, and the start of every long text.
  var sample: JSON {
    switch self {
    case .array(let all): .array(all.prefix(3).map(\.sample) + (all.count > 3 ? [.string("… \(all.count - 3) more")] : []))
    case .object(let fields): .object(fields.mapValues(\.sample))
    case .string(let text) where text.count > 300: .string(text.prefix(300) + "…")
    default: self
    }
  }
}

private nonisolated extension String {
  var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
  func oneLine(_ limit: Int) -> String {
    let line = split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return line.count > limit ? line.prefix(limit) + "…" : line
  }
}
