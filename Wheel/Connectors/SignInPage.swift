import AuthenticationServices
import Foundation

/// Shows a sign-in page and waits for it to come back to this phone.
enum SignInPage {
  /// `open` gets the address the page should come back to, and returns the page.
  static func visit(from window: ASPresentationAnchor? = nil, open: (_ redirect: String) async throws -> URL) async throws -> URLComponents {
    guard let window = window ?? UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { throw CancellationError() }
    let server = LocalServer()
    defer { server.stop() }
    let (callbacks, arrived) = AsyncStream.makeStream(of: URLComponents.self)
    try await server.start { request in
      guard request.path == "/auth/callback" else { return nil }
      arrived.yield(request)
      return .init(body: Data("<meta name=viewport content='width=device-width'><p style='font:17px -apple-system;padding:24px'>Signed in. You can go back to wheel.ai.".utf8))
    }
    let page = try await open("http://127.0.0.1:\(server.port)/auth/callback")
    let anchor = Anchor(window: window)
    // The sheet never sees its callback scheme; the local server gets the answer and closes it.
    let browser = ASWebAuthenticationSession(url: page, callbackURLScheme: "wheel") { _, _ in arrived.finish() }
    browser.presentationContextProvider = anchor
    guard browser.start() else { throw Problem(message: "Couldn't open the sign-in page.") }
    defer { browser.cancel() }
    var waiting = callbacks.makeAsyncIterator()
    guard let callback = await waiting.next() else { throw CancellationError() }
    return callback
  }

  private final class Anchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    let window: ASPresentationAnchor
    init(window: ASPresentationAnchor) { self.window = window }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { window }
  }
}

nonisolated extension URLComponents {
  var fields: [String: String] { Dictionary(queryItems?.map { ($0.name, $0.value ?? "") } ?? []) { first, _ in first } }
}

nonisolated enum Web {
  /// Keeps no cookies or cache. Tests put their own in its place.
  @TaskLocal static var session = URLSession(configuration: .ephemeral)
}

nonisolated enum WebForm {
  static func encode(_ fields: [String: String]) -> String {
    let safe = CharacterSet.alphanumerics.intersection(CharacterSet(charactersIn: Unicode.Scalar(0)...Unicode.Scalar(127))).union(CharacterSet(charactersIn: "-._~"))
    return fields.sorted { $0.key < $1.key }.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: safe) ?? "")" }.joined(separator: "&")
  }
  static func random() -> String { Data((0..<32).map { _ in UInt8.random(in: 0...255) }).base64URL }
}
