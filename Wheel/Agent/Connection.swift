import Foundation
import Security

/// Which agent the person connected. Secrets stay in the Keychain on this device.
@Observable final class Connection {
  enum Kind: String, Codable, CaseIterable, Identifiable {
    case claude, chatGPT, openAI, other
    var id: Self { self }
    var name: String { switch self { case .claude: "Claude"; case .chatGPT: "ChatGPT"; case .openAI: "OpenAI"; case .other: "Something else" } }
  }

  struct Saved: Codable, Equatable {
    var kind: Kind
    var secret: String
    var model: String
    var base: URL?
    var session: ChatGPT.Session?
  }

  private(set) var saved: Saved?

  init() { saved = Keychain.read("agent").flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } }

  func connect(_ new: Saved) {
    saved = new
    if let data = try? JSONEncoder().encode(new) { Keychain.write("agent", data) }
  }

  func choose(model: String) { if var next = saved { next.model = model; connect(next) } }

  func disconnect() {
    if let session = saved?.session { Task { await ChatGPT.revoke(session) } }
    saved = nil
    Keychain.write("agent", nil)
  }

  var agent: (any Agent)? {
    guard let saved else { return nil }
    switch saved.kind {
    case .claude: return Claude(key: saved.secret, model: saved.model, base: saved.base ?? URL(string: "https://api.anthropic.com")!)
    case .openAI: return OpenAI(token: { saved.secret }, model: saved.model)
    case .chatGPT: return OpenAI(token: { [weak self] in try await self?.freshToken() ?? "" }, model: saved.model)
    case .other: return saved.base.map { Compatible(key: saved.secret, model: saved.model, base: $0) }
    }
  }

  /// Two requests at once must not both spend the same refresh token, so they share one refresh.
  @ObservationIgnored private var refreshing: Task<ChatGPT.Session, Error>?

  func freshToken() async throws -> String {
    guard let session = saved?.session else { throw AgentError.notConnected }
    if session.expires > .now.addingTimeInterval(60) { return session.accessToken }
    let task = refreshing ?? Task { try await ChatGPT.refresh(session) }
    refreshing = task
    defer { refreshing = nil }
    let next = try await task.value
    if var now = saved, now.session != nil { now.session = next; connect(now) }
    return next.accessToken
  }

  /// Asks the provider what this sign-in can use. Doubles as the check that a key works.
  static func models(kind: Kind, secret: String, base: URL?) async throws -> [Model] {
    let url: URL, headers: [String: String]
    switch kind {
    case .claude: (url, headers) = ((base ?? URL(string: "https://api.anthropic.com")!).appending(path: "v1/models"), Claude.headers(secret))
    case .openAI, .chatGPT: (url, headers) = (URL(string: "https://api.openai.com/v1/models")!, ["Authorization": "Bearer \(secret)"])
    case .other:
      guard let base else { throw AgentError.server("Enter the address first.") }
      (url, headers) = (base.appending(path: "models"), secret.isEmpty ? [:] : ["Authorization": "Bearer \(secret)"])
    }
    var request = URLRequest(url: url, timeoutInterval: 20)
    for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
    let (data, response): (Data, URLResponse)
    do { (data, response) = try await URLSession.shared.data(for: request) } catch { throw AgentError.offline }
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard status == 200 else { throw AgentError.from(status: status, body: String(decoding: data, as: UTF8.self)) }
    let json = try JSONDecoder().decode(JSON.self, from: data)
    // ChatGPT sign-ins answer with `models`; every API key answers with `data`.
    if let models = json["models"]?.array {
      return models.filter { $0["visibility"]?.string == "list" }.compactMap { m in m["slug"]?.string.map { Model(id: $0, name: m["display_name"]?.string ?? $0) } }
    }
    let all = (json["data"]?.array ?? []).compactMap { m in m["id"]?.string.map { Model(id: $0, name: m["display_name"]?.string ?? m["name"]?.string ?? $0) } }
    return kind == .openAI ? all.filter { model in model.id.hasPrefix("gpt-") && !["audio", "image", "realtime", "transcribe", "tts", "search"].contains { model.id.contains($0) } }.sorted { $0.id > $1.id } : all
  }

  struct Model: Identifiable, Hashable, Codable, Sendable { var id: String; var name: String }
}

nonisolated enum Keychain {
  private static func query(_ name: String) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.tobygodat.wheel", kSecAttrAccount: name] }

  static func read(_ name: String) -> Data? {
    var result: CFTypeRef?
    SecItemCopyMatching(query(name).merging([kSecReturnData: true]) { $1 } as CFDictionary, &result)
    return result as? Data
  }

  static func write(_ name: String, _ data: Data?) {
    SecItemDelete(query(name) as CFDictionary)
    guard let data else { return }
    SecItemAdd(query(name).merging([kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 } as CFDictionary, nil)
  }
}
