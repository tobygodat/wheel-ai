import Foundation

/// Talks to one MCP server over HTTP. Newer servers take every request on its own; older ones want a handshake first.
/// https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/streamable-http
actor MCP {
  enum Failure: Error {
    /// Holds the server's `WWW-Authenticate` header, which says where to sign in.
    case signIn(String?)
    case answered(Problem)
  }

  static let version = "2026-07-28", oldVersion = "2025-11-25"

  let url: URL
  /// Whether this is an older server. Nil until the first request finds out.
  private(set) var old: Bool?
  private let token: @Sendable () async throws -> String?
  private let web: URLSession
  private var session: (id: String?, version: String)?
  private var count = 0

  init(url: URL, old: Bool? = nil, web: URLSession = Web.session, token: @escaping @Sendable () async throws -> String?) { self.url = url; self.old = old; self.web = web; self.token = token }

  func tools() async throws -> [Tool] {
    var found: [Tool] = [], cursor: String?
    for _ in 0..<20 {
      let page = try await request("tools/list", cursor.map { ["cursor": .string($0)] } ?? [:])
      found += (page["tools"]?.array ?? []).compactMap(Tool.init)
      cursor = page["nextCursor"]?.string
      if cursor == nil { break }
    }
    return found
  }

  /// The result as text: JSON when the service sends data, plain words when it doesn't.
  func call(_ tool: Tool, _ arguments: JSON) async throws -> String {
    let result = try await request("tools/call", ["name": .string(tool.name), "arguments": arguments],
                                   headers: tool.headers(for: arguments).merging(["Mcp-Name": Tool.header(tool.name)]) { $1 })
    let words = (result["content"]?.array ?? []).compactMap { $0["type"]?.string == "text" ? $0["text"]?.string : nil }.joined(separator: "\n")
    if result["resultType"]?.string == "input_required" { throw Failure.answered(Problem(message: "It needs to ask you something, which wheel.ai can't pass on yet.")) }
    if result["isError"]?.bool == true { throw Failure.answered(Problem(message: words.isEmpty ? "It didn't work." : words)) }
    if let data = result["structuredContent"], data != .null { return data.text }
    return words
  }

  private func request(_ method: String, _ params: [String: JSON], headers: [String: String] = [:]) async throws -> JSON {
    if old == true { return try await oldRequest(method, params) }
    let meta: JSON = .object([
      "io.modelcontextprotocol/protocolVersion": .string(Self.version),
      "io.modelcontextprotocol/clientInfo": Self.me,
      "io.modelcontextprotocol/clientCapabilities": .object([:]),
    ])
    do {
      let result = try await send(method, params.merging(["_meta": meta]) { $1 }, headers.merging(["MCP-Protocol-Version": Self.version, "Mcp-Method": method]) { $1 }).result
      old = false
      return result
    } catch Failure.answered(let problem) where old == nil {
      // Older servers turn this down in all sorts of ways. If a handshake works, that's what it was.
      do { try await shakeHands() } catch Failure.answered { throw Failure.answered(problem) }
      old = true
      return try await oldRequest(method, params)
    }
  }

  private func oldRequest(_ method: String, _ params: [String: JSON], again: Bool = true) async throws -> JSON {
    if session == nil { try await shakeHands() }
    do { return try await send(method, params, oldHeaders).result }
    catch Failure.answered where again && session?.id != nil && lastStatus == 404 {
      // The server forgot this session, which it may do at any time.
      session = nil
      return try await oldRequest(method, params, again: false)
    }
  }

  private var oldHeaders: [String: String] {
    var headers = ["MCP-Protocol-Version": session?.version ?? Self.oldVersion]
    if let id = session?.id { headers["Mcp-Session-Id"] = id }
    return headers
  }

  private func shakeHands() async throws {
    let hello = try await send("initialize", ["protocolVersion": .string(Self.oldVersion), "capabilities": .object([:]), "clientInfo": Self.me], [:])
    session = (hello.session, hello.result["protocolVersion"]?.string ?? Self.oldVersion)
    _ = try? await send("notifications/initialized", nil, oldHeaders)
  }

  private static let me: JSON = .object(["name": .string("wheel.ai"), "version": .string(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0")])
  private var lastStatus = 0

  /// One message, one answer. Without `params` it's a notification, which gets none.
  private func send(_ method: String, _ params: [String: JSON]?, _ headers: [String: String]) async throws -> (result: JSON, session: String?) {
    count += 1
    let id = Double(count)
    var body: [String: JSON] = ["jsonrpc": .string("2.0"), "method": .string(method)]
    if let params { body["id"] = .number(id); body["params"] = .object(params) }
    var request = URLRequest(url: url, timeoutInterval: 60)
    request.httpMethod = "POST"
    request.httpBody = Data(JSON.object(body).text.utf8)
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
    for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
    if let token = try await token() { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }

    let (bytes, response) = try await web.bytes(for: request)
    guard let response = response as? HTTPURLResponse else { throw Failure.answered(Problem(message: "That address didn't answer like a web server.")) }
    lastStatus = response.statusCode
    let challenge = response.value(forHTTPHeaderField: "WWW-Authenticate")
    if response.statusCode == 401 || (response.statusCode == 403 && challenge?.contains("insufficient_scope") == true) { throw Failure.signIn(challenge) }
    let session = response.value(forHTTPHeaderField: "Mcp-Session-Id")
    if params == nil { return (.null, session) }

    let streams = response.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("text/event-stream") == true
    var text = "", size = 0
    for try await line in bytes.lines {
      size += line.utf8.count
      guard size < 4_000_000 else { throw Failure.answered(Problem(message: "It sent back too much at once.")) }
      if !streams { text += line + "\n"; continue }
      // A stream can carry progress notes first, and an old server may leave it open afterwards.
      if line.hasPrefix("data:"), let message = Self.decode(line.dropFirst(5)), message["result"] != nil || message["error"] != nil, message["id"]?.number == id || message["id"] == nil {
        return (try Self.result(message, response.statusCode), session)
      }
    }
    guard !streams, let message = Self.decode(text[...]) else { throw Failure.answered(Problem(message: "It answered with something unexpected (\(response.statusCode)).")) }
    return (try Self.result(message, response.statusCode), session)
  }

  private static func decode(_ text: Substring) -> JSON? { try? JSONDecoder().decode(JSON.self, from: Data(text.utf8)) }

  private static func result(_ message: JSON, _ status: Int) throws -> JSON {
    if let result = message["result"], status < 300 { return result }
    throw Failure.answered(Problem(message: message["error"]?["message"]?.string ?? "It answered with error \(status)."))
  }
}
