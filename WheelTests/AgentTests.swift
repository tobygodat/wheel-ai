import CryptoKit
import Foundation
import Security
import Synchronization
import Testing
import UIKit
@testable import Wheel

/// Plays back a scripted reply per turn and remembers what it was sent.
nonisolated final class Script: Agent, @unchecked Sendable {
  let company = "Test"
  /// It has no replies to pictures.
  let sees = false
  var replies: [String]
  var heard: [[Message]] = []
  init(_ replies: [String]) { self.replies = replies }
  func reply(system: String, messages: [Message]) -> AsyncThrowingStream<Piece, Error> {
    heard.append(messages)
    let text = replies.removeFirst()
    return AsyncThrowingStream { $0.yield(.text(text)); $0.yield(.finished(raw: nil)); $0.finish() }
  }
}

struct MakerTests {
  let good = "Here you go.\n\n```js\napp({ name: \"Ok\", icon: { symbol: \"plus\" }, view: () => Screen(\"Ok\", Text(\"hi\")) })\n```"

  @Test func problemsGoBackToTheAgent() async throws {
    let script = Script(["It counts.\n\n```js\napp({ name: \"Ok\", icon: { symbol: \"plus\" }, view: () => Screen(\"Ok\", Button(\"Go\", () => nope())) })\n```", good])
    let made = try await Maker(agent: script).make(.init(request: "a thing")) { _ in }
    #expect(made.note == "It counts.")
    #expect(made.checked.problems == [])
    #expect(script.heard.count == 2)
    #expect(script.heard[1].last?.text.contains("nope") == true)
  }

  let switching = """
  Lifts.

  ```js
  app({ name: "Lifts", icon: { symbol: "dumbbell" }, state: { unit: "lb", weight: 135 }, view: (s) => Screen("Lifts", Text(`${s.weight} ${s.unit}`),
    Button(s.unit === "lb" ? "Use kilograms" : "Use pounds", () => { const to = s.unit === "lb"; s.weight = Math.round(to ? s.weight / 2.2 : s.weight * 2.2); s.unit = to ? "kg" : "lb"; })) })
  ```
  """

  /// The app works, so the agent only gets asked, and only once. This one gets no pictures, so there is nothing to send it along with.
  @Test func oddThingsAreAskedAboutOnce() async throws {
    let broken = "```js\napp({ name: \"Lifts\", view: () => nope() })\n```"
    // One that breaks it can be put right once. After that the first one stands.
    for (answer, rounds) in [("Fine.", 2), (switching, 2), (broken, 3)] {
      let script = Script([switching, answer, answer])
      let landed = Mutex<[Int]>([])
      var maker = Maker(agent: script)
      maker.land = { [script] made in landed.withLock { $0.append(script.heard.count) } }
      let made = try await maker.make(.init(request: "a lifting log")) { _ in }
      // It's kept before the agent hears of it, in case iOS stops the work there.
      #expect(landed.withLock { $0 } == [1] && script.heard.count == rounds)
      #expect(script.heard[1].last?.text.contains("s.weight goes from 135 to 134") == true)
      #expect(made.note == "Lifts." && made.code.contains("Use kilograms") && made.checked.problems == [])
    }
  }

  /// What's wrong and what's odd go back together.
  @Test func oddThingsGoAlongWithProblems() async throws {
    let idle = good.replacing("Text(\"hi\")", with: "Button(\"Idle\", () => {})"), broken = idle.replacing("Button(\"Idle\"", with: "Button(\"Go\", () => nope()), Button(\"Idle\"")
    let script = Script([broken, idle])
    let made = try await Maker(agent: script).make(.init(request: "a thing")) { _ in }
    let said = try #require(script.heard.last?.last?.text)
    #expect(said.contains("nope") && said.contains(#"Pressing Button "Idle" never does anything"#))
    // It has been asked by now, so this version is done.
    #expect(script.heard.count == 2 && made.checked.problems == [] && made.checked.doubts.count == 1)
  }

