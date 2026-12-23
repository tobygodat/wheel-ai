import Foundation

/// Code libraries, fonts and styles that pages use, such as three.js. Each is fetched once, while an app is being made
/// or brought in, then kept on the phone. Only addresses written out in the code count, and whatever those files load
/// themselves, so a page can't make one up to carry something away.
nonisolated enum Shelf {
  struct Item: Sendable { var data: Data, type: String, needs: [String] }

  /// Sites that do nothing but hand out published code and fonts.
  static let sites: Set<String> = ["cdnjs.cloudflare.com", "cdn.jsdelivr.net", "unpkg.com", "esm.sh", "esm.run", "cdn.skypack.dev", "cdn.tailwindcss.com", "code.jquery.com",
                                   "cdn.plot.ly", "d3js.org", "fonts.googleapis.com", "fonts.gstatic.com", "use.fontawesome.com", "stackpath.bootstrapcdn.com", "maxcdn.bootstrapcdn.com"]
  private static let root = URL.applicationSupportDirectory.appending(path: "Libraries")
  private static let web = URLSession(configuration: .ephemeral)
  private struct Label: Codable { var type: String, needs: [String] }

  static func item(_ address: String) async throws -> Item {
    if let kept = kept(address) { return kept }
    guard let url = URL(string: address) else { throw Problem(message: "\(address) isn't an address.") }
    var request = URLRequest(url: url, timeoutInterval: 25)
    // Some of these sites send different files to different browsers. This is the one that will run them.
    request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
    var (data, response) = try await web.data(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 16_000_000 else { throw Problem(message: "\(address) isn't there.") }
    let type = kind(of: url, response.mimeType), end = response.url ?? url
    var needs: [String] = []
    if type == "text/javascript" || type == "text/css" {
      let bytes = [UInt8](data), names = Set(type == "text/css" ? Code.urls(in: bytes) : Code.imports(in: bytes))
      needs = names.compactMap { name in
        guard name.hasPrefix(".") || name.hasPrefix("/") || name.contains("://") || type == "text/css" else { return nil }
        return URL(string: name, relativeTo: end)?.absoluteString
      }.filter { $0.hasPrefix("https://") }
      // Sent on to another address, so what sits beside the file is beside that one.
      if end != url, var text = String(data: data, encoding: .utf8) {
        for name in names where name.hasPrefix(".") || name.hasPrefix("/") {
          guard let full = URL(string: name, relativeTo: end)?.absoluteString else { continue }
          for quote in ["\"", "'"] { text = text.replacingOccurrences(of: quote + name + quote, with: quote + full + quote) }
        }
        data = Data(text.utf8)
      }
    }
    let item = Item(data: data, type: type, needs: needs), file = file(address)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try? item.data.write(to: file, options: .atomic)
    try? JSONEncoder().encode(Label(type: type, needs: needs)).write(to: file.appendingPathExtension("json"), options: .atomic)
    return item
  }

  static func kept(_ address: String) -> Item? {
    let file = file(address)
    if let data = try? Data(contentsOf: file), let label = try? JSONDecoder().decode(Label.self, from: Data(contentsOf: file.appendingPathExtension("json"))) {
      return Item(data: data, type: label.type, needs: label.needs)
    }
    // Where build 2 kept them.
    guard let url = URL(string: address), url.host() == "cdnjs.cloudflare.com", !url.path().contains(".."), let data = try? Data(contentsOf: root.appending(path: url.path())) else { return nil }
    return Item(data: data, type: kind(of: url, nil), needs: [])
  }

  private static func file(_ address: String) -> URL { root.appending(path: Cellar.hash(Data(name(address).utf8))) }
  /// One spelling for each address, however it was written.
  static func name(_ address: String) -> String {
    let bare = address.prefix { $0 != "#" }
    return bare.removingPercentEncoding ?? String(bare)
  }

  private static func kind(of url: URL, _ said: String?) -> String {
    switch said ?? "" {
    case let type where type.contains("javascript"): return "text/javascript"
    case "", "text/plain", "application/octet-stream": return Code.type(url.pathExtension)
    case let type: return type
    }
  }

  /// The addresses on these sites written out in some code.
  static func addresses(in code: [UInt8]) -> Set<String> { found(in: code) { host, _ in sites.contains(host) } }
  /// Pictures, fonts and sounds written out in some code that are on any other site.
  static func pictures(in code: [UInt8]) -> Set<String> {
    found(in: code) { host, address in
      let type = Code.type(URL(string: address)?.pathExtension ?? "")
      return !sites.contains(host) && host.contains { $0.isLetter } && host.contains(".") && ["image/", "font/", "audio/"].contains { type.hasPrefix($0) }
    }
  }
  private static func found(in code: [UInt8], _ wanted: (String, String) -> Bool) -> Set<String> {
    var all = Set<String>()
    each(in: code) { _, _, host, address in if !address.contains("${"), !address.hasSuffix("/"), wanted(host, address) { all.insert(address) } }
    return all
  }

  /// The same code, loading those from this phone, and any pictures that are here too.
  static func local(_ code: [UInt8], pictures: Set<String> = []) -> [UInt8] {
    var out: [UInt8] = [], from = 0
    each(in: code) { start, at, host, address in
      guard sites.contains(host) || pictures.contains(address) else { return }
      out += code[from..<start] + scheme
      from = at
    }
    return from == 0 ? code : out + code[from...]
  }
  private static let scheme = Array("wheel-page://".utf8), slashes = Array("//".utf8), secure = Array("https:".utf8), plain = Array("http:".utf8)

  /// Every web address: where it starts, where its host starts, that host, and the whole of it. One in the middle of a sentence is only words.
  private static func each(in code: [UInt8], _ use: (Int, Int, String, String) -> Void) {
    var i = 0
    while let at = Bytes.find(slashes, in: code, from: i) {
      i = at + 2
      var start = at
      if Bytes.has(secure, in: code, at: at - 6) { start = at - 6 } else if Bytes.has(plain, in: code, at: at - 5) { start = at - 5 }
      guard start > 0, [34, 39, 96, 40, 61].contains(code[start - 1]) else { continue }
      var end = i
      while end < code.count, Bytes.isName(code[end]) { end += 1 }
      guard end < code.count, code[end] == 47, end > i, end - i < 80 else { continue }
      let host = String(decoding: code[i..<end], as: UTF8.self)
      while end < code.count, !Bytes.isSpace(code[end]), ![34, 39, 96, 40, 41, 60, 62, 92].contains(code[end]) { end += 1 }
      use(start, i, host, name("https://" + String(decoding: code[i..<end], as: UTF8.self).replacingOccurrences(of: "&amp;", with: "&")))
      i = end
    }
  }
}

/// Reading code without running it.
nonisolated enum Code {
  private static let from = Array("from".utf8), load = Array("import".utf8), url = Array("url(".utf8), rule = Array("@import".utf8)

  /// What a script loads by name: `import x from "y"`, `export … from "y"`, `import "y"` and `import("y")`.
  static func imports(in code: [UInt8]) -> [String] {
    var names: [String] = []
    for word in [from, load] {
      var i = 0
      while let at = Bytes.find(word, in: code, from: i) {
        i = at + word.count
        guard at == 0 || !Bytes.isName(code[at - 1]) else { continue }
        while i < code.count, Bytes.isSpace(code[i]) || (word == load && code[i] == 40) { i += 1 }
        if let name = quoted(code, i) { names.append(name) }
      }
    }
    return names
  }

  /// What a stylesheet loads.
  static func urls(in code: [UInt8]) -> [String] {
    var names: [String] = []
    for word in [url, rule] {
      var i = 0
      while let at = Bytes.find(word, in: code, from: i) {
        i = at + word.count
        while i < code.count, Bytes.isSpace(code[i]) { i += 1 }
        if let name = quoted(code, i) { names.append(name) } else if word == url {
          let start = i
          while i < code.count, code[i] != 41 { i += 1 }
          names.append(String(decoding: code[start..<i], as: UTF8.self).trimmingCharacters(in: .whitespaces))
        }
      }
    }
    return names.filter { !$0.hasPrefix("data:") && !$0.hasPrefix("#") }
  }

  private static func quoted(_ code: [UInt8], _ start: Int) -> String? {
    guard start < code.count, code[start] == 34 || code[start] == 39 else { return nil }
    var end = start + 1
    while end < code.count, end - start < 600, code[end] != code[start], code[end] != 10 { end += 1 }
    return end < code.count && code[end] == code[start] && end > start + 1 ? String(decoding: code[(start + 1)..<end], as: UTF8.self) : nil
  }

  static func type(_ ending: String) -> String {
    switch ending.lowercased() {
    case "js", "mjs", "cjs", "jsx", "ts", "tsx": "text/javascript"
    case "css": "text/css"
    case "html", "htm": "text/html"
    case "json", "map", "webmanifest": "application/json"
    case "svg": "image/svg+xml"
    case "png": "image/png"
    case "jpg", "jpeg": "image/jpeg"
    case "gif": "image/gif"
    case "webp": "image/webp"
    case "avif": "image/avif"
    case "ico": "image/x-icon"
    case "woff2": "font/woff2"
    case "woff": "font/woff"
    case "ttf": "font/ttf"
    case "otf": "font/otf"
    case "mp3": "audio/mpeg"
    case "m4a", "aac": "audio/mp4"
    case "wav": "audio/wav"
    case "ogg", "oga": "audio/ogg"
    case "mp4", "m4v": "video/mp4"
    case "mov": "video/quicktime"
    case "webm": "video/webm"
    case "wasm": "application/wasm"
    case "txt", "md", "csv", "xml", "glsl", "vert", "frag": "text/plain"
    default: "application/octet-stream"
    }
  }
}
