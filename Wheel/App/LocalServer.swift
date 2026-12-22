import Foundation
import Network

/// Answers a browser on this phone, and only this phone, for as long as one flow needs it.
final class LocalServer {
  struct Response { var type = "text/html; charset=utf-8"; var body: Data }

  private var listener: NWListener?
  private(set) var port: UInt16 = 0

  func start(_ answer: @escaping @MainActor @Sendable (URLComponents) -> Response?) async throws {
    let settings = NWParameters.tcp
    settings.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
    let listener = try NWListener(using: settings)
    self.listener = listener
    listener.newConnectionHandler = { connection in
      connection.start(queue: .main)
      connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, _ in
        MainActor.assumeIsolated {
          let line = String(decoding: data ?? Data(), as: UTF8.self).prefix { $0 != "\r\n" && $0 != "\n" }.split(separator: " ")
          let response = line.count > 1 && line[0] == "GET" ? URLComponents(string: String(line[1])).flatMap(answer) : nil
          let body = response?.body ?? Data()
          let head = "HTTP/1.1 \(response == nil ? "404 Not Found" : "200 OK")\r\nContent-Type: \(response?.type ?? "text/plain")\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
          connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
        }
      }
    }
    port = try await withCheckedThrowingContinuation { ready in
      listener.stateUpdateHandler = { state in
        switch state {
        case .ready: listener.stateUpdateHandler = nil; ready.resume(returning: listener.port?.rawValue ?? 0)
        case .failed(let error): listener.stateUpdateHandler = nil; ready.resume(throwing: error)
        default: break
        }
      }
      listener.start(queue: .main)
    }
  }

  func stop() { listener?.cancel(); listener = nil }
}
