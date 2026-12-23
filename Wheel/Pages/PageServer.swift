import UIKit
import WebKit

/// Answers everything a page loads, from inside the app: the page, the libraries it names, and SF Symbols.
final class PageServer: NSObject, WKURLSchemeHandler {
  private var html = ""
  private var libraries: Set<String> = []
  private var waiting: Set<ObjectIdentifier> = []

  func serve(_ html: String) {
    libraries = Shelf.paths(in: html)
    // All on the first line, so that line numbers in errors match what the agent wrote.
    self.html = "<!doctype html><meta charset=utf-8><meta name=viewport content=\"width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover\"><style>\(Self.style)</style>\(Self.explained(Shelf.local(html)).replacing("shadowrootmode", with: "data-root"))"
  }

  /// WebKit blanks out the errors of a sandboxed page's own scripts, except for scripts from a `data:` address.
  /// So that's where they go, pushed down to the line they were on.
  private static func explained(_ html: String) -> String {
    html.replacing(/(?i)<script(\s[^>]*)?>([\s\S]*?)<\/script>/) { found in
      let kind = String(found.1 ?? ""), code = found.2
      guard !kind.contains(/(?i)\bsrc\s*=/), !kind.contains(/(?i)\btype\s*=/) || kind.contains(/(?i)type\s*=\s*["']?(module|text\/javascript)/), !code.isEmpty else { return String(found.0) }
      let line = html[..<found.range.lowerBound].count(where: \.isNewline) + found.0.prefix { $0 != ">" }.count(where: \.isNewline)
      let script = Data((String(repeating: "\n", count: line) + code).utf8).base64EncodedString()
      // As many line breaks as before, so later lines keep their numbers too.
      return "<script\(kind) src=\"data:text/javascript;charset=utf-8;base64,\(script)\">\(String(repeating: "\n", count: code.count(where: \.isNewline)))</script>"
    }
  }

  /// `sandbox` gives each page an origin of its own. The rest leaves it nothing to load but what's served here.
  private static let policy = "sandbox allow-scripts; default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval' wheel-page: data: blob:; style-src 'unsafe-inline' wheel-page:; " +
    "img-src wheel-page: data: blob:; font-src wheel-page: data:; media-src data: blob:; worker-src blob:; connect-src data: blob:; frame-src 'none'; form-action 'none'; base-uri 'none'"

  /// Makes a page start out like part of an iPhone app. It's in a layer, so anything the page says wins.
  private static let style = """
    @layer wheel{:root{color-scheme:light dark;-webkit-text-size-adjust:100%;font:-apple-system-body;font-family:var(--font);color:var(--text)}\
    *,::before,::after{box-sizing:border-box;-webkit-tap-highlight-color:transparent}\
    body{margin:0;-webkit-user-select:none;user-select:none;-webkit-touch-callout:none;overflow-wrap:break-word;-webkit-font-smoothing:antialiased}\
    input,textarea,[contenteditable]{-webkit-user-select:text;user-select:text}\
    button,input,textarea,select{font:inherit;color:inherit;letter-spacing:inherit}\
    button{background:none;border:0;padding:0;touch-action:manipulation}\
    img,svg,canvas,video{display:block;max-width:100%}\
    sf-symbol{display:inline-block;width:1.25em;height:1.25em;vertical-align:-.25em;background:currentColor}}
    """

  func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
    guard let url = task.request.url else { return }
    let id = ObjectIdentifier(task), parts = url.pathComponents.dropFirst()
    waiting.insert(id)
    func answer(_ data: Data?, _ type: String) {
      guard waiting.remove(id) != nil else { return }
      let headers = ["Content-Type": type, "Content-Security-Policy": Self.policy, "Access-Control-Allow-Origin": "*"]
      task.didReceive(HTTPURLResponse(url: url, statusCode: data == nil ? 404 : 200, httpVersion: "HTTP/1.1", headerFields: headers)!)
      task.didReceive(data ?? Data())
      task.didFinish()
    }
    switch parts.first {
    case nil: answer(Data(html.utf8), "text/html; charset=utf-8")
    case "symbol": answer(Self.symbol(parts.dropFirst().first ?? "", weight: parts.last ?? ""), "image/png")
    case "lib":
      let path = parts.dropFirst().joined(separator: "/")
      guard libraries.contains(path) else { return answer(nil, "text/plain") }
      Task { answer(try? await Shelf.library(path), path.hasSuffix(".css") ? "text/css" : "text/javascript") }
    default: answer(nil, "text/plain")
    }
  }

  func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) { waiting.remove(ObjectIdentifier(task)) }

  private static let weights: [String: UIImage.SymbolWeight] = ["light": .light, "medium": .medium, "semibold": .semibold, "bold": .bold, "heavy": .heavy]
  private static func symbol(_ name: String, weight: String) -> Data? {
    UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 60, weight: weights[weight] ?? .regular))?.withTintColor(.black, renderingMode: .alwaysOriginal).pngData()
  }
}

/// Code libraries for pages, such as three.js. Each is fetched once, while an app is being made, then kept on the
/// phone. Only addresses written out in a page count, so a page can't make one up to carry something away.
nonisolated enum Shelf {
  private static let site = "https://cdnjs.cloudflare.com/"
  private static let root = URL.applicationSupportDirectory.appending(path: "Libraries")
  private static let web = URLSession(configuration: .ephemeral)

  static func paths(in html: String) -> Set<String> {
    Set(html.matches(of: /https:\/\/cdnjs\.cloudflare\.com\/(ajax\/libs\/[A-Za-z0-9_.@+\/-]+)/).map { String($0.1) }.filter { !$0.contains("..") })
  }
  static func local(_ html: String) -> String { html.replacingOccurrences(of: site, with: "wheel-page://app/lib/") }

  @concurrent static func library(_ path: String) async throws -> Data {
    let file = root.appending(path: path)
    if let data = try? Data(contentsOf: file) { return data }
    let (data, response) = try await web.data(from: URL(string: site + path)!)
    guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 5_000_000 else { throw Problem(message: "\(path) isn't there.") }
    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: file, options: .atomic)
    return data
  }
}
