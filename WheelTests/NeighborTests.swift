import Foundation
import Testing
@testable import Wheel

private let bills = """
  app({ name: "Bills", icon: { symbol: "plus" }, state: { bills: [], currency: "USD" }, sample: () => ({ bills: [{ name: "Water", amount: 30 }] }),
    migrate: (s) => { for (const b of s.bills) b.amount ??= b.cost; return s; },
    view: (s) => Screen("Bills", ...s.bills.map((b) => Text(b.name))) })
  """
private func budget(_ id: String) -> String {
  """
  app({ name: "Budget", icon: { symbol: "plus" }, state: {}, ui: { total: "…" },
    async appear(s, ui) { try { ui.total = (await other("\(id)")).bills.reduce((n, b) => n + b.amount, 0) } catch (e) { ui.total = e.message } },
    view: (s, ui) => Screen("Budget", Text(ui.total)) })
  """
}
private func total(_ app: MiniApp?) -> String? { app?.tree?.first { $0.kind == "Text" }?.string("text") }

struct NeighborTests {
  private let root = URL.temporaryDirectory.appending(path: "Apps \(UUID().uuidString)")

  private func library(_ connectors: Connectors? = nil) async throws -> Library {
    let library = Library(root: root, connectors: connectors)
    for (id, code, request) in [("aaaa", bills, "keep track of my bills"), ("bbbb", budget("aaaa"), "add them up")] {
      try library.add(.init(code: code, note: "", checked: await Checker.check(code: code, state: nil, props: .init(apps: ["aaaa": #"{"bills":[]}"#]))), to: id, request: request)
    }
    // Saved by an older version, which called it something else.
    try Data(#"{"bills":[{"name":"Rent for the flat","cost":900},{"name":"Phone","amount":25}]}"#.utf8).write(to: root.appending(path: "aaaa/state.json"))
    return library
  }

  @Test func anAppReadsAnotherOnceItIsAllowed() async throws {
    let library = try await library(), app = try #require(library.open("bbbb"))
    try await until { app.question != nil }
    #expect(app.question?.title == "Let this app read Bills?" && total(app) == "…")
    app.answer(try #require(app.question), yes: true)
    try await until { total(app) == "925" }
    #expect(library["bbbb"]?.allowed == ["app:aaaa"])
    // Reading leaves the other app's data as it was.
    #expect(library.state("aaaa")?.contains("cost") == true && library["aaaa"]?.versions.count == 1)

    // It doesn't ask again.
    library.close("bbbb")
    let again = try #require(library.open("bbbb"))
    try await until { total(again) == "925" }
    #expect(again.question == nil)

    // Until it's taken back.
    library.close("bbbb")
    library.revoke("app:aaaa", from: "bbbb")
    let third = try #require(library.open("bbbb"))
    try await until { third.question != nil }
    third.answer(try #require(third.question), yes: false)
    try await until { total(third) == "You didn't allow this." }
  }

  @Test func aDeletedAppCannotBeRead() async throws {
    let library = try await library(), app = try #require(library.open("bbbb"))
    try await until { app.question != nil }
    app.answer(try #require(app.question), yes: true)
    try await until { total(app) == "925" }
    library.delete("aaaa")
    #expect(library["bbbb"]?.allowed == [])
    library.close("bbbb")
    let again = try #require(library.open("bbbb"))
    try await until { total(again) == "That app isn't on this phone any more." }
    #expect(again.question == nil)
  }

  /// An app can hold what another one got from a service, so it's as private as that one, even after that one is gone.
  @Test func whatIsPrivateStaysPrivateOneAppFurther() async throws {
    let file = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
    try JSONEncoder().encode([Connector(id: "linear", name: "Linear", url: URL(string: "https://apps.test/mcp")!)]).write(to: file)
    _ = try await library()
    for (id, allowed) in [("aaaa", "linear"), ("bbbb", "app:aaaa")] {
      let record = root.appending(path: "\(id)/app.json")
      guard case .object(var fields) = try JSONDecoder().decode(JSON.self, from: Data(contentsOf: record)) else { return }
      fields["allowedSites"] = .array([.string(allowed)])
      try Data(JSON.object(fields).text.utf8).write(to: record)
    }
    let connectors = Connectors(file: file), library = Library(root: root, connectors: connectors)
    #expect(library.isPrivate("aaaa") && library.isPrivate("bbbb"))
    library.delete("aaaa")
    #expect(library.isPrivate("bbbb"))
    connectors.allowLooking(true, at: "linear")
    #expect(!library.isPrivate("bbbb"))
  }

  /// While it makes one, the agent hears that the other app is there, and sees data someone made up.
  @Test func theAgentWritesAgainstMadeUpData() async throws {
    let library = try await library(), code = budget("aaaa")
    let seer = Listener(["```look\n[{ \"app\": \"aaaa\" }, { \"app\": \"zzzz\" }]\n```", "Done.\n\n```js\n\(code)\n```"])
    let id = library.make("add up my bills", with: seer)
    try await until(within: 20) { library.jobs.isEmpty }
    #expect(library[id]?.name == "Budget")
    #expect(seer.system.contains(#"- "aaaa" is Bills. They asked for: keep track of my bills"#) && !seer.system.contains("\"\(id)\""))
    let answer = try #require(seer.heard.last?.last?.text)
    #expect(answer.contains(#"{"bills":[{"amount":30,"name":"Water"}],"currency":"USD"}"#) && answer.contains("no other app with the id zzzz"))
    #expect(!seer.system.contains("the flat") && !seer.heard.joined().contains { $0.text.contains("the flat") || $0.text.contains("900") })

    // An app with no sample only shows its shape.
    let plain = Neighbor(id: "a", name: "A", request: "", code: bills.replacing("sample:", with: "other:"), state: library.state("aaaa"))
    #expect(await plain.example() == #"{"bills":[{"amount":0,"cost":0,"name":""}],"currency":""}"#)

    // And whoever changes the other app is told that it's being read.
    try await until { library["bbbb"] != nil }
    let app = try #require(library.open("bbbb"))
    try await until { app.question != nil }
    app.answer(try #require(app.question), yes: true)
    let changer = Listener(["Done.\n\n```js\n\(bills)\n```"])
    library.change("aaaa", "bigger", with: changer)
    try await until(within: 20) { library.jobs.isEmpty }
    #expect(changer.heard[0][0].text.contains("Budget reads what this app saves"))
  }

  @Test func theCheckReadsMadeUpData() async {
    let sample = #"{"bills":[{"amount":30}]}"#
    #expect(await Checker.check(code: budget("aaaa"), state: nil, props: .init(apps: ["aaaa": sample])).problems == [])
    let wrong = await Checker.check(code: budget("cccc"), state: nil, props: .init(apps: ["aaaa": sample])).problems
    #expect(wrong == [#"There's no other app with the id "cccc"."#])
    let careless = budget("aaaa").replacing("b.amount, 0)", with: "b.price.usd, 0)").replacing("catch (e) { ui.total = e.message }", with: "finally {}")
    #expect(await Checker.check(code: careless, state: nil, props: .init(apps: ["aaaa": sample])).problems.contains { $0.contains("price") || $0.contains("undefined") })
  }

  /// Both ways round: what it can read could be sent to a site, so either question mentions the other.
  @Test func sitesAndOtherAppsAreMentionedTogether() async throws {
    let other = Neighbor(id: "aaaa", name: "Bills", request: "", code: bills, state: nil)
    let both = "app({ name: \"Ok\", icon: { symbol: \"plus\" }, view: () => Screen(\"Ok\", Button(\"Go\", () => get(\"https://example.com/x\")), Button(\"Read\", () => other(\"aaaa\"))) })"
    let reader = MiniApp(code: both, state: nil, tint: .blue, allowed: ["app:aaaa"], neighbor: { $0 == "aaaa" ? other : nil })
    reader.send(try #require(reader.tree).button("Go"), "tap")
    try await until { reader.question != nil }
    #expect(reader.question?.message.contains("your Bills, so it could send that there") == true)
    let loader = MiniApp(code: both, state: nil, tint: .blue, allowed: ["example.com"], neighbor: { $0 == "aaaa" ? other : nil })
    loader.send(try #require(loader.tree).button("Read"), "tap")
    try await until { loader.question != nil }
    #expect(loader.question?.message.contains("connects to example.com") == true)
  }
}

/// Answers from a list and keeps what it was told.
private nonisolated final class Listener: Agent, @unchecked Sendable {
  let company = "Test", sees = false
  var replies: [String], heard: [[Message]] = [], system = ""
  init(_ replies: [String]) { self.replies = replies }
  func reply(system: String, messages: [Message]) -> AsyncThrowingStream<Piece, Error> {
    self.system = system
    heard.append(messages)
    let text = replies.isEmpty ? "" : replies.removeFirst()
    return AsyncThrowingStream { $0.yield(.text(text)); $0.yield(.finished(raw: nil)); $0.finish() }
  }
}
