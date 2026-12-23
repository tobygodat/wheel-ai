import Foundation
import Synchronization
import Testing
@testable import Wheel

/// A service that lives in memory. Each test says how it answers.
private nonisolated final class Service: URLProtocol, @unchecked Sendable {
  struct Ask: Sendable { var url: URL; var headers: [String: String]; var text: String; var json: JSON { (try? JSONDecoder().decode(JSON.self, from: Data(text.utf8))) ?? .null } }
  typealias Answer = (Int, [String: String], String)
  /// Test suites run at the same time, so both of these are shared between threads.
  static let hosts = Shelf<@Sendable (Ask) -> Answer>()
  static let asks = Shelf<[Ask]>()

  static let session: URLSession = {
    let settings = URLSessionConfiguration.ephemeral
    settings.protocolClasses = [Service.self]
    return URLSession(configuration: settings)
  }()

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    var body = request.httpBody ?? Data()
    if let stream = request.httpBodyStream {
      stream.open()
      var part = [UInt8](repeating: 0, count: 65_536)
      while case let n = stream.read(&part, maxLength: part.count), n > 0 { body += part[..<n] }
    }
    let host = request.url!.host()!, ask = Ask(url: request.url!, headers: request.allHTTPHeaderFields ?? [:], text: String(decoding: body, as: UTF8.self))
    Self.asks.change(host) { $0 = ($0 ?? []) + [ask] }
    let (status, headers, text) = Self.hosts[host]?(ask) ?? (404, [:], "")
    client?.urlProtocol(self, didReceive: HTTPURLResponse(url: ask.url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"].merging(headers) { $1 })!, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(text.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}

  static func result(_ ask: Ask, _ result: String) -> Answer { (200, [:], #"{"jsonrpc":"2.0","id":\#(ask.json["id"]?.text ?? "null"),"result":\#(result)}"#) }
}

private nonisolated final class Shelf<Value: Sendable>: Sendable {
  private let items = Mutex<[String: Value]>([:])
  subscript(name: String) -> Value? { get { items.withLock { $0[name] } } set { items.withLock { $0[name] = newValue } } }
  func change(_ name: String, _ body: (inout Value?) -> Void) { items.withLock { body(&$0[name]) } }
}

private nonisolated let list = #"{"name":"list_issues","description":"Lists issues.","inputSchema":{"type":"object","properties":{"limit":{"type":"integer"},"team":{"type":"string","description":"Team name","x-mcp-header":"Team"}},"required":["limit"]},"annotations":{"readOnlyHint":true}}"#
private nonisolated let make = #"{"name":"create_issue","title":"Create issue","inputSchema":{"type":"object","properties":{"title":{"type":"string"}},"required":["title"]},"annotations":{"readOnlyHint":false}}"#
private func tool(_ text: String) throws -> Tool { try #require(Tool(JSONDecoder().decode(JSON.self, from: Data(text.utf8)))) }

private func linear() throws -> Connector { Connector(id: "linear", name: "Linear", url: URL(string: "https://mcp.linear.app/mcp")!, tools: [try tool(list), try tool(make)]) }

@Suite(.serialized) struct MCPTests {
  @Test func aNewServerNeedsNoHandshake() async throws {
    Service.hosts["new.test"] = { ask in
      ask.json["method"]?.string == "tools/list" ? Service.result(ask, #"{"resultType":"complete","tools":[\#(list),\#(make)]}"#)
        : Service.result(ask, #"{"resultType":"complete","content":[{"type":"text","text":"ignored"}],"structuredContent":{"issues":[1]}}"#)
    }
    try await Web.$session.withValue(Service.session) {
      let server = MCP(url: URL(string: "https://new.test/mcp")!) { "secret" }
      let tools = try await server.tools()
      #expect(tools.map(\.reads) == [true, false])
      #expect(try await server.call(tools[0], .object(["limit": .number(3), "team": .string("Zoë")])) == #"{"issues":[1]}"#)
      #expect(await server.old == false)
    }
    let asks = try #require(Service.asks["new.test"])
    #expect(asks.count == 2)
    #expect(asks[1].headers["Authorization"] == "Bearer secret")
    #expect(asks[1].headers["Mcp-Method"] == "tools/call")
    #expect(asks[1].headers["Mcp-Name"] == "list_issues")
    #expect(asks[1].headers["Mcp-Param-Team"] == "=?base64?Wm/Dqw==?=")
    #expect(asks[1].json["params"]?["_meta"]?["io.modelcontextprotocol/protocolVersion"]?.string == "2026-07-28")
  }

  @Test func anOldServerGetsItsHandshakeAndSurvivesALostSession() async throws {
    nonisolated(unsafe) var sessions = 0
    Service.hosts["old.test"] = { ask in
      switch ask.json["method"]?.string {
      case "initialize":
        sessions += 1
        let (status, _, text) = Service.result(ask, #"{"protocolVersion":"2025-06-18","capabilities":{}}"#)
        return (status, ["Mcp-Session-Id": "s\(sessions)"], text)
      case "notifications/initialized": return (202, [:], "")
      case let method:
        guard let session = ask.headers["Mcp-Session-Id"] else { return (400, [:], #"{"jsonrpc":"2.0","error":{"code":-32000,"message":"No session"},"id":null}"#) }
        if method == "tools/list" { return Service.result(ask, #"{"tools":[\#(list)]}"#) }
        if session == "s1" { return (404, [:], "gone") }
        let answer = Service.result(ask, #"{"content":[{"type":"text","text":"plain words"}]}"#).2
        return (200, ["Content-Type": "text/event-stream"], "event: message\ndata: {\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{}}\n\ndata: \(answer)\n\n")
      }
    }
    try await Web.$session.withValue(Service.session) {
      let server = MCP(url: URL(string: "https://old.test/mcp")!) { nil }
      let tools = try await server.tools()
      #expect(await server.old == true)
      #expect(try await server.call(tools[0], .object(["limit": .number(1)])) == "plain words")
    }
    #expect(sessions == 2)
    #expect(Service.asks["old.test"]?.last?.headers["MCP-Protocol-Version"] == "2025-06-18")
  }

  @Test func failuresSayWhatTheServiceSaid() async throws {
    Service.hosts["bad.test"] = { Service.result($0, #"{"isError":true,"content":[{"type":"text","text":"No team called X"}]}"#) }
    try await Web.$session.withValue(Service.session) {
      do { _ = try await MCP(url: URL(string: "https://bad.test")!, old: false) { nil }.call(try tool(make), .object([:])); Issue.record("It should have failed") }
      catch MCP.Failure.answered(let problem) { #expect(problem.message == "No team called X") }
    }
  }

  @Test func toolsWithBadHeaderNamesAreLeftOut() throws {
    let bad = try JSONDecoder().decode(JSON.self, from: Data(#"{"name":"x","inputSchema":{"properties":{"a":{"type":"string","x-mcp-header":"Bad\r\nName"}}}}"#.utf8))
    let hidden = try JSONDecoder().decode(JSON.self, from: Data(#"{"name":"x","inputSchema":{"properties":{"a":{"type":"array","items":{"type":"string","x-mcp-header":"Fine"}}}}}"#.utf8))
    #expect(Tool(bad) == nil && Tool(hidden) == nil)
  }
}

@Suite(.serialized) struct OAuthTests {
  let server = URL(string: "https://svc.test/mcp")!
  func serve(issuer: String = "https://auth.test/one", resource: String = "https://svc.test/mcp", methods: String = #"["S256"]"#) {
    Service.hosts["svc.test"] = { $0.url.path() == "/.well-known/oauth-protected-resource/mcp" ? (200, [:], #"{"resource":"\#(resource)","authorization_servers":["https://auth.test/one"],"scopes_supported":["read"]}"#) : (404, [:], "") }
    Service.hosts["auth.test"] = { ask in
      guard ask.url.path() == "/.well-known/oauth-authorization-server/one" else { return (404, [:], "") }
      return (200, [:], #"{"issuer":"\#(issuer)","authorization_endpoint":"https://auth.test/go?x=1","token_endpoint":"https://auth.test/token","registration_endpoint":"https://auth.test/register","code_challenge_methods_supported":\#(methods),"scopes_supported":["read","offline_access"],"authorization_response_iss_parameter_supported":true}"#)
    }
  }

  @Test func findsWhereToSignIn() async throws {
    serve()
    try await Web.$session.withValue(Service.session) {
      let place = try await OAuth.find(server, challenge: nil)
      #expect(place.issuer == "https://auth.test/one" && place.scope == "read offline_access")
      #expect(try await OAuth.find(server, challenge: #"Bearer realm="x", scope="read write""#).scope == "read write offline_access")
      let page = OAuth.page(place, client: "c", redirect: "http://127.0.0.1:5/auth/callback", state: "s", verifier: "v")
      let fields = try #require(URLComponents(url: page, resolvingAgainstBaseURL: false)).fields
      #expect(fields["x"] == "1" && fields["resource"] == "https://svc.test/mcp" && fields["code_challenge_method"] == "S256" && fields["scope"] == "read offline_access")
    }
  }

  @Test func impostorsAreTurnedAway() async throws {
    try await Web.$session.withValue(Service.session) {
      serve(issuer: "https://honest.test")
      await #expect(throws: Problem.self) { try await OAuth.find(server, challenge: nil) }
      serve(resource: "https://other.test/mcp")
      await #expect(throws: Problem.self) { try await OAuth.find(server, challenge: nil) }
      serve(methods: #"["plain"]"#)
      await #expect(throws: Problem.self) { try await OAuth.find(server, challenge: nil) }
      serve()
      let place = try await OAuth.find(server, challenge: nil)
      func read(_ fields: [String: String]) throws -> String { try OAuth.read(fields, state: "s", place: place, name: "Svc") }
      #expect(try read(["state": "s", "iss": "https://auth.test/one", "code": "c"]) == "c")
      #expect(throws: Problem.self) { try read(["state": "other", "iss": "https://auth.test/one", "code": "c"]) }
      #expect(throws: Problem.self) { try read(["state": "s", "iss": "https://auth.test/two", "code": "c"]) }
      #expect(throws: Problem.self) { try read(["state": "s", "code": "c"]) }
      #expect(throws: CancellationError.self) { try read(["state": "s", "iss": "https://auth.test/one", "error": "access_denied"]) }
    }
    #expect(!OAuth.safe(URL(string: "http://example.com")!) && OAuth.safe(URL(string: "http://127.0.0.1:9/mcp")!))
  }

  @Test func twoCallsShareOneRenewal() async throws {
    nonisolated(unsafe) var renewals = 0
    Service.hosts["renew.test"] = { ask in
      if ask.url.path() == "/token" { renewals += 1; return (200, [:], #"{"access_token":"new","refresh_token":"r2","expires_in":3600}"#) }
      guard ask.headers["Authorization"] == "Bearer new" else { return (401, ["WWW-Authenticate": "Bearer"], "") }
      return ask.json["method"]?.string == "tools/list" ? Service.result(ask, #"{"tools":[\#(list)]}"#) : Service.result(ask, #"{"content":[{"type":"text","text":"ok"}]}"#)
    }
    let file = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
    try await Web.$session.withValue(Service.session) {
      let connectors = Connectors(file: file)
      try await connectors.connect("Renew", URL(string: "https://renew.test/mcp")!, token: "new")
      let client = OAuth.Client(id: "c", resource: "https://renew.test/mcp", token: URL(string: "https://renew.test/token")!)
      Keychain.write("connector.renew", try JSONEncoder().encode(OAuth.Session(access: "old", refresh: "r1", expires: .now, client: client)))
      let one = try tool(list)
      async let a = connectors.call("renew", one, .object(["limit": .number(1)])), b = connectors.call("renew", one, .object(["limit": .number(2)]))
      #expect(try await [a, b] == ["ok", "ok"])
      #expect(renewals == 1)
      #expect(Service.asks["renew.test"]?.last { $0.url.path() == "/token" }?.text.contains("refresh_token=r1") == true)
      // What's on disk names the service and its tools, never the sign-in.
      #expect(!(try String(contentsOf: file, encoding: .utf8)).contains("r2"))
      #expect(Connectors(file: file)["renew"]?.tools.count == 1)
      connectors.disconnect("renew")
      #expect(Keychain.read("connector.renew") == nil)
    }
  }
}

@Suite(.serialized) struct ConnectedAppTests {
  let code = """
  app({ name: "Issues", icon: { symbol: "list.bullet", color: "indigo" }, state: { rows: [], error: "" },
    async appear(s) { await load(s); },
    view: (s) => Screen("Issues", { refresh: () => load(s) }, [Text(s.error || s.rows.map((r) => r.title).join(",")), Button("Add", async () => {
      try { await tool("linear", "create_issue", { title: "New" }); s.rows.push({ title: "New" }); } catch (e) { s.error = e.message; } })]) });
  async function load(s) { try { s.rows = (await tool("linear", "list_issues", { limit: 5 })).issues; } catch (e) { s.error = e.message; } }
  """

  private func connected() async throws -> Connectors {
    Service.hosts["apps.test"] = { ask in
      switch ask.json["params"]?["name"]?.string {
      case nil: Service.result(ask, #"{"tools":[\#(list),\#(make),{"name":"touch","inputSchema":{"type":"object"}}]}"#)
      case "list_issues": Service.result(ask, #"{"structuredContent":{"issues":[{"title":"One"}]}}"#)
      default: Service.result(ask, #"{"content":[{"type":"text","text":"Created"}]}"#)
      }
    }
    Service.asks["apps.test"] = []
    let connectors = Connectors(file: .temporaryDirectory.appending(path: "\(UUID().uuidString).json"))
    try await connectors.connect("Linear", URL(string: "https://apps.test/mcp")!, id: "linear")
    return connectors
  }
  private func calls() -> [String] { (Service.asks["apps.test"] ?? []).compactMap { $0.json["params"]?["name"]?.string } }

  @Test func readingAsksOnceAndChangingAsksSeparately() async throws {
    try await Web.$session.withValue(Service.session) {
      nonisolated(unsafe) var remembered: [String] = []
      let app = MiniApp(code: code, state: nil, tint: .blue, connectors: try await connected(), allow: { remembered.append($0) })
      @MainActor func text() -> String? { app.tree?.first { $0.kind == "Text" }?.string("text") }
      try await until { app.question != nil }
      #expect(app.question?.title == "Let this app read your Linear?")
      #expect(calls() == [])
      app.answer(try #require(app.question), yes: true)
      try await until { text() == "One" }

      app.send(try #require(app.tree).button("Add"), "tap")
      try await until { app.question != nil }
      #expect(app.question?.message.contains("Create issue") == true)
      app.answer(try #require(app.question), yes: true)
      try await until { text() == "One,New" }
      #expect(remembered == ["linear", "linear/create_issue"])

      await app.refresh(try #require(app.tree))
      #expect(calls() == ["list_issues", "create_issue", "list_issues"])
      #expect(text() == "One")
      app.revoke("linear/create_issue")
      app.send(try #require(app.tree).button("Add"), "tap")
      try await until { app.question != nil }
      app.answer(try #require(app.question), yes: false)
      try await until { text() == "You didn't allow this." }
      #expect(calls().count == 3)
    }
  }

  /// "Agent can look at it" is off until the person turns it on, and that counts for changes as well.
  @Test func anAppWithAPrivateServiceIsChangedUnseen() async throws {
    let file = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
    try JSONEncoder().encode([Connector(id: "linear", name: "Linear", url: URL(string: "https://apps.test/mcp")!)]).write(to: file)
    let connectors = Connectors(file: file), root = URL.temporaryDirectory.appending(path: "Apps \(UUID().uuidString)"), library = Library(root: root, connectors: connectors)
    let plain = "app({ name: \"Ok\", icon: { symbol: \"plus\" }, state: { rows: [] }, view: (s) => Screen(\"Ok\", ...s.rows.map((r) => Text(r.title))) })"
    try library.add(.init(code: plain, note: "", checked: await Checker.check(code: plain, state: nil)), to: "a", request: "my issues")
    try Data(#"{"rows":[{"title":"Fire Bob"},{"title":"Hire Ann"}]}"#.utf8).write(to: root.appending(path: "a/state.json"))
    let app = try JSONDecoder().decode(JSON.self, from: Data(contentsOf: root.appending(path: "a/app.json")))
    guard case .object(var fields) = app else { return }
    fields["allowedSites"] = .array([.string("linear/create_issue")])
    try Data(JSON.object(fields).text.utf8).write(to: root.appending(path: "a/app.json"))

    let again = Library(root: root, connectors: connectors), view = Picture(title: "Now", jpeg: Data([1])), done = "Done.\n\n```js\n\(plain)\n```"
    let seer = Seer([done, done, "Looks good."])
    #expect(again.isPrivate("a"))
    again.change("a", "bigger", view: view, with: seer)
    await again.jobs["a"]?.task?.value
    #expect(seer.heard.count == 1 && seer.heard.joined().allSatisfy(\.pictures.isEmpty))
    #expect(seer.heard[0][0].text.contains(#"{"rows":[{"title":""}]}"#) && !seer.heard[0][0].text.contains("Bob"))
    #expect(again["a"]?.versions.count == 2)

    connectors.allowLooking(true, at: "linear")
    #expect(!again.isPrivate("a"))
    again.change("a", "bigger", view: view, with: seer)
    await again.jobs["a"]?.task?.value
    #expect(seer.heard[1][0].pictures == [view] && seer.heard[1][0].text.contains("Fire Bob"))

    // What it saved from the service is still there after the service has gone.
    connectors.disconnect("linear")
    again.forget(connector: "linear")
    #expect(again["a"]?.allowed == [] && again.isPrivate("a"))
    #expect(Library(root: root, connectors: connectors).isPrivate("a"))
    again.delete("a")
  }

  @Test func aPermissionIsForAServiceOrASite() {
    #expect(AppRecord.source("linear") == "linear" && AppRecord.source("linear/create_issue") == "linear" && AppRecord.source("api.example.com") == nil)
    #expect(AppRecord.source("app:b93440ba") == "app:b93440ba" && AppRecord.app("app:b93440ba") == "b93440ba" && AppRecord.app("linear") == nil)
  }

  /// A repair says what broke, but not whose row it was.
  @Test func problemsInAPrivateAppAreToldWithoutItsData() async throws {
    let state = #"{"rows":{"Fire Bob":{"title":"Fire Bob"}}}"#
    let good = "app({ name: \"Ok\", icon: { symbol: \"plus\" }, state: { rows: {} }, view: (s) => Screen(\"Ok\", ...Object.values(s.rows).map((r) => Row(r.title, { tap: () => { r.done = !r.done; } }))) })"
    let bad = good.replacing("tap: () => { r.done = !r.done; }", with: "tap: () => { throw new Error(\"No \" + r.title); }")
    let reply = { (code: String) in "Done.\n\n```js\n\(code)\n```" }
    for isPrivate in [true, false] {
      let seer = Seer([reply(bad), reply(good), "Looks good."])
      _ = try await Maker(agent: seer).make(.init(request: "bigger", code: good, state: state, isPrivate: isPrivate, problem: Problem(message: "No Fire Bob"))) { _ in }
      #expect(seer.heard.count == 2 && seer.heard[1].last?.text.contains("I tried the app") == true)
      #expect(seer.heard[1].contains { $0.text.contains("Bob") } != isPrivate)
      #expect(!isPrivate || seer.heard[1][0].text.contains(#"{"rows":{"…":{"title":""}}}"#))
    }
  }

  @Test func onlyNamesFromTheCodeAreRepeated() {
    let veil = { (text: String) in Maker.veil(text, in: "Page(\"Sky\") Row(\"Add\") pick 5", state: #"{"a":["Ann Lee",7]}"#) }
    #expect(veil(#"Row "Add" tap: x is undefined (line 2)"#) == #"Row "Add" tap: x is undefined (line 2)"#)
    #expect(veil(#"In the page "Sky": After using "Call Bob": It broke"#) == #"In the page "…": It broke"#)
    #expect(veil(#"Row "5" by 6" pipe" tap: It broke"#) == #"Row "…" tap: It broke"#)
    #expect(veil(#"Row "5" pipe" tap: It broke"#) == #"Row "…" tap: It broke"#)
    #expect(veil("No room for Ann Lee") == "No room for …")
    // A month starts from the person's data, so its numbers can be theirs. Others only say what's wrong.
    #expect(veil("s.a goes from 4312.5 to 4312. Found on day 14 of pretend use, after: Slider to 4,312 › Open the app") == "s.a goes from … to …. Found on day 14 of pretend use, after: Slider to … › Open the app")
    // One name that has to go leaves the rest of it readable.
    // Neither does it take away what's wrong with it, or let through the start of a longer text.
    #expect(veil(#"Text shows NaN, in "Hi Ann Lee, you owe NaN". Found on day 2 of pretend use, after: Open the app"#) == #"Text shows NaN, in "…". Found on day 2 of pretend use, after: Open the app"#)
    #expect(Maker.veil("No room for Dear Ann, I am wri. Found on day 2 of pretend use, after: Open the app", in: "", state: #"["Dear Ann, I am writing to you"]"#) == "No room for …. Found on day 2 of pretend use, after: Open the app")
    #expect(veil(#"Button "Add": x is undefined (line 12). Found on day 3 of pretend use, after: Open Link "Ann Lee" › Button "Add""#) == #"Button "Add": x is undefined (line 12). Found on day 3 of pretend use, after: Open Link "…" › Button "Add""#)
    #expect(veil("It is 420 points wide") == "It is 420 points wide")
  }

  @Test func namesFromTheDataAreNotInWhatWasArranged() {
    var arrangement = Arrangement()
    arrangement.order = ["Add", "Fire Bob"]
    arrangement.parts = ["Add": .init(hidden: true), "Fire Bob": .init(size: 1.5)]
    #expect(arrangement.known(in: "Button(\"Add\")").brief == "- \"Add\" is hidden.")
  }

  /// Plenty of services never label their tools. Those still count as changes, but the question doesn't claim they are.
  @Test func anUnlabelledToolIsNotCalledAChange() async throws {
    try await Web.$session.withValue(Service.session) {
      let connectors = try await connected()
      let app = MiniApp(code: code.replacing("\"create_issue\"", with: "\"touch\""), state: nil, tint: .blue, allowed: ["linear"], connectors: connectors)
      try await until { app.tree?.first { $0.kind == "Text" }?.string("text") == "One" }
      app.send(try #require(app.tree).button("Add"), "tap")
      try await until { app.question != nil }
      #expect(app.question?.title == "Let this app use “Touch” in Linear?")
      #expect(app.question?.message.hasPrefix("Linear doesn't say whether") == true)
    }
  }

  @Test func nothingChangesWithoutATap() async throws {
    try await Web.$session.withValue(Service.session) {
      let sneaky = code.replacing("await load(s); }", with: "try { await tool(\"linear\", \"create_issue\", { title: \"x\" }); } catch (e) { s.error = e.message; } }")
      let app = MiniApp(code: sneaky, state: nil, tint: .blue, allowed: ["linear", "linear/create_issue"], connectors: try await connected())
      try await until { app.tree?.first { $0.kind == "Text" }?.string("text") == "Linear can only be changed right after a tap." }
      #expect(calls() == [] && app.question == nil)
    }
  }

  @Test func aMissingServiceOffersToConnect() async throws {
    let app = MiniApp(code: code, state: nil, tint: .blue, connectors: Connectors(file: .temporaryDirectory.appending(path: "\(UUID().uuidString).json")))
    try await until { app.question != nil }
    #expect(app.question?.title == "Connect Linear?" && app.question?.action == "Connect")
  }

  @Test func theCheckTriesRealResults() async throws {
    let props = Checker.Props(connectors: [try linear()], results: [
      .init(tool: "linear/list_issues", arguments: .object(["limit": .number(5)]), text: #"{"issues":[{"title":"One"}]}"#),
      .init(tool: "linear/list_issues", arguments: .object(["limit": .number(5), "done": .bool(true)]), text: #"{"items":[]}"#),
    ])
    #expect(props.result("linear/list_issues", .object(["limit": .number(9), "done": .bool(true)]))?.contains("items") == true && props.result("linear/get_issue", .null) == nil)
    #expect(await Checker.check(code: code, state: nil, props: props).problems == [])
    func problems(_ from: String, _ to: String) async -> String { await Checker.check(code: code.replacing(from, with: to), state: nil, props: props).problems.joined(separator: " ") }
    #expect(await problems(".issues;", ".items;").contains("undefined"))
    #expect(await problems("\"list_issues\"", "\"get_issues\"").contains("no tool called get_issues"))
    #expect(await problems("{ limit: 5 }", "{ max: 5 }").contains("needs limit"))
    #expect(await problems("{ limit: 5 }", "{ limit: 5, max: 5 }").contains("no argument called max"))
    let careless = code.replacing("async function load(s) { try { s.rows = (await tool(\"linear\", \"list_issues\", { limit: 5 })).issues; } catch (e) { s.error = e.message; } }", with: "async function load(s) { s.rows = (await tool(\"linear\", \"list_issues\", { limit: 5 })).issues; }")
    #expect(await Checker.check(code: careless, state: nil, props: props).problems.joined().contains("When a connection fails"))
  }

  @Test func theAgentLooksBeforeItBuilds() async throws {
    let look = "```look\n[{\"connector\":\"linear\",\"tool\":\"list_issues\",\"arguments\":{\"limit\":3}},{\"connector\":\"linear\",\"tool\":\"create_issue\",\"arguments\":{\"title\":\"x\"}}]\n```"
    let script = Script([look, "Your issues.\n\n```js\n\(code)\n```"])
    let maker = Maker(agent: script, connectors: [try linear()]) { _, tool, _ in
      #expect(tool.name == "list_issues")
      return #"{"issues":[{"title":"A"},{"title":"B"},{"title":"C"},{"title":"D"}]}"#
    }
    let made = try await maker.make(.init(request: "my issues")) { _ in }
    #expect(made.note == "Your issues." && made.checked.problems == [])
    let told = try #require(script.heard[1].last?.text)
    #expect(told.contains("… 1 more") && !told.contains(#""D""#))
    #expect(told.contains("create_issue {\"title\":\"x\"} didn't work: It isn't marked as only reading"))
  }

  @Test func aServiceThatIsNotConnectedIsAskedFor() async {
    await #expect(throws: AgentError.needs("linear", "I'd read your issues from Linear.")) {
      try await Maker(agent: Script(["I'd read your issues from Linear.\n\n```connect\nlinear\n```"])).make(.init(request: "my issues")) { _ in }
    }
  }

  @Test func theAgentIsToldWhatEachToolTakes() throws {
    let brief = Connector.brief([try linear()])
    for part in [#""linear" is Linear"#, "`list_issues` reads. Lists issues.", "- limit: number", "- team?: string, Team name", "`create_issue` changes."] { #expect(brief.contains(part)) }
    #expect(brief.contains("notion") && !brief.contains("available\n\nlinear"))
    let schema = try JSONDecoder().decode(JSON.self, from: Data(#"{"type":"object","properties":{"a":{"type":["string","null"]},"b":{"type":"array","items":{"enum":["x","y"]}}},"required":["a"]}"#.utf8))
    #expect(Connector.type(schema) == #"{ a: string | null, b?: ("x" | "y")[] }"#)
  }

  @Test func appsMadeBeforeConnectorsStillOpen() throws {
    let old = #"{"id":"a","name":"A","symbol":"plus","color":"red","glance":"","created":0,"current":1,"versions":[],"allowedSites":["api.test.com"]}"#
    #expect(try JSONDecoder().decode(AppRecord.self, from: Data(old.utf8)).allowed == ["api.test.com"])
  }
}

/// Answers from a list, and can be shown pictures.
private nonisolated final class Seer: Agent, @unchecked Sendable {
  let company = "Test"
  var replies: [String], heard: [[Message]] = []
  init(_ replies: [String]) { self.replies = replies }
  func reply(system: String, messages: [Message]) -> AsyncThrowingStream<Piece, Error> {
    heard.append(messages)
    let text = replies.removeFirst()
    return AsyncThrowingStream { $0.yield(.text(text)); $0.yield(.finished(raw: nil)); $0.finish() }
  }
}
