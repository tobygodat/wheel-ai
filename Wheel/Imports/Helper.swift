import UIKit

/// Does for a page that was brought in what a browser or Claude would have done, once the person agrees.
final class Helper: PageHelper {
  private weak var app: MiniApp?
  private var asked: [Date] = [], shown: [Date] = []

  init(_ app: MiniApp) { self.app = app }

  func answer(_ name: String, _ input: JSON, tapped: Bool, more: @escaping (String) -> Void) async throws -> JSON {
    switch name {
    case "fetch": return try await load(input)
    case "agent": return .string(try await think(input, more))
    case "save":
      guard tapped else { throw Refusal(code: "declined", message: "Files can only be saved right after a tap.") }
      try await share(input)
      return .null
    default: throw Refusal(code: "invalid_request", message: "There's no \(name) here.")
    }
  }

  // MARK: The web

  private func load(_ input: JSON) async throws -> JSON {
    guard let url = URL(string: input["url"]?.string ?? "") else { throw Refusal(code: "blocked", message: "That isn't an address.") }
    var request = URLRequest(url: url, timeoutInterval: 60)
    request.httpMethod = input["method"]?.string
    for (name, value) in input["headers"]?.fields ?? [:] where !["host", "cookie", "origin", "referer", "user-agent", "content-length"].contains(name.lowercased()) { request.setValue(value.string, forHTTPHeaderField: name) }
    request.httpBody = input["body"]?.string.flatMap { Data(base64Encoded: $0) }
    let (data, response) = try await load(request, hops: 0)
    guard data.count < 20_000_000 else { throw Problem(message: "That download is too large.") }
    let headers = response.allHeaderFields.compactMap { name, value in (name as? String).flatMap { ["set-cookie", "content-encoding", "content-length"].contains($0.lowercased()) ? nil : ($0, JSON.string("\(value)")) } }
    return .object(["status": .number(Double(response.statusCode)), "url": .string(response.url?.absoluteString ?? ""), "headers": .object(Dictionary(headers) { $1 }), "body": .string(data.base64EncodedString())])
  }

  /// Each site it's sent on to is asked about like the first.
  private func load(_ request: URLRequest, hops: Int) async throws -> (Data, HTTPURLResponse) {
    guard let app, hops < 5, let site = request.url.flatMap(Outside.site) else { throw Refusal(code: "blocked", message: "Only https addresses work.") }
    guard await app.permit(site, "Connect to \(site)?", "This app wants to load data from \(site). It can send things there too.\(app.warning)") else { throw Refusal(code: "not_granted", message: "You didn't allow this.") }
    switch try await app.web.load(request) {
    case .here(let data, let response): return (data, response)
    case .moved(let next): return try await load(next, hops: hops + 1)
    }
  }

  // MARK: The agent

  private static let system = """
    You're answering from inside a small app on someone's iPhone. The message below was put together by the app's code. Do what it asks and reply in the form it asks for, \
    with nothing before or after it, because the app may read your reply itself. If it doesn't say, answer in a few plain sentences.
    """

  private func think(_ input: JSON, _ more: (String) -> Void) async throws -> String {
    guard let app, let agent = try app.agent() else { throw Refusal(code: "sampling_disabled", message: "No agent is connected to wheel.ai.") }
    guard (input["turns"]?.array ?? []).reduce(0, { $0 + ($1["content"]?.string?.utf8.count ?? 0) }) <= 1_000_000 else { throw Refusal(code: "prompt_too_large", message: "That's too much text for one question.") }
    guard await app.permit(AppRecord.agent, "Let this app ask your agent?", "What it asks goes to \(agent.company), and counts toward your plan or key.\(app.warning)") else { throw Refusal(code: "not_granted", message: "You didn't allow this.") }
    // Each one costs the person something, and a page can have a bug.
    asked = asked.filter { $0 > .now.addingTimeInterval(-300) }
    guard asked.count < 30 else { throw Refusal(code: "rate_limited", message: "That's a lot of questions. Try again in a few minutes.") }
    asked.append(.now)
    var messages: [Message] = []
    for turn in input["turns"]?.array ?? [] {
      let role: Message.Role = turn["role"]?.string == "assistant" ? .assistant : .user, text = turn["content"]?.string ?? ""
      if messages.last?.role == role { messages[messages.count - 1].text += "\n\n" + text } else { messages.append(Message(role: role, text: text)) }
    }
    var text = "", last = ContinuousClock.now
    do {
      for try await case .text(let part) in agent.reply(system: Self.system, messages: messages) {
        text += part
        if last.duration(to: .now) > .milliseconds(120) { more(text); last = .now }
      }
      try Task.checkCancellation()
      return text
    } catch let error as AgentError {
      let code = switch error { case .busy, .outOfCredit: "rate_limited"; case .refused: "refused"; case .notConnected, .keyRejected: "session_expired"; default: "upstream_error" }
      throw Refusal(code: code, message: error.localizedDescription)
    }
  }

  // MARK: The person

  private func share(_ input: JSON) async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var items: [Any] = []
    if let text = input["text"]?.string, !text.isEmpty { items.append(text) }
    for file in input["files"]?.array ?? [] {
      guard let data = file["data"]?.string.flatMap({ Data(base64Encoded: $0) }) else { continue }
      let name = (file["name"]?.string ?? "File").replacing("/", with: "-"), url = folder.appending(path: name)
      try data.write(to: url)
      items.append(url)
    }
    guard !items.isEmpty, await Overlay.share(items) else { throw Refusal(code: "declined", message: "It wasn't saved.") }
  }

  func dialog(_ message: String, kind: PageDialog, start: String?) async -> String? {
    // A page that never stops asking would lock the person in.
    shown = shown.filter { $0 > .now.addingTimeInterval(-6) }
    guard shown.count < 4 else { return nil }
    shown.append(.now)
    return await Overlay.dialog(message, kind: kind, start: start)
  }

  func copy(_ text: String) { UIPasteboard.general.string = text }
  func misses(_ name: String) { app?.note("It asked for Claude's \"\(name)\" feature, which wheel.ai doesn't have.") }
}
