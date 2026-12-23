import UIKit
import WebKit

/// Answers everything a page loads, from inside the app: the page and its files, the libraries they name, and SF Symbols.
final class PageServer: NSObject, WKURLSchemeHandler {
  var site = Site(html: "")
  private var waiting: Set<ObjectIdentifier> = []

  /// WebKit blanks out the errors of a sandboxed page's own scripts, except for scripts from a `data:` address.
  /// So that's where they go, pushed down to the line they were on.
  nonisolated static func explained(_ html: String) -> String {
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
  /// A page that was brought in can also open alerts and read its own files.
  private static func policy(isWeb: Bool) -> String {
    "sandbox allow-scripts allow-forms\(isWeb ? " allow-modals" : ""); default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval' wheel-page: data: blob:; style-src 'unsafe-inline' wheel-page: data: blob:; " +
      "img-src wheel-page: data: blob:; font-src wheel-page: data:; media-src wheel-page: data: blob:; worker-src blob:; connect-src \(isWeb ? "wheel-page: " : "")data: blob:; frame-src 'none'; form-action 'none'; base-uri 'none'"
  }

  /// Makes a page start out like part of an iPhone app. It's in a layer, so anything the page says wins.
  nonisolated static let style = """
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
    let id = ObjectIdentifier(task), site = site, range = task.request.value(forHTTPHeaderField: "Range")
    waiting.insert(id)
    Task {
      var answer = await site.answer(url)
      let parts = url.pathComponents.dropFirst()
      if answer.status == 404, url.host() == "app", parts.first == "symbol", let picture = Self.symbol(parts.dropFirst().first ?? "", weight: parts.last ?? "") { answer = .init(data: picture, type: "image/png") }
      guard waiting.remove(id) != nil else { return }
      let isText = answer.type.hasPrefix("text/") || answer.type == "application/json"
      var headers = ["Content-Type": answer.type + (isText ? "; charset=utf-8" : ""), "Content-Security-Policy": Self.policy(isWeb: site.isWeb), "Access-Control-Allow-Origin": "*", "Accept-Ranges": "bytes"]
      // Sound and video ask for a piece at a time.
      if let part = range.flatMap({ Self.part($0, of: answer.data.count) }), answer.status == 200 {
        headers["Content-Range"] = "bytes \(part.lowerBound)-\(part.upperBound - 1)/\(answer.data.count)"
        answer.data = Data(answer.data[part]); answer.status = 206
      }
      headers["Content-Length"] = "\(answer.data.count)"
      task.didReceive(HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: headers)!)
      task.didReceive(answer.data)
      task.didFinish()
    }
  }

  func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) { waiting.remove(ObjectIdentifier(task)) }

  private static func part(_ range: String, of size: Int) -> Range<Int>? {
    guard let found = range.wholeMatch(of: /bytes=(\d+)-(\d*)/), let start = Int(found.1), start < size else { return nil }
    return start..<min((Int(found.2) ?? size - 1) + 1, size)
  }

  private static let weights: [String: UIImage.SymbolWeight] = ["light": .light, "medium": .medium, "semibold": .semibold, "bold": .bold, "heavy": .heavy]
  private static func symbol(_ name: String, weight: String) -> Data? {
    UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 60, weight: weights[weight] ?? .regular))?.withTintColor(.black, renderingMode: .alwaysOriginal).pngData()
  }
}
