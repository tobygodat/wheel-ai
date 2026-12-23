import UIKit

/// A model the person has connected. One method: read the conversation, stream back text.
nonisolated protocol Agent: Sendable {
  /// Where the conversation goes, for telling the person.
  var company: String { get }
  /// Whether it can be shown pictures. Not every model can.
  var sees: Bool { get }
  /// It turned a message with pictures down, so don't send it any more of them.
  func shut()
  func reply(system: String, messages: [Message]) -> AsyncThrowingStream<Piece, Error>
}
nonisolated extension Agent {
  var sees: Bool { true }
  func shut() {}
}

nonisolated struct Message: Sendable {
  enum Role: String, Sendable { case user, assistant }
  var role: Role
  var text: String
  /// The provider's own record of an assistant turn, sent back word for word when there is one.
  var raw: JSON?
  /// Shown ahead of the text, each under its title.
  var pictures: [Picture] = []
}

/// A picture of a screen, for the agent to look at.
nonisolated struct Picture: Identifiable, Equatable, Codable, Sendable {
  private enum CodingKeys: CodingKey { case title, jpeg }
  let id = UUID()
  var title: String
  var jpeg: Data

  init(title: String, jpeg: Data) { self.title = title; self.jpeg = jpeg }
  init?(title: String, image: UIImage) {
    guard let jpeg = image.jpegData(compressionQuality: 0.85) else { return nil }
    self.init(title: title, jpeg: jpeg)
  }
  var address: String { "data:image/jpeg;base64,\(jpeg.base64EncodedString())" }
}

nonisolated enum Piece: Sendable {
  case text(String)
  case finished(raw: JSON?)
}

nonisolated enum AgentError: LocalizedError, Equatable {
  case notConnected, keyRejected, busy, outOfCredit(String), refused, tooLong, offline, server(String)
  /// The app needs a service that isn't connected: which one, and the agent's reason.
  case needs(String, String)

  var errorDescription: String? {
    switch self {
    case .notConnected: "Connect an agent first."
    case .keyRejected: "Your agent turned down the sign-in. Connect it again."
    case .busy: "Your agent is busy. Try again in a minute."
    case .outOfCredit(let message): message
    case .refused: "Your agent declined to make this."
    case .tooLong: "That came out too long. Try asking for something smaller."
    case .offline: "The connection dropped. Try again."
    case .server(let message), .needs(_, let message): message
    }
  }

  static func from(status: Int, body: String) -> AgentError {
    let json = try? JSONDecoder().decode(JSON.self, from: Data(body.utf8))
    let code = json?["error"]?["code"]?.string ?? json?["error"]?["type"]?.string ?? ""
    let message = json?["error"]?["message"]?.string ?? "The agent answered with error \(status)."
    if code.contains("usage_limit") || code.contains("insufficient_quota") || code.contains("credit") { return .outOfCredit(message) }
    return switch status { case 401, 403: code.contains("not_eligible") ? .outOfCredit(message) : .keyRejected; case 429, 529, 503: .busy; default: .server(message) }
  }
}

/// Server-sent events over URLSession: each `data:` payload, decoded.
nonisolated enum EventStream {
  static func events(_ request: URLRequest) -> AsyncThrowingStream<JSON, Error> {
    AsyncThrowingStream { out in
      let task = Task {
        do {
          let (bytes, response) = try await URLSession.shared.bytes(for: request)
          let status = (response as? HTTPURLResponse)?.statusCode ?? 0
          if status != 200 {
            var body = ""
            for try await line in bytes.lines { body += line; if body.count > 8_000 { break } }
            throw AgentError.from(status: status, body: body)
          }
          for try await line in bytes.lines where line.hasPrefix("data:") {
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }
            if let event = try? JSONDecoder().decode(JSON.self, from: Data(payload.utf8)) { out.yield(event) }
          }
          out.finish()
        } catch let error as URLError { out.finish(throwing: error.code == .cancelled ? CancellationError() : AgentError.offline) }
        catch { out.finish(throwing: error) }
      }
      out.onTermination = { _ in task.cancel() }
    }
  }

  static func request(_ url: URL, headers: [String: String], body: JSON) -> URLRequest {
    var request = URLRequest(url: url, timeoutInterval: 300)
    request.httpMethod = "POST"
    request.httpBody = Data(body.text.utf8)
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
    return request
  }
}

/// Builds a stream by feeding each event to `handle`, which may yield pieces and returns true at the end.
nonisolated func pieces(from request: URLRequest, _ handle: @escaping @Sendable (JSON, AsyncThrowingStream<Piece, Error>.Continuation) throws -> Bool) -> AsyncThrowingStream<Piece, Error> {
  AsyncThrowingStream { out in
    let task = Task {
      do {
        for try await event in EventStream.events(request) where try handle(event, out) { return out.finish() }
        throw AgentError.offline
      } catch { out.finish(throwing: error) }
    }
    out.onTermination = { _ in task.cancel() }
  }
}
