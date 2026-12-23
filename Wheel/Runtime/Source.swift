import Foundation

/// An app's code: the script, and the web pages it shows. One file holds it all, with each page in its own
/// ```html block after the script, which is also how the agent sends them. An app that was brought in has the
/// rest of its files too: text in ```file blocks, and everything else named in one ```assets block.
nonisolated struct Source: Equatable, Sendable {
  var script = ""
  var pages: [String: String] = [:]
  var files: [String: String] = [:]
  var assets: [String: Asset] = [:]

  /// A picture, a font, or anything too long to read. Its contents are in the `Cellar`.
  struct Asset: Equatable, Sendable { var hash: String, bytes: Int }

  init(script: String, pages: [String: String] = [:], files: [String: String] = [:], assets: [String: Asset] = [:]) {
    self.script = script; self.pages = pages; self.files = files; self.assets = assets
  }

  init(_ text: String) {
    guard text.contains("```html") else { script = text; return }
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
    var head: [Substring] = [], next = 0
    for block in Block.all(in: lines) {
      let body = lines[(block.start + 1)..<(block.end ?? lines.count)]
      guard put(block.label, { body.joined(separator: "\n") }) else { continue }
      head += lines[next..<block.start]
      next = min((block.end ?? lines.count) + 1, lines.count)
    }
    script = (head + lines[next...]).joined(separator: "\n").trimmingCharacters(in: .newlines)
  }

  /// Takes in one block. False if it isn't a page or a file.
  mutating func put(_ label: String, _ body: () -> String) -> Bool {
    if let page = Self.name(label, after: "html") { pages[page] = body() }
    else if let file = Self.name(label, after: "file") { files[file] = body(); assets[file] = nil }
    else if label == "assets" { assets.merge(Self.assets(body())) { $1 } } else { return false }
    return true
  }

  /// A page or a file, whichever has that name. Something new goes where its ending says.
  subscript(name: String) -> String? {
    get { pages[name] ?? files[name] }
    set {
      if pages[name] != nil || files[name] == nil && name.contains(/(?i)\.html?$/) { pages[name] = newValue } else { files[name] = newValue }
      assets[name] = nil
    }
  }

  var text: String { ([script] + pages.sorted { $0.key < $1.key }.map { Self.fence("html \($0.key)", $0.value) } + rest).joined(separator: "\n\n") }
  /// The way the agent sees it.
  var fenced: String { (["```js\n\(script)\n```"] + pages.sorted { $0.key < $1.key }.map { Self.fence("html \($0.key)", $0.value) } + rest).joined(separator: "\n\n") }
  private var rest: [String] {
    files.sorted { $0.key < $1.key }.map { Self.fence("file \($0.key)", $0.value) }
      + (assets.isEmpty ? [] : [Self.fence("assets", assets.sorted { $0.key < $1.key }.map { "\($0.value.hash) \($0.value.bytes) \($0.key)" }.joined(separator: "\n"))])
  }

  private static func assets(_ body: String) -> [String: Asset] {
    Dictionary(body.split(separator: "\n").compactMap { line in
      let parts = line.split(separator: " ", maxSplits: 2).map(String.init)
      return parts.count == 3 ? (parts[2], Asset(hash: parts[0], bytes: Int(parts[1]) ?? 0)) : nil
    }) { $1 }
  }

  /// Closed by more backticks than any line inside starts with.
  private static func fence(_ label: String, _ body: String) -> String {
    var ticks = "```"
    if body.contains("```") { for line in body.split(separator: "\n") where line.hasPrefix(ticks) { ticks = String(repeating: "`", count: line.prefix { $0 == "`" }.count + 1) } }
    return "\(ticks)\(label)\n\(body)\n\(ticks)"
  }

  private static func name(_ label: String, after kind: String) -> String? {
    guard label.hasPrefix(kind) else { return nil }
    let name = label.dropFirst(kind.count).trimmingCharacters(in: .whitespaces)
    return name.isEmpty ? nil : name
  }
  /// False for a name that couldn't be on the line that opens a block, or would come back as another. macOS makes one: "Icon\r".
  static func isName(_ name: String) -> Bool {
    !name.isEmpty && !name.unicodeScalars.contains { CharacterSet.controlCharacters.union(.newlines).contains($0) } && name.trimmingCharacters(in: .whitespacesAndNewlines) == name
  }
  /// The page or file a block is for.
  static func file(_ label: String) -> String? { name(label, after: "html") ?? name(label, after: "file") }
  /// The page a line like "```html Sky" opens.
  static func page(_ line: some StringProtocol) -> String? { line.hasPrefix("```") ? name(String(line.drop { $0 == "`" }), after: "html") : nil }

  /// A block between two lines of backticks. `end` is nil if it never closes.
  struct Block {
    var label: String, start: Int, end: Int? = nil

    static func all(in lines: [some StringProtocol]) -> [Block] {
      var all: [Block] = [], ticks = ""
      for (i, line) in lines.enumerated() where line.hasPrefix("```") {
        if let open = all.last, open.end == nil {
          if line.hasPrefix(ticks) { all[all.count - 1].end = i }
        } else {
          ticks = String(line.prefix { $0 == "`" })
          all.append(Block(label: line.dropFirst(ticks.count).trimmingCharacters(in: .whitespaces), start: i))
        }
      }
      return all
    }
  }
}

// MARK: Apps that were brought in

nonisolated extension Source {
  /// True if it shows a whole web page somebody else wrote.
  var isWeb: Bool { script.contains(/\bweb:\s*true/) }

  /// True for text with one of the marks `brief` leaves. Whoever wrote it copied what they were shown, not the code.
  static func isShortened(_ text: String) -> Bool { text.contains(/…\((this line goes on for \d+ characters|\d+ lines left out)\)/) }

  /// The same for the agent, without what nobody could read: lines that go on for pages, and the middle of files
  /// that would crowd out everything else.
  func brief(within limit: Int = 200_000) -> String {
    var short = self
    var texts = pages.map { (true, $0.key, Self.shorten($0.value)) } + files.map { (false, $0.key, Self.shorten($0.value)) }
    texts.sort { $0.2.utf8.count < $1.2.utf8.count }
    var left = limit
    for (i, (isPage, name, text)) in texts.enumerated() {
      let share = left / (texts.count - i), cut = text.utf8.count > share ? Self.middle(out: text, to: share) : text
      left -= cut.utf8.count
      if isPage { short.pages[name] = cut } else { short.files[name] = cut }
    }
    return short.fenced
  }

  private static func shorten(_ text: String) -> String {
    text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
      line.utf8.count < 2_000 ? line : line.prefix(160) + " …(this line goes on for \(line.utf8.count) characters)"
    }.joined(separator: "\n")
  }

  private static func middle(out text: String, to size: Int) -> String {
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
    var head: [Substring] = [], tail: [Substring] = [], used = 0
    for i in 0..<(lines.count / 2) {
      let last = lines[lines.count - 1 - i]
      used += lines[i].utf8.count + last.utf8.count + 2
      if used > size { break }
      head.append(lines[i]); tail.append(last)
    }
    return (head + ["…(\(lines.count - head.count * 2) lines left out)"] + tail.reversed()).joined(separator: "\n")
  }
}
