import Foundation

/// Everything one page can load: itself, the other files its app came with, and the libraries they name.
actor Site {
  struct Answer: Sendable { var data: Data, type: String, status = 200 }

  /// The page it opens on. For an app that was brought in, that's a path such as "index.html".
  nonisolated let home: String
  nonisolated let isWeb: Bool
  private let source: Source
  /// The addresses the code may load from other sites. What a library loads itself is added as it's handed over.
  private var allowed: Set<String>?
  private var pictures: Set<String> = []
  private var ready: [String: Answer] = [:]
  private var covers = false

  init(home: String, source: Source, isWeb: Bool) { self.home = home; self.source = source; self.isWeb = isWeb }
  /// One page an agent wrote, on its own.
  init(html: String) { self.init(home: "", source: Source(script: "", pages: ["": html]), isWeb: false) }

  /// True if it looks after the edges of the screen itself. Nothing it shows may be under the clock otherwise.
  func reachesEdges() -> Bool { _ = file(home); return covers }

  /// Whether a link leads to another of its own pages.
  nonisolated func hasPage(_ url: URL) -> Bool {
    guard isWeb, url.scheme == "wheel-page", url.host() == "app" else { return false }
    let path = Self.path(url)
    return path == home || path.isEmpty || find(path).map { Code.type(($0 as NSString).pathExtension) == "text/html" } == true
  }

  func answer(_ url: URL) async -> Answer {
    let path = Self.path(url)
    guard url.host() == "app" else { return await library(url) }
    if let own = isWeb ? file(path, url.query()) : path.isEmpty ? page() : nil { return own }
    return Self.missing
  }
  private static let missing = Answer(data: Data(), type: "text/plain", status: 404)
  private nonisolated static func path(_ url: URL) -> String { String(url.path(percentEncoded: false).drop { $0 == "/" }) }

  // MARK: Libraries

  private func library(_ url: URL) async -> Answer {
    let address = Shelf.name("https" + url.absoluteString.dropFirst(url.scheme?.count ?? 0))
    guard names().contains(address) else { return Self.missing }
    // Anything on another site was fetched when the app was brought in, if it's here at all.
    let item = Shelf.sites.contains(url.host() ?? "") ? try? await Shelf.item(address) : Shelf.kept(address)
    guard let item else { return Self.missing }
    allowed?.formUnion(item.needs.map(Shelf.name))
    let isCode = item.type == "text/css" || item.type == "text/javascript"
    return Answer(data: isCode ? Data(Shelf.local([UInt8](item.data))) : item.data, type: item.type)
  }

  private func names() -> Set<String> {
    if let allowed { return allowed }
    var all = Set<String>()
    if isWeb {
      let bytes = Self.code(in: source)
      pictures = bytes.reduce(into: Set<String>()) { $0.formUnion(Shelf.pictures(in: $1)) }.filter { Shelf.kept($0) != nil }
      all = Self.libraries(in: source).union(pictures)
    } else { all = Shelf.addresses(in: Array((source.pages[home] ?? "").utf8)).filter { $0.hasPrefix("https://cdnjs.cloudflare.com/ajax/libs/") && !$0.contains("..") } }
    allowed = all
    return all
  }

  static func code(in source: Source) -> [[UInt8]] {
    let bundled = source.assets.filter { ["text/javascript", "text/css"].contains(Code.type(($0.key as NSString).pathExtension)) }
    return (Array(source.pages.values) + source.files.values).map { Array($0.utf8) } + bundled.values.compactMap { Cellar.data($0.hash).map { [UInt8]($0) } }
  }

  /// Every library its files name, in full or by a short name that an import map spells out.
  static func libraries(in source: Source) -> Set<String> {
    let code = code(in: source), map = importMap(source)
    var all = code.reduce(into: Set<String>()) { $0.formUnion(Shelf.addresses(in: $1)) }
    guard !map.isEmpty else { return all }
    for name in Set(code.flatMap(Code.imports)) {
      guard let key = map.keys.filter({ $0 == name || $0.hasSuffix("/") && name.hasPrefix($0) }).max(by: { $0.count < $1.count }), let start = map[key] else { continue }
      let address = start + name.dropFirst(key.count)
      if let host = URL(string: address)?.host(), Shelf.sites.contains(host) { all.insert(Shelf.name(address)) }
    }
    return all
  }

  static func importMap(_ source: Source) -> [String: String] {
    var map: [String: String] = [:]
    for page in source.pages.values where page.contains("importmap") {
      for found in page.matches(of: /(?i)<script[^>]*importmap[^>]*>([\s\S]*?)<\/script>/) {
        guard case .object(let names) = (try? JSONDecoder().decode(JSON.self, from: Data(found.1.utf8)))?["imports"] else { continue }
        map.merge(names.compactMapValues(\.string)) { $1 }
      }
    }
    return map
  }

  // MARK: Its own files

  /// The file an address means, the way web servers and build tools fill in what's left out.
  private nonisolated func find(_ path: String) -> String? {
    let folder = (home as NSString).deletingLastPathComponent
    for start in Set([path, folder.isEmpty ? path : folder + "/" + path]).sorted(by: { $0.count < $1.count }) {
      let start = start.hasSuffix("/") ? String(start.dropLast()) : start
      let inside = start.isEmpty ? "" : start + "/"
      for name in [start] + [".html", ".js", ".mjs", ".jsx", ".tsx", ".ts"].map({ start + $0 }) + ["html", "js", "jsx", "tsx", "ts"].map({ inside + "index." + $0 })
        where source.pages[name] != nil || source.files[name] != nil || source.assets[name] != nil { return name }
    }
    return nil
  }

  private func file(_ path: String, _ query: String? = nil) -> Answer? {
    // Anything else after a question mark is only there to get around a browser's cache.
    let query = ["asset", "style"].contains(query) ? query : nil
    if query == nil, let done = ready[path] { return done }
    let path = path.isEmpty ? home : path
    guard let name = find(path) else { return nil }
    let type = Code.type((name as NSString).pathExtension), key = path + (query.map { "?" + $0 } ?? "")
    if let done = ready[key] { return done }
    _ = names()
    let raw = source.pages[name] ?? source.files[name], bytes = raw.map { Data(Cellar.whole($0).utf8) } ?? source.assets[name].flatMap { Cellar.data($0.hash) }
    guard let bytes else { return nil }
    let answer: Answer
    if query == "asset" {
      answer = Answer(data: Data("export default new URL(\(JSON.string("/" + name).text), import.meta.url).href;".utf8), type: "text/javascript")
    } else if query == "style" {
      let css = JSON.string(String(decoding: Shelf.local([UInt8](bytes), pictures: pictures), as: UTF8.self)).text
      // Tailwind works out its own rules in the page, but only from styles marked as its own.
      answer = Answer(data: Data("const s = document.createElement('style'); s.textContent = \(css); if (/@tailwind|@apply|@import\\s+.tailwindcss/.test(s.textContent)) { s.type = 'text/tailwindcss'; s.textContent = s.textContent.replace(/@import\\s+.tailwindcss.;?/, '@tailwind base; @tailwind components; @tailwind utilities;'); } document.head.append(s); export default {};".utf8), type: "text/javascript")
    } else {
      switch type {
      case "text/html": answer = Answer(data: Data(html([UInt8](bytes), at: name)), type: type)
      case "text/javascript" where ["jsx", "tsx", "ts"].contains((name as NSString).pathExtension):
        answer = Answer(data: Data(Shelf.local(Array(Compiler.run(String(decoding: bytes, as: UTF8.self), name: name).utf8), pictures: pictures)), type: type)
      case "text/javascript", "text/css", "application/json": answer = Answer(data: Data(Shelf.local([UInt8](bytes), pictures: pictures)), type: type)
      default: answer = Answer(data: bytes, type: type)
      }
      if type == "text/javascript", !path.isEmpty, name.contains("/index."), !name.hasPrefix(path + "."), !path.hasSuffix("/"), path != name {
        // The folder was asked for. What the file loads is beside it, not beside the folder.
        let text = String(decoding: bytes, as: UTF8.self), from = JSON.string("/" + name).text
        ready[key] = Answer(data: Data("export * from \(from);\(text.contains("export default") ? " export { default } from \(from);" : "")".utf8), type: type)
        return ready[key]
      }
    }
    ready[key] = answer
    return answer
  }

  /// A page an agent wrote, dressed to look like part of an iPhone app.
  private func page() -> Answer {
    if let done = ready[""] { return done }
    let html = String(decoding: Shelf.local(Array((source.pages[home] ?? "").utf8)), as: UTF8.self)
    // All on the first line, so that line numbers in errors match what the agent wrote.
    let all = "<!doctype html><meta charset=utf-8><meta name=viewport content=\"width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover\"><style>\(PageServer.style)</style>\(PageServer.explained(html).replacing("shadowrootmode", with: "data-root"))"
    let answer = Answer(data: Data(all.utf8), type: "text/html")
    ready[""] = answer
    return answer
  }

  /// Somebody else's page, as they wrote it but for what it takes to run here: its libraries come from this phone, and each
  /// script written inside it becomes a file of its own, because WebKit won't say what went wrong in one that isn't.
  private func html(_ original: [UInt8], at name: String) -> [UInt8] {
    let page = Shelf.local(original, pictures: pictures), folder = (name as NSString).deletingLastPathComponent
    var out: [UInt8] = [], from = 0, i = 0, scripts = 0, lines = 0, counted = 0, top = 0, hasView = false, hasType = false
    func end(of start: Int) -> Int {
      var i = start, quote: UInt8 = 0
      while i < page.count {
        if quote != 0 { if page[i] == quote { quote = 0 } } else if page[i] == 34 || page[i] == 39 { quote = page[i] } else if page[i] == 62 { return i + 1 }
        i += 1
      }
      return page.count
    }
    while let start = page[i...].firstIndex(of: 60) {
      if Bytes.has(Self.comment, in: page, at: start) { i = (Bytes.find(Self.commentEnd, in: page, from: start) ?? page.count - 3) + 3; continue }
      if Bytes.has(Self.doctype, in: page, at: start) {
        i = end(of: start); hasType = true
        out += page[from..<i]; from = i; top = out.count
        continue
      }
      guard let kind = Self.tags.first(where: { Bytes.has($0.bytes, in: page, at: start) && start + $0.bytes.count < page.count && !Bytes.isName(page[start + $0.bytes.count]) }) else { i = start + 1; continue }
      let close = end(of: start)
      i = close
      var tag = String(decoding: page[start..<close], as: UTF8.self)
      func drop(_ name: String) { tag = tag.replacing(try! Regex("(?i)\\s\(name)(\\s*=\\s*(\"[^\"]*\"|'[^']*'|[^\\s>]+))?(?=[\\s/>])"), with: "") }
      func value(_ name: String) -> String? {
        guard let found = tag.firstMatch(of: try! Regex("(?i)\\s\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))", as: (Substring, Substring?, Substring?, Substring?).self)) else { return nil }
        return String(found.1 ?? found.2 ?? found.3 ?? "")
      }
      func replace() { out += page[from..<start] + Array(tag.utf8); from = close }
      switch kind.name {
      case "script":
        let finish = Bytes.find(Self.scriptEnd, in: page, from: close) ?? page.count
        i = finish
        let type = value("type")?.lowercased() ?? ""
        if value("src") != nil {
          drop("integrity"); drop("crossorigin")
          tag.insert(contentsOf: " crossorigin", at: tag.index(tag.startIndex, offsetBy: 7))
          replace()
        } else if ["", "module", "text/javascript", "application/javascript"].contains(type), finish > close {
          lines += page[counted..<close].count { $0 == 10 }; counted = close
          let path = (folder.isEmpty ? "" : folder + "/") + "~inline-\(scripts).js"
          scripts += 1
          // Pushed down to the line it was on.
          ready[path] = Answer(data: Data([UInt8](repeating: 10, count: lines) + page[close..<finish]), type: "text/javascript")
          if type != "module" { drop("async"); drop("defer") }
          tag.insert(contentsOf: " crossorigin src=\"/\(path)\"", at: tag.index(tag.startIndex, offsetBy: 7))
          replace()
          from = finish
        }
      case "style", "textarea", "title": i = Bytes.find(Array("</\(kind.name)".utf8), in: page, from: close) ?? page.count
      case "img" where value("src")?.hasPrefix("data:") == false && value("crossorigin") == nil:
        // A picture can only be drawn on a canvas and read back if it says so here.
        tag.insert(contentsOf: " crossorigin", at: tag.index(tag.startIndex, offsetBy: 4))
        replace()
      case "link" where value("integrity") != nil: drop("integrity"); replace()
      case "template" where value("shadowrootmode") != nil:
        // A link can't be hidden inside something here. See `page.js`.
        drop("shadowrootmode")
        tag.insert(contentsOf: " shadowrootmode=open", at: tag.index(tag.startIndex, offsetBy: 9))
        replace()
      case "meta":
        if value("http-equiv")?.lowercased() == "content-security-policy" { tag = ""; replace() }
        else if value("name")?.lowercased() == "viewport", let view = value("content") {
          hasView = true
          covers = covers || view.replacing(" ", with: "").contains("viewport-fit=cover")
          // iOS zooms in on small fields otherwise, and stays there.
          if !view.contains("maximum-scale") { tag = "<meta name=\"viewport\" content=\"\(view), maximum-scale=1\">"; replace() }
        }
      default: break
      }
    }
    out += page[from...]
    let start = (hasType ? "" : "<!doctype html>") + (hasView ? "" : "<meta name=viewport content=\"width=device-width,initial-scale=1,maximum-scale=1\">")
      + "<style>@layer wheel{html{-webkit-text-size-adjust:100%}*{-webkit-tap-highlight-color:transparent}}</style>"
    out.insert(contentsOf: Array(start.utf8), at: top)
    return out
  }
  private static let tags = ["script", "style", "textarea", "title", "img", "link", "meta", "template"].map { (name: $0, bytes: Array("<\($0)".utf8)) }
  private static let comment = Array("<!--".utf8), commentEnd = Array("-->".utf8), doctype = Array("<!doctype".utf8), scriptEnd = Array("</script".utf8)
}
