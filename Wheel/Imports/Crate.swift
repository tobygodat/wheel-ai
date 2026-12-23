import Foundation
import UniformTypeIdentifiers

/// Files somebody handed over, by where they were in the folder or zip they came in.
nonisolated struct Crate: Sendable {
  /// What it was called, such as "tally.zip".
  var name: String
  var files: [String: Data]

  /// iOS has no name for some kinds of code, and would gray those files out. So it's anything, and what's no use says so.
  static let kinds: [UTType] = [.data, .folder]

  /// An address where Claude shows something somebody made.
  static func isLink(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).wholeMatch(of: /(?i)https?:\/\/([\w-]+\.)*(claude\.ai|claude\.site|claude\.com|claudeusercontent\.com)\/\S*/) != nil }

  /// One page, one zip, one folder, or several files that belong together.
  @concurrent static func read(_ places: [URL]) async throws -> Crate { try open(places) }
  static func open(_ places: [URL]) throws -> Crate {
    var files: [String: Data] = [:], total = 0
    func read(_ url: URL) throws -> Data {
      total += (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
      guard total < 120_000_000 else { throw Problem(message: "That's too large to bring in.") }
      return try Data(contentsOf: url)
    }
    for place in places {
      let isOpen = place.startAccessingSecurityScopedResource()
      defer {
        if isOpen { place.stopAccessingSecurityScopedResource() }
        // iOS leaves a copy of whatever is opened with wheel.ai here, and nobody else clears it out.
        if place.deletingLastPathComponent().lastPathComponent == "Inbox" { try? FileManager.default.removeItem(at: place) }
      }
      var isFolder: ObjCBool = false
      guard FileManager.default.fileExists(atPath: place.path, isDirectory: &isFolder) else { throw Problem(message: "\(place.lastPathComponent) isn't there any more.") }
      if isFolder.boolValue {
        let start = place.resolvingSymlinksInPath().path + "/"
        for case let url as URL in FileManager.default.enumerator(at: place, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles) ?? .init() where (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
          let path = url.resolvingSymlinksInPath().path
          if path.hasPrefix(start), !skips(String(path.dropFirst(start.count))) { files[String(path.dropFirst(start.count))] = try read(url) }
        }
      } else {
        let data = try read(place)
        if data.starts(with: [0x50, 0x4b, 3, 4]) { files.merge(try Unzip.files(in: data)) { $1 } } else { files[place.lastPathComponent] = data }
      }
    }
    return Crate(name: places.first?.lastPathComponent ?? "", files: files).tidied()
  }

  /// Code somebody copied: a whole page, or a React component.
  init?(pasted text: String) {
    let text = Self.unfenced(text)
    if Self.isPage(text) { self.init(name: "", files: ["index.html": Data(text.utf8)]) }
    else if Self.isComponent(text) { self.init(name: "", files: [text.contains(/\binterface\s+\w+\s*\{|:\s*(string|number|boolean)\b|\buse\w+<|React\.FC/) ? "App.tsx" : "App.jsx": Data(text.utf8)]) }
    else { return nil }
  }
  init(name: String, files: [String: Data]) { self.name = name; self.files = files }

  private static func unfenced(_ text: String) -> String {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard text.hasPrefix("```"), let first = text.firstIndex(of: "\n"), text.hasSuffix("```") else { return text }
    return String(text[text.index(after: first)...].dropLast(3))
  }
  private static func isPage(_ text: String) -> Bool {
    let start = text.prefix(600).lowercased()
    return start.hasPrefix("<!doctype html") || start.hasPrefix("<html") || start.hasPrefix("<") && text.contains(/(?i)<\/(script|style|body|html)>/)
  }
  private static func isComponent(_ text: String) -> Bool { text.contains(/(?m)^\s*export\s+default\b/) && text.contains(/<[A-Za-z][\w.]*[\s\/>]/) }

  // MARK: Sorting out

  private static func skips(_ path: String) -> Bool {
    let parts = path.split(separator: "/")
    return parts.contains { ["__MACOSX", "node_modules"].contains($0) || $0.hasPrefix(".") } || path.hasSuffix(".map") || !Source.isName(path)
  }

  /// Without what isn't part of the app, and without the folder it all sits in.
  private func tidied() -> Crate {
    var files = files.filter { !Self.skips($0.key) }
    // A project somebody already built has the finished app in a folder of its own.
    for folder in ["dist/", "build/", "out/"] {
      guard let page = files.keys.filter({ $0 == folder + "index.html" || $0.hasSuffix("/" + folder + "index.html") }).min(by: { $0.count < $1.count }) else { continue }
      let start = page.dropLast("index.html".count)
      files = files.filter { $0.key.hasPrefix(start) }
      break
    }
    while let first = files.keys.first?.split(separator: "/", omittingEmptySubsequences: false).first, files.keys.allSatisfy({ $0.hasPrefix(first + "/") }) {
      files = Dictionary(uniqueKeysWithValues: files.map { (String($0.key.dropFirst(first.count + 1)), $0.value) })
    }
    return Crate(name: name, files: files)
  }

  // MARK: Packing

  /// The page to open first. Nil if there isn't one.
  private var home: String? {
    let pages = files.keys.filter { ["html", "htm"].contains(($0 as NSString).pathExtension.lowercased()) }
    func depth(_ path: String) -> Int { path.count { $0 == "/" } }
    return pages.sorted { a, b in
      let (x, y) = (a.lowercased().hasSuffix("index.html") ? 0 : 1, b.lowercased().hasSuffix("index.html") ? 0 : 1)
      return (x, depth(a), -files[a]!.count) < (y, depth(b), -files[b]!.count)
    }.first
  }

  /// The app's code, with everything too long or too strange to read put in the cellar.
  func packed() throws -> (source: Source, home: String) {
    guard !files.isEmpty else { throw Problem(message: "There's nothing in there.") }
    var source = Source(script: "")
    for (path, data) in files where !Self.leftOut(path) {
      let ending = (path as NSString).pathExtension, type = Code.type(ending)
      let isText = type.hasPrefix("text/") || type == "application/json" || type == "image/svg+xml"
      guard isText, let text = String(data: data, encoding: .utf8), type == "text/html" || data.count < 300_000 else { source.assets[path] = try Cellar.keep(data); continue }
      source.files[path] = try Cellar.lift(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
    }
    let home: String
    if let page = self.home, source.files[page] != nil { home = page } else { home = try ReactKit.page(for: &source) }
    try ReactKit.finish(&source, home: home, package: files["package.json"])
    source.pages[home] = source.files.removeValue(forKey: home)
    return (source, home)
  }

  /// What a project needs for being built, and nobody needs for using it.
  private static func leftOut(_ path: String) -> Bool {
    let name = (path as NSString).lastPathComponent.lowercased()
    return ["package.json", "package-lock.json", "yarn.lock", "pnpm-lock.yaml", "bun.lockb", "license", "license.txt", "components.json"].contains(name) || name.hasSuffix(".md") || name.hasSuffix(".d.ts")
      || name.contains(/^(tsconfig|jsconfig).*\.json$/) || name.contains(/\.(config|test|spec)\.[cm]?[jt]sx?$/)
  }

  // MARK: Naming

  static func title(_ source: Source, home: String, file: String) -> String {
    let page = source.pages[home] ?? ""
    var name = page.firstMatch(of: /(?i)<title[^>]*>([^<]+)<\/title>/).map { Self.plain(String($0.1)) } ?? ""
    if name.isEmpty || name == "Vite + React" || name == "React App" {
      // The component's own name is as good as a title: MortgageCalculator.
      let component = (source.files["App.jsx"] ?? source.files["App.tsx"] ?? "").firstMatch(of: /export\s+default\s+(?:function\s+)?([A-Z]\w+)/).map { String($0.1) }
      name = component.flatMap { $0 == "App" ? nil : spaced($0) } ?? ""
    }
    if name.isEmpty {
      let words = spaced((file as NSString).deletingPathExtension).replacing(/[-_]+/, with: " ").trimmingCharacters(in: .whitespaces)
      name = ["", "index", "app", "source", "download", "artifact"].contains(words.lowercased()) ? "" : words.prefix(1).uppercased() + words.dropFirst()
    }
    // "Tally — a counter" is Tally.
    let short = name.split(separator: /\s+[—–|·•-]\s+|:\s+/).first.map(String.init) ?? name
    return String((short.count >= 2 ? short : name).prefix(40)).trimmingCharacters(in: .whitespaces)
  }
  /// SavingsPlanner is Savings Planner.
  private static func spaced(_ name: String) -> String { name.replacing(/([a-z])([A-Z])/) { "\($0.1) \($0.2)" } }
  private static func plain(_ text: String) -> String {
    let names = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&mdash;": "—", "&ndash;": "–", "&middot;": "·", "&nbsp;": " "]
    return names.reduce(text) { $0.replacingOccurrences(of: $1.key, with: $1.value) }.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// An icon that fits what it's called or, failing that, what it's made of.
  static func symbol(_ name: String, _ source: Source) -> String {
    let page = Site.code(in: source).map { String(decoding: $0.prefix(200_000), as: UTF8.self) }.joined(separator: " "), about = page.firstMatch(of: /(?i)<meta[^>]*description[^>]*content="([^"]*)"/).map { String($0.1) } ?? ""
    let words = Set((name + " " + about).lowercased().split { !$0.isLetter }.map(String.init))
    for (symbol, kin) in symbols where kin.contains(where: { word in words.contains(word) || words.contains(word + "s") }) { return symbol }
    return page.contains("requestAnimationFrame") && page.contains("<canvas") || page.contains("WebGLRenderer") ? "gamecontroller" : "safari"
  }
  private static let symbols: [(String, [String])] = [
    ("gamecontroller", ["game", "arcade", "play", "puzzle", "score", "level", "player"]), ("checklist", ["todo", "task", "checklist", "habit"]), ("dollarsign.circle", ["budget", "money", "expense", "bill", "finance", "invoice", "mortgage", "salary", "tax"]),
    ("fork.knife", ["recipe", "food", "meal", "restaurant", "cook", "cooking", "dinner"]), ("figure.run", ["workout", "fitness", "gym", "exercise", "lift", "run", "running"]), ("newspaper", ["news", "feed", "article", "digest"]),
    ("timer", ["timer", "pomodoro", "focus", "minute", "stopwatch", "countdown"]), ("calendar", ["calendar", "schedule", "planner", "event"]), ("cloud.sun", ["weather", "forecast", "climate"]), ("music.note", ["music", "song", "piano", "synth", "drum", "chord", "beat"]),
    ("book", ["book", "reading", "library", "story", "dictionary"]), ("graduationcap", ["learn", "course", "quiz", "study", "flashcard", "exam", "lesson"]), ("chart.bar", ["chart", "dashboard", "stats", "analytics", "report", "data"]), ("map", ["map", "travel", "trip", "place", "route"]),
    ("person.3", ["family", "people", "team", "contact"]), ("paintbrush", ["draw", "drawing", "paint", "design", "sketch", "color", "palette"]), ("camera", ["photo", "picture", "camera", "gallery"]), ("heart", ["health", "sleep", "mood", "medicine", "love"]),
    ("plus.forwardslash.minus", ["calculator", "calculate", "math", "convert", "converter", "unit"]), ("note.text", ["note", "journal", "diary", "write", "writing", "markdown"]), ("bubble.left.and.bubble.right", ["chat", "talk", "message", "conversation"]),
    ("globe.americas", ["globe", "world", "earth", "country", "language", "translate"]), ("leaf", ["plant", "garden", "cell", "nature", "evolution", "biology"]), ("cart", ["shop", "shopping", "store", "grocery", "cart"]), ("house", ["home", "house", "room"]), ("moon.stars", ["space", "planet", "star", "galaxy", "moon", "night"]),
  ]
}
