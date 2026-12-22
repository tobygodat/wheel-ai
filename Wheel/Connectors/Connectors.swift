import Foundation
import OSLog

/// The services the person has connected. Mini apps and the agent go through here and never see a sign-in.
@Observable final class Connectors {
  private(set) var all: [Connector]

  @ObservationIgnored private var clients: [String: MCP] = [:]
  @ObservationIgnored private var renewing: [String: Task<OAuth.Session, Error>] = [:]
  @ObservationIgnored private var connecting: [String: Task<Void, Error>] = [:]
  /// What a service said when it last wanted a sign-in, including any extra access it needs.
  @ObservationIgnored private var challenges: [String: String] = [:]
  @ObservationIgnored private let file: URL
  @ObservationIgnored private let web = Web.session
  private let log = Logger(subsystem: "com.tobygodat.wheel", category: "connectors")

  init(file: URL = URL.applicationSupportDirectory.appending(path: "connectors.json")) {
    self.file = file
    all = (try? JSONDecoder().decode([Connector].self, from: Data(contentsOf: file))) ?? []
  }

  subscript(id: String) -> Connector? { all.first { $0.id == id } }

  /// What to call a service in a sentence, connected or not.
  func name(_ id: String) -> String? { self[id]?.name ?? Connector.known.first { $0.id == id }?.name }

  // MARK: Connecting

  /// Connects a service on the built-in list, or signs in again to one that was connected before.
  func connect(_ id: String) async throws {
    if let known = self[id] { try await connect(known.name, known.url, id: id) }
    else if let known = Connector.known.first(where: { $0.id == id }) { try await connect(known.name, known.url, id: id) }
    else { throw Problem(message: "There's no service called \(id).") }
  }

  func connect(_ name: String, _ url: URL, id: String? = nil, token: String? = nil) async throws {
    guard OAuth.safe(url) else { throw Problem(message: "Use an address that starts with https://.") }
    var id = id ?? all.first { $0.url == url }?.id ?? Connector.id(for: name)
    if let taken = self[id], taken.url != url { id += "-\(all.count + 1)" }
    // Several requests can all find out at once that a sign-in is needed. One page is enough.
    let task = connecting[id] ?? Task { try await add(id, name, url, token) }
    connecting[id] = task
    defer { connecting[id] = nil }
    try await task.value
  }

  private func add(_ id: String, _ name: String, _ url: URL, _ token: String?) async throws {
    let before = saved(id)
    var session = token.map { OAuth.Session(access: $0) }
    // A service can list its tools to anyone and still want a sign-in to use them, so signing in again always means the page.
    if self[id]?.signedOut == true, token == nil { session = try await OAuth.signIn(to: url, name: name, challenge: challenges[id], keeping: before?.scope) }
    for _ in 0..<2 {
      let access = session?.access, client = MCP(url: url, web: web) { access }
      do {
        let tools = try await client.tools()
        guard !tools.isEmpty else { throw Problem(message: "\(name) doesn't offer anything apps can use.") }
        Keychain.write("connector.\(id)", try session.map { try JSONEncoder().encode($0) })
        clients[id] = nil
        challenges[id] = nil
        put(Connector(id: id, name: name, url: url, tools: tools, old: await client.old ?? false, agentCanLook: self[id]?.agentCanLook ?? false))
        return
      } catch MCP.Failure.signIn(let challenge) {
        guard session == nil else { throw Problem(message: "\(name) turned down that sign-in.") }
        session = try await OAuth.signIn(to: url, name: name, challenge: challenge, keeping: before?.scope)
      } catch MCP.Failure.answered(let problem) { throw problem }
    }
  }

  func disconnect(_ id: String) {
    if let session = saved(id) { Task { await OAuth.end(session) } }
    Keychain.write("connector.\(id)", nil)
    clients[id] = nil
    all.removeAll { $0.id == id }
    save()
  }

  func allowLooking(_ yes: Bool, at id: String) { if var one = self[id] { one.agentCanLook = yes; put(one) } }

  // MARK: Using

  func call(_ id: String, _ tool: Tool, _ arguments: JSON) async throws -> String {
    guard let connector = self[id] else { throw MCP.Failure.signIn(nil) }
    let client = client(connector)
    do {
      do { return try await client.call(tool, arguments) }
      catch MCP.Failure.signIn where saved(id)?.refresh != nil {
        // The token can be withdrawn before it runs out. One fresh one settles it. Nothing ran, so trying again is safe.
        _ = try await renew(id)
        return try await client.call(tool, arguments)
      }
    } catch MCP.Failure.answered(let problem) { throw problem } catch MCP.Failure.signIn(let challenge) {
      challenges[id] = challenge
      if var now = self[id] { now.signedOut = true; put(now) }
      throw MCP.Failure.signIn(challenge)
    }
  }

  /// Runs a tool so the agent can see what it returns. The person decides once per service whether that's all right.
  func look(_ connector: Connector, _ tool: Tool, _ arguments: JSON, for company: String) async throws -> String {
    if self[connector.id]?.agentCanLook != true {
      let yes = await Overlay.confirm("Let your agent look at your \(connector.name)?", "It reads a few items so it knows what they look like. They're sent to \(company) along with your request.", action: "Allow")
      guard yes else { throw Problem(message: "The person said no.") }
      allowLooking(true, at: connector.id)
    }
    return try await call(connector.id, tool, arguments)
  }

  /// Services add and change tools. Checks each one at most once a day, before the agent reads the list.
  func refresh() async {
    for connector in all where !connector.signedOut && connector.checked < .now.addingTimeInterval(-86_400) {
      let fresh = MCP(url: connector.url, web: web, token: tokens(for: connector.id))
      guard let tools = try? await fresh.tools(), !tools.isEmpty, var now = self[connector.id] else { continue }
      now.tools = tools; now.checked = .now; now.old = await fresh.old ?? false
      clients[now.id] = nil
      put(now)
    }
  }

  private func client(_ connector: Connector) -> MCP {
    if let client = clients[connector.id] { return client }
    let client = MCP(url: connector.url, old: connector.old, web: web, token: tokens(for: connector.id))
    clients[connector.id] = client
    return client
  }

  private func tokens(for id: String) -> @Sendable () async throws -> String? { { [weak self] in try await self?.token(id) } }

  private func token(_ id: String) async throws -> String? {
    guard let session = saved(id) else { return nil }
    guard let expires = session.expires, expires < .now.addingTimeInterval(60), session.refresh != nil else { return session.access }
    return try await renew(id).access
  }

  /// Two requests at once must not both spend the same refresh token, so they share one renewal.
  private func renew(_ id: String) async throws -> OAuth.Session {
    guard let session = saved(id) else { throw MCP.Failure.signIn(nil) }
    let task = renewing[id] ?? Task { try await OAuth.renew(session) }
    renewing[id] = task
    defer { renewing[id] = nil }
    let next = try await task.value
    if self[id] != nil, saved(id) == session { Keychain.write("connector.\(id)", try JSONEncoder().encode(next)) }
    return next
  }

  private func saved(_ id: String) -> OAuth.Session? { Keychain.read("connector.\(id)").flatMap { try? JSONDecoder().decode(OAuth.Session.self, from: $0) } }

  private func put(_ connector: Connector) {
    if let i = all.firstIndex(where: { $0.id == connector.id }) { all[i] = connector } else { all.append(connector); all.sort { $0.name < $1.name } }
    save()
  }

  private func save() {
    do {
      try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try JSONEncoder().encode(all).write(to: file, options: .atomic)
    } catch { log.error("Saving connectors failed: \(error.localizedDescription)") }
  }
}