  @Test func aQuestionIsPassedOn() async {
    await #expect(throws: AgentError.server("Which sport?")) { try await Maker(agent: Script(["Which sport?"])).make(.init(request: "score keeper")) { _ in } }
  }

  @Test func splitTakesTheLastBlock() {
    let split = Maker.split("One.\n```js\napp({ a: 1 })\n```\nTwo.\n```javascript\napp({ b: 1 })\n```\nThen:\n```\nexample\n```")
    #expect(split?.code == "app({ b: 1 })" && split?.note == "One.")
    #expect(Maker.split("Cut off\n```js\napp({") == nil)
    #expect(Maker.split("no code") == nil)
  }

  @Test func changesCarryTheCodeAndData() {
    let text = Maker.opening(.init(request: "make it blue", code: "app({})", state: #"{"n":1}"#, problem: Problem(message: "x is undefined", line: 4), earlier: ["a counter"]))
    for part in ["app({})", #"{"n":1}"#, "x is undefined (line 4)", "- a counter", "make it blue"] { #expect(text.contains(part)) }
  }
}

struct LibraryTests {
  let root = URL.temporaryDirectory.appending(path: "My Apps \(UUID().uuidString)")
  func made(_ code: String) async -> Maker.Made { Maker.Made(code: code, note: "", checked: await Checker.check(code: code, state: nil)) }

  @Test func versionsKeepTheDataAndReload() async throws {
    let library = Library(root: root)
    try library.add(await made(counter), to: "abc", request: "a counter")
    let app = try #require(library.open("abc"))
    app.send(try #require(app.tree).button("Add"), "tap")
    try library.add(await made(counter.replacing("so far", with: "clicks")), to: "abc", request: "say clicks")
    #expect(library["abc"]?.glance == "1 clicks")
    await library.use(version: 1, of: "abc")
    #expect(library["abc"]?.glance == "1 so far")
    #expect(library["abc"]?.versions.count == 2)

    let again = Library(root: root)
    #expect(again["abc"]?.name == "Counter")
    #expect(again.open("abc")?.tree?.first { $0.kind == "Text" }?.string("text") == "1")
    again.delete("abc")
    #expect(Library(root: root).apps.isEmpty)
  }

  @Test func changingAnOldVersionKeepsTheNewerOnes() async throws {
    let library = Library(root: root)
    for request in ["a counter", "make it blue"] { try library.add(await made(counter), to: "abc", request: request) }
    await library.use(version: 1, of: "abc")
    try library.add(await made(counter), to: "abc", request: "make it red")
    let app = try #require(library["abc"])
    #expect(app.versions.map(\.request) == ["a counter", "make it blue", "make it red"])
    #expect(app.current == 3)
    #expect(app.lineage.map(\.request) == ["a counter", "make it red"])
    #expect(library.code("abc", 2) != nil)
    library.delete("abc")
  }

  @Test func theLibraryLineStaysCurrentWhileTheAppIsClosed() async throws {
    let library = Library(root: root)
    try library.add(await made(counter.replacing("`${s.n} so far`", with: "String(now())")), to: "abc", request: "a clock")
    await library.refresh()
    let before = try #require(library["abc"]?.glance)
    try await Task.sleep(for: .milliseconds(5))
    await library.refresh()
    #expect(Int(library["abc"]?.glance ?? "") ?? 0 > Int(before) ?? .max)
    library.delete("abc")
  }

  @Test func closingForgetsWhereYouWereAndKeepsTheData() async throws {
    let library = Library(root: root)
    let code = """
    app({ name: "T", icon: { symbol: "plus", color: "teal" }, state: { n: 0 }, ui: { open: false }, appear(s) { s.n += 1; },
      view: (s, ui) => Screen("T", Text(`${s.n} ${ui.open}`), Button("Open", () => { ui.open = true; })) })
    """
    try library.add(await made(code), to: "abc", request: "t")
    func text() -> String? { library.open("abc")?.tree?.first { $0.kind == "Text" }?.string("text") }
    #expect(text() == "1 false")
    let app = try #require(library.open("abc"))
    app.send(try #require(app.tree).button("Open"), "tap")
    #expect(text() == "1 true")
    library.close("abc")
    #expect(text() == "2 false")
    library.delete("abc")
  }

  @Test func tryingAFixAgainStillMentionsTheError() async throws {
    let library = Library(root: root)
    try library.add(await made(counter), to: "abc", request: "a counter")
    let script = Script(["Which part?", "Which part?"])
    library.change("abc", "Fix that error.", problem: Problem(message: "x is undefined"), with: script)
    await library.jobs["abc"]?.task?.value
    library.retry(try #require(library.jobs["abc"]), with: script)
    await library.jobs["abc"]?.task?.value
    #expect(script.heard.map { $0[0].text.contains("x is undefined") } == [true, true])
    library.delete("abc")
  }
}

/// Answers URLSession requests from memory.
private nonisolated final class Fake: URLProtocol, @unchecked Sendable {
  nonisolated(unsafe) static var answers: [String: (Int, String)] = [:]
  override class func canInit(with request: URLRequest) -> Bool { answers[request.url?.host() ?? ""] != nil }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    let (status, body) = Self.answers[request.url!.host()!]!
    client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(body.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}

struct ProviderTests {
  private func read(_ agent: any Agent) async throws -> (String, JSON?) {
    URLProtocol.registerClass(Fake.self)
    var text = "", raw: JSON?
    for try await piece in agent.reply(system: "s", messages: [Message(role: .user, text: "hi")]) {
      switch piece { case .text(let more): text += more; case .finished(let r): raw = r }
    }
    return (text, raw)
  }

  @Test func claudeKeepsThinkingBlocks() async throws {
    Fake.answers["claude.test"] = (200, """
    event: message_start
    data: {"type":"message_start","message":{}}

    data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}

    data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig"}}

    data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}

    data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Hel"}}

    data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"lo"}}

    data: {"type":"message_delta","delta":{"stop_reason":"end_turn"}}

    data: {"type":"message_stop"}


    """)
    let (text, raw) = try await read(Claude(key: "k", base: URL(string: "https://claude.test")!))
    #expect(text == "Hello")
    #expect(raw?.array?.first?["signature"]?.string == "sig")
    #expect(raw?.array?.last?["text"]?.string == "Hello")
  }

  @Test func claudeErrorsReadLikeSentences() async {
    Fake.answers["claude401.test"] = (401, #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#)
    await #expect(throws: AgentError.keyRejected) { try await read(Claude(key: "k", base: URL(string: "https://claude401.test")!)) }
    Fake.answers["claude529.test"] = (529, #"{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#)
    await #expect(throws: AgentError.busy) { try await read(Claude(key: "k", base: URL(string: "https://claude529.test")!)) }
  }

  @Test func aCutOffStreamIsAnError() async {
    Fake.answers["cut.test"] = (200, "data: {\"type\":\"content_block_delta\",\"delta\":{\"text\":\"half\"}}\n\n")
    await #expect(throws: AgentError.offline) { try await read(Claude(key: "k", base: URL(string: "https://cut.test")!)) }
  }

  @Test func otherServersSpeakChatCompletions() async throws {
    Fake.answers["other.test"] = (200, "data: {\"choices\":[{\"delta\":{\"content\":\"Hel\"}}]}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"lo\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n")
    #expect(try await read(Compatible(key: "", model: "m", base: URL(string: "https://other.test/v1")!)).0 == "Hello")
  }

  @Test func openAISpeaksResponses() async throws {
    Fake.answers["api.openai.com"] = (200, "data: {\"type\":\"response.output_text.delta\",\"delta\":\"Hello\"}\n\ndata: {\"type\":\"response.completed\",\"response\":{\"output\":[]}}\n\n")
    #expect(try await read(OpenAI(token: { "t" }, model: "m")).0 == "Hello")
  }
}

struct SignInTests {
  let attempt = ChatGPT.Attempt(host: "urn:uuid:1", redirect: "http://127.0.0.1:5000/auth/callback")

  @Test func theSignInAddressFollowsTheDocs() throws {
    let items = Dictionary(uniqueKeysWithValues: try #require(URLComponents(url: attempt.url, resolvingAgainstBaseURL: false)?.queryItems).map { ($0.name, $0.value) })
    #expect(items["client_id"] == "dynamic_agent_client")
    #expect(items["redirect_uri"] == "http://127.0.0.1:5000/auth/callback")
    #expect(items["code_challenge"] == Data(SHA256.hash(data: Data(attempt.verifier.utf8))).base64URL)
    #expect(items["scope"]??.contains("chatgpt.tokens.use.direct") == true)
  }

  @Test func onlyTheMatchingCallbackCounts() throws {
    #expect(throws: AgentError.self) { try attempt.read(URLComponents(string: "/auth/callback?code=c&client_id=oaiapp_1&state=wrong")!) }
    #expect(throws: AgentError.self) { try attempt.read(URLComponents(string: "/auth/callback?code=c&state=\(attempt.state)")!) }
    let good = try attempt.read(URLComponents(string: "/auth/callback?code=c&client_id=oaiapp_1&state=\(attempt.state)")!)
    #expect(good.code == "c" && good.clientID == "oaiapp_1")
  }

  @Test func idTokensMustBeSignedAndCurrent() throws {
    let key = try #require(SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary, nil))
    let der = [UInt8](try #require(SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(key)!, nil)) as Data)
    // SEQUENCE(4) INTEGER(4) 0x00 modulus(256) INTEGER(2) exponent(3)
    let keys = JSON.object(["keys": .array([.object(["kid": .string("a"), "n": .string(Data(der[9..<265]).base64URL), "e": .string(Data(der[267...]).base64URL)])])])
    func token(_ claims: JSON) throws -> String {
      let head = Data(#"{"alg":"RS256","kid":"a"}"#.utf8).base64URL + "." + Data(claims.text.utf8).base64URL
      return head + "." + (try #require(SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data(head.utf8) as CFData, nil)) as Data).base64URL
    }
    let claims: [String: JSON] = ["iss": .string("https://auth.openai.com"), "aud": .string("oaiapp_1"), "nonce": .string("n"), "sub": .string("me"), "exp": .number(2_000)]
    let good = try token(.object(claims)), now = Date(timeIntervalSince1970: 1_000)
    #expect(try IDToken.verify(good, keys: keys, audience: "oaiapp_1", nonce: "n", now: now)["sub"]?.string == "me")
    #expect(throws: AgentError.self) { try IDToken.verify(good, keys: keys, audience: "someone else", nonce: "n", now: now) }
    #expect(throws: AgentError.self) { try IDToken.verify(good, keys: keys, audience: "oaiapp_1", nonce: "other", now: now) }
    #expect(throws: AgentError.self) { try IDToken.verify(good, keys: keys, audience: "oaiapp_1", nonce: "n", now: Date(timeIntervalSince1970: 3_000)) }
    let parts = good.split(separator: "."), forged = "\(parts[0]).\(Data(JSON.object(claims.merging(["sub": .string("you")]) { $1 }).text.utf8).base64URL).\(parts[2])"
    #expect(throws: AgentError.self) { try IDToken.verify(forged, keys: keys, audience: "oaiapp_1", nonce: "n", now: now) }
  }
}

struct HomeScreenTests {
  @Test func theIconDraws() throws {
    let png = try #require(MiniAppEntity.png(AppRecord(id: "abc", name: "Water", symbol: "drop.fill", color: "blue")))
    #expect(UIImage(data: png)?.size == CGSize(width: 360, height: 360))
  }

  @Test func theLocalServerAnswersOnlyWhatItKnows() async throws {
    let server = LocalServer()
    try await server.start { $0.path == "/a" ? .init(type: "text/plain", body: Data("hi".utf8)) : nil }
    let (data, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(server.port)/a")!)
    #expect(String(decoding: data, as: UTF8.self) == "hi")
    let (_, missing) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(server.port)/b")!)
    #expect((missing as? HTTPURLResponse)?.statusCode == 404)
    server.stop()
  }
}
