import Foundation

/// An app's code: the script, and the web pages it shows. One file holds both, with each page in its own
/// ```html block after the script, which is also how the agent sends them.
nonisolated struct Source: Equatable, Sendable {
  var script = ""
  var pages: [String: String] = [:]

  init(script: String, pages: [String: String] = [:]) { self.script = script; self.pages = pages }

  init(_ text: String) {
    guard text.contains("```html") else { script = text; return }
    var head: [Substring] = [], open: String?, body: [Substring] = []
    for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
      if let name = open {
        if line.hasPrefix("```") { pages[name] = body.joined(separator: "\n"); open = nil; body = [] } else { body.append(line) }
      } else if let name = Self.page(line) { open = name } else { head.append(line) }
    }
    if let open { pages[open] = body.joined(separator: "\n") }
    script = head.joined(separator: "\n").trimmingCharacters(in: .newlines)
  }

  var text: String { ([script] + blocks).joined(separator: "\n\n") }
  /// The way the agent sees it.
  var fenced: String { (["```js\n\(script)\n```"] + blocks).joined(separator: "\n\n") }
  private var blocks: [String] { pages.sorted { $0.key < $1.key }.map { "```html \($0.key)\n\($0.value)\n```" } }

  /// The page a line like "```html Sky" opens.
  static func page(_ line: some StringProtocol) -> String? {
    guard line.hasPrefix("```html") else { return nil }
    let name = line.dropFirst(7).trimmingCharacters(in: .whitespaces)
    return name.isEmpty ? nil : name
  }
}
