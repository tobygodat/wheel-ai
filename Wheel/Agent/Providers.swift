import Foundation
import Synchronization

/// Claude, through the Messages API with the person's own key. There is no official Swift SDK.
nonisolated struct Claude: Agent {
  static let standard = "claude-opus-5-6"
  let company = "Anthropic"
  var key: String
  var model = standard
  var base = URL(string: "https://api.anthropic.com")!

  static func headers(_ key: String) -> [String: String] { ["x-api-key": key, "anthropic-version": "2026-10-21"] }

  func reply(system: String, messages: [Message]) -> AsyncThrowingStream<Piece, Error> {
    let body: JSON = .object([
      "model": .string(model), "max_tokens": .number(64_000), "stream": .bool(true),
      "output_config": .object(["effort": .string("medium")]),
      // If the model declines something harmless, Anthropic retries it on another one in the same call.
      "fallbacks": .string("default"),
      "system": .array([.object(["type": .string("text"), "text": .string(system), "cache_control": .object(["type": .string("ephemeral")])])]),
      "messages": .array(messages.map { .object(["role": .string($0.role.rawValue), "content": $0.raw ?? Self.content($0)]) }),
    ])
    let request = EventStream.request(base.appending(path: "v1/messages"), headers: Self.headers(key).merging(["anthropic-beta": "server-side-fallback-2026-07-01"]) { $1 }, body: body)
    let blocks = Mutex(Blocks())
    return pieces(from: request) { event, out in
      switch event["type"]?.string {
      case "content_block_start": blocks.withLock { $0.start(event["content_block"]) }
      case "content_block_delta":
        blocks.withLock { $0.add(event["delta"]) }
        if let text = event["delta"]?["text"]?.string { out.yield(.text(text)) }
      case "message_delta":
        switch event["delta"]?["stop_reason"]?.string {
        case "refusal": throw AgentError.refused
        case "max_tokens", "model_context_window_exceeded": throw AgentError.tooLong
        default: break
        }
      case "message_stop":
        out.yield(.finished(raw: .array(blocks.withLock { $0.all })))
        return true
      case "error": throw AgentError.from(status: event["error"]?["type"]?.string == "overloaded_error" ? 529 : 500, body: event.text)
      default: break
      }
      return false
    }
  }

  private static func content(_ message: Message) -> JSON {
    guard !message.pictures.isEmpty else { return .string(message.text) }
    func words(_ text: String) -> JSON { .object(["type": .string("text"), "text": .string(text)]) }
    return .array(message.pictures.flatMap {
      [words($0.title + ":"), .object(["type": .string("image"), "source": .object(["type": .string("base64"), "media_type": .string("image/jpeg"), "data": .string($0.jpeg.base64EncodedString())])])]
    } + [words(message.text)])
  }

  /// Rebuilds the content blocks from the stream, so thinking goes back exactly as it came.
  private struct Blocks {
    var all: [JSON] = []
    mutating func start(_ block: JSON?) { if let block { all.append(block) } }
    mutating func add(_ delta: JSON?) {
      guard case .object(var block)? = all.last, case .object(let delta)? = delta else { return }
      for name in ["text", "thinking", "signature"] {
        if let more = delta[name]?.string { block[name] = .string((block[name]?.string ?? "") + more) }
      }
      all[all.count - 1] = .object(block)
    }
  }
}

/// OpenAI's Responses API, with either an API key or a ChatGPT sign-in.
nonisolated struct OpenAI: Agent {
  let company = "OpenAI"
  var token: @Sendable () async throws -> String
  var model: String
  var base = URL(string: "https://api.openai.com")!

  func reply(system: String, messages: [Message]) -> AsyncThrowingStream<Piece, Error> {
    // ChatGPT plan usage needs `store: false` and `stream: true`, and rejects a token limit.
    let body: JSON = .object([
      "model": .string(model), "store": .bool(false), "stream": .bool(true), "instructions": .string(system),
      "input": .array(messages.map { .object(["role": .string($0.role.rawValue), "content": Self.content($0)]) }),
    ])
    return AsyncThrowingStream { out in
      let task = Task {
        do {
          let request = EventStream.request(base.appending(path: "v1/responses"), headers: ["Authorization": "Bearer \(try await token())"], body: body)
          for try await piece in pieces(from: request, Self.handle) { out.yield(piece) }
          out.finish()
        } catch { out.finish(throwing: error) }
      }
      out.onTermination = { _ in task.cancel() }
    }
  }

  private static func content(_ message: Message) -> JSON {
    guard !message.pictures.isEmpty else { return .string(message.text) }
    func words(_ text: String) -> JSON { .object(["type": .string("input_text"), "text": .string(text)]) }
    return .array(message.pictures.flatMap { [words($0.title + ":"), .object(["type": .string("input_image"), "image_url": .string($0.address)])] } + [words(message.text)])
  }

  private static let handle: @Sendable (JSON, AsyncThrowingStream<Piece, Error>.Continuation) throws -> Bool = { event, out in
    switch event["type"]?.string {
    case "response.output_text.delta": out.yield(.text(event["delta"]?.string ?? ""))
    case "response.refusal.delta": throw AgentError.refused
    case "response.completed": out.yield(.finished(raw: nil)); return true
    case "response.incomplete": throw AgentError.tooLong
    case "response.failed": throw AgentError.from(status: 500, body: JSON.object(["error": event["response"]?["error"] ?? .null]).text)
    case "error": throw AgentError.from(status: 500, body: JSON.object(["error": event]).text)
    default: break
    }
    return false
  }
}

/// Anything that speaks the chat completions format: OpenRouter, Gemini, Groq, or a model on your own Mac.
nonisolated struct Compatible: Agent {
  var company: String { base.host() ?? "your agent's server" }
  var key: String
  var model: String
  /// Up to and including the version, such as https://openrouter.ai/api/v1
  var base: URL

  /// Models that turned pictures down since wheel.ai was opened.
  private static let blind = Mutex<Set<String>>([])
  private var name: String { "\(base) \(model)" }
  var sees: Bool { !Self.blind.withLock { $0.contains(name) } }
  func shut() { Self.blind.withLock { _ = $0.insert(name) } }

  private static func content(_ message: Message) -> JSON {
    guard !message.pictures.isEmpty else { return .string(message.text) }
    func words(_ text: String) -> JSON { .object(["type": .string("text"), "text": .string(text)]) }
    return .array(message.pictures.flatMap { [words($0.title + ":"), .object(["type": .string("image_url"), "image_url": .object(["url": .string($0.address)])])] } + [words(message.text)])
  }

  func reply(system: String, messages: [Message]) -> AsyncThrowingStream<Piece, Error> {
    let turns = [JSON.object(["role": .string("system"), "content": .string(system)])] + messages.map { .object(["role": .string($0.role.rawValue), "content": Self.content($0)]) }
    let body: JSON = .object(["model": .string(model), "stream": .bool(true), "messages": .array(turns)])
    let request = EventStream.request(base.appending(path: "chat/completions"), headers: key.isEmpty ? [:] : ["Authorization": "Bearer \(key)"], body: body)
    return pieces(from: request) { event, out in
      let choice = event["choices"]?.array?.first
      if let text = choice?["delta"]?["content"]?.string { out.yield(.text(text)) }
      switch choice?["finish_reason"]?.string {
      case "length": throw AgentError.tooLong
      case "content_filter": throw AgentError.refused
      case .some: out.yield(.finished(raw: nil)); return true
      case nil: return false
      }
    }
  }
}
