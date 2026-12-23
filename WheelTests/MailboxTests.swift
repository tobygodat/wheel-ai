import Foundation
import Synchronization
import Testing
@testable import Wheel

/// The server, in memory: it holds pages, gives them out, and forgets them when told.
private nonisolated final class Post: URLProtocol, @unchecked Sendable {
  struct Letter: Sendable { var id: String, title = "", kind = "page", seq = 1, body: Data }
  struct State: Sendable { var letters: [Letter] = [], keys: Set<String> = [], asks: [String] = [], isDown = false, keepsAll = false }
  static let state = Mutex(State())
  static let session: URLSession = { let settings = URLSessionConfiguration.ephemeral; settings.protocolClasses = [Post.self]; return URLSession(configuration: settings) }()
  static let sender = #"{"id":"s1","name":"Claude Code","used":1800000000000}"#

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    let url = request.url!, path = url.pathComponents.dropFirst(2).joined(separator: "/"), method = request.httpMethod ?? "GET", key = request.value(forHTTPHeaderField: "Authorization") ?? ""
    var fields: [String: String]?
    let (status, data): (Int, Data) = Self.state.withLock { state in
      state.keys.insert(key)
      state.asks.append("\(method) \(path)")
      guard !state.isDown else { return (503, Data()) }
      let page = state.letters.firstIndex { "pages/s1/\($0.id)" == path }
      switch (method, path) {
      case ("GET", ""):
        let pages = state.letters.map { #"{"sender":"s1","id":"\#($0.id)","title":"\#($0.title)","kind":"\#($0.kind)","seq":\#($0.seq),"size":\#($0.body.count)}"# }
        return (200, Data(#"{"senders":[\#(Self.sender)],"pages":[\#(pages.joined(separator: ","))]}"#.utf8))
      case ("POST", "senders"): return (200, Data(#"{"id":"s1","code":"ABCD-EFGH"}"#.utf8))
      case ("GET", _):
        if let page { fields = ["Page-Seq": String(state.letters[page].seq), "Page-Kind": state.letters[page].kind] }
        return page.map { (200, state.letters[$0].body) } ?? (404, Data(#"{"error":"That page is gone."}"#.utf8))
      case ("DELETE", _):
        guard !state.keepsAll else { return (503, Data()) }
        if let page, url.query() == "seq=\(state.letters[page].seq)" { state.letters.remove(at: page) }
        return (200, Data("{}".utf8))
      default: return (404, Data())
      }
    }
    client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: fields)!, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: data)
    client?.urlProtocolDidFinishLoading(self)
  }
}

@Suite(.serialized) struct MailboxTests {
  private let library = Library(root: .temporaryDirectory.appending(path: "mailbox \(UUID().uuidString)"))
  private let name = "test.\(UUID().uuidString)"
  private func mailbox() -> Mailbox { Mailbox(base: URL(string: "https://mail.test")!, web: Post.session, account: name, shelf: UserDefaults(suiteName: name)!) }
  private func page(_ title: String, _ words: String = "Hi") -> Data { Data("<!DOCTYPE html><html><head><title>\(title)</title></head><body><h1>\(words)</h1><button onclick=\"localStorage.n = 1\">Go</button></body></html>".utf8) }
  private func arrives(_ letters: Post.Letter...) { Post.state.withLock { $0.letters += letters } }
  private var waiting: [String] { Post.state.withLock { $0.letters.map(\.id) } }

  init() { Post.state.withLock { $0 = .init() } }

  @Test func nothingIsAskedBeforeAnAgentIsAdded() async throws {
    let mailbox = mailbox()
    await mailbox.collect(into: library)
    #expect(Post.state.withLock { $0.asks.isEmpty })
    #expect(try await mailbox.add("Claude").code == "ABCD-EFGH")
    await mailbox.collect(into: library)
    // The same key from then on, and after wheel.ai was closed.
    await self.mailbox().collect(into: library)
    let keys = Post.state.withLock { $0.keys }
    #expect(keys.count == 1 && keys.first?.wholeMatch(of: /Bearer [\w-]{43}/) != nil)
    #expect(self.mailbox().senders.map(\.name) == ["Claude Code"])
  }

  @Test func aPageBecomesAnAppAndANewerOneAVersionOfIt() async throws {
    let mailbox = mailbox()
    _ = try await mailbox.add("Claude")
    arrives(.init(id: "p", title: "Trip", body: page("Trip Budget")), .init(id: "q", title: "Dr. Quiz", kind: "files", body: Data(#"{"files":{"index.html":"\#(Data("<!DOCTYPE html><html><script src='a.js'></script><body><p>Q</p></body></html>".utf8).base64EncodedString())","a.js":"\#(Data("var a = 1".utf8).base64EncodedString())"}}"#.utf8)))
    await mailbox.collect(into: library)
    #expect(waiting.isEmpty)
    #expect(Set(library.apps.map(\.name)) == ["Trip Budget", "Dr. Quiz"])
    let app = try #require(library.apps.first { $0.name == "Trip Budget" })
    #expect(app.origin == Origin(agent: "Claude", page: "s1/p", seq: 1, landed: 1) && app.allowed.isEmpty)
    #expect(app.versions.map(\.request) == ["Made by Claude"])

    arrives(.init(id: "p", title: "Trip", seq: 2, body: page("Trip Budget", "Newer")))
    // Not while it's being used.
    #expect(library.open(app.id) != nil)
    await mailbox.collect(into: library)
    #expect(waiting == ["p"] && library[app.id]?.current == 1)
    library.close(app.id)
    await mailbox.collect(into: library)
    #expect(waiting.isEmpty && library.apps.count == 2)
    #expect(library[app.id]?.versions.map(\.request) == ["Made by Claude", "Changed by Claude"])
    #expect(library.code(app.id, 2)?.contains("Newer") == true)
    #expect(library[app.id]?.origin?.landed == 2)
  }

  @Test func whatWasChangedHereIsntWrittenOver() async throws {
    let mailbox = mailbox()
    _ = try await mailbox.add("Claude")
    arrives(.init(id: "p", title: "Trip", body: page("Trip")))
    await mailbox.collect(into: library)
    let mine = try #require(library.apps.first), code = try #require(library.code(mine.id, 1))
    try library.add(.init(code: code.replacing("Hi", with: "Mine"), note: "", checked: Checked(name: "Trip")), to: mine.id, request: "Say mine")
    for seq in 2...3 {
      arrives(.init(id: "p", title: "Trip", seq: seq, body: page("Trip", "Theirs \(seq)")))
      await mailbox.collect(into: library)
    }
    // One app of its own, however many come after.
    #expect(library.apps.count == 2)
    #expect(library.code(mine.id, 2)?.contains("Mine") == true && library[mine.id]?.current == 2)
    #expect(library[mine.id]?.origin == Origin(agent: "Claude", page: nil, seq: 1, landed: 1))
    let theirs = try #require(library.apps.first { $0.id != mine.id })
    #expect(theirs.current == 2 && library.code(theirs.id, 2)?.contains("Theirs 3") == true)
  }

  @Test func oneOpenedWhileANewerPageIsTriedIsLeftAlone() async throws {
    let mailbox = mailbox()
    _ = try await mailbox.add("Claude")
    arrives(.init(id: "p", title: "Trip", body: page("Trip")))
    await mailbox.collect(into: library)
    let app = try #require(library.apps.first)
    arrives(.init(id: "p", title: "Trip", seq: 2, body: page("Trip", "Newer")))
    async let collecting: Void = mailbox.collect(into: library)
    while mailbox.arriving == nil { await Task.yield() }
    #expect(library.open(app.id) != nil)
    await collecting
    // Not written over, and not split in two either.
    #expect(waiting == ["p"] && library.apps.count == 1 && library[app.id]?.current == 1)
    library.close(app.id)
    await mailbox.collect(into: library)
    #expect(waiting.isEmpty && library.apps.count == 1 && library[app.id]?.current == 2)
  }

  @Test func onePutInAlreadyIsntPutInAgain() async throws {
    let mailbox = mailbox()
    _ = try await mailbox.add("Claude")
    arrives(.init(id: "p", title: "Trip", seq: 5, body: page("Trip")))
    Post.state.withLock { $0.keepsAll = true }
    await mailbox.collect(into: library)
    #expect(waiting == ["p"] && library.apps.count == 1)
    Post.state.withLock { $0.keepsAll = false }
    await mailbox.collect(into: library)
    #expect(waiting.isEmpty && library.apps.first?.versions.count == 1)
    #expect(Post.state.withLock { $0.asks.count { $0.hasPrefix("GET pages") } } == 1)
  }

  @Test func aDeletedOneStaysAway() async throws {
    let mailbox = mailbox()
    _ = try await mailbox.add("Claude")
    arrives(.init(id: "p", title: "Trip", body: page("Trip")))
    await mailbox.collect(into: library)
    library.delete(try #require(library.apps.first).id)
    arrives(.init(id: "p", title: "Trip", seq: 2, body: page("Trip", "Again")))
    await mailbox.collect(into: library)
    #expect(library.apps.isEmpty && waiting.isEmpty)
  }

  @Test func oneThatWontOpenGetsThreeChancesAndHoldsNothingUp() async throws {
    let mailbox = mailbox()
    _ = try await mailbox.add("Claude")
    arrives(.init(id: "bad", title: "Notes", body: Data("just words".utf8)), .init(id: "good", title: "Trip", body: page("Trip")))
    for visit in 1...3 {
      #expect(mailbox.failures.isEmpty)
      mailbox.wake()
      // Asking over and over during one visit is one chance.
      for _ in 0..<3 { await mailbox.collect(into: library) }
      #expect(waiting == (visit < 3 ? ["bad"] : []))
    }
    #expect(library.apps.map(\.name) == ["Trip"])
    #expect(mailbox.failures.map(\.title) == ["Notes"] && self.mailbox().failures.map(\.agent) == ["Claude"])
  }

  @Test func aServerThatsDownLosesNothing() async throws {
    let mailbox = mailbox()
    _ = try await mailbox.add("Claude")
    arrives(.init(id: "p", title: "Trip", body: page("Trip")))
    Post.state.withLock { $0.isDown = true }
    await mailbox.collect(into: library)
    #expect(library.apps.isEmpty && mailbox.senders.count == 0)
    await #expect(throws: (any Error).self) { try await mailbox.add("Muse") }
    Post.state.withLock { $0.isDown = false }
    await mailbox.collect(into: library)
    #expect(library.apps.count == 1 && mailbox.failures.isEmpty)
  }
}
