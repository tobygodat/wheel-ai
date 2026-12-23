import Foundation
import Synchronization

/// Loads things from other sites for one app. Cookies last until the app is closed, and no other app has them, so sites
/// can't follow someone from one to the next.
nonisolated final class Outside: Sendable {
  enum Answer { case here(Data, HTTPURLResponse), moved(URLRequest) }

  private let session = URLSession(configuration: .ephemeral)
  deinit { session.finishTasksAndInvalidate() }

  /// The site to ask the person about. Nil for an address that isn't on one. Names without a dot belong to services.
  static func site(_ url: URL) -> String? {
    guard url.scheme?.lowercased() == "https", let host = url.host()?.lowercased(), host.contains("."), !host.contains(where: \.isWhitespace) else { return nil }
    return host
  }

  /// Follows a site around itself. If it points somewhere else, that's the answer, because the person only agreed to this one.
  @concurrent func load(_ request: URLRequest) async throws -> Answer {
    let guide = Guide(site: request.url.flatMap(Self.site))
    let (data, response) = try await session.data(for: request, delegate: guide)
    if var next = guide.next.withLock({ $0 }) {
      // What was meant for one site is no business of another's.
      next.setValue(nil, forHTTPHeaderField: "Authorization")
      return .moved(next)
    }
    guard let response = response as? HTTPURLResponse else { throw Problem(message: "That site didn't answer.") }
    return .here(data, response)
  }

  final class Guide: NSObject, URLSessionTaskDelegate {
    let site: String?, next = Mutex<URLRequest?>(nil)
    init(site: String?) { self.site = site }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
      if let site, request.url.flatMap(Outside.site) == site { return completionHandler(request) }
      next.withLock { $0 = request }
      completionHandler(nil)
    }
  }
}
