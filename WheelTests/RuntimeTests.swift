import Foundation
import Testing
@testable import Wheel

/// Apps written by Claude Opus 5.6 from `prompt.md`, saved exactly as they came back.
nonisolated let fixtures = ["brick", "focus", "lifts", "plants", "split"]
func fixture(_ name: String) throws -> String {
  try String(contentsOf: #require(Bundle(for: Marker.self).url(forResource: name, withExtension: "js", subdirectory: "Fixtures")), encoding: .utf8)
}
private final class Marker {}

let counter = """
app({ name: "Counter", icon: { symbol: "plus", color: "teal" }, state: { n: 0 }, glance: (s) => `${s.n} so far`,
  view: (s, ui) => Screen("Counter",
    Text(s.n),
    Button("Add", () => { s.n += 1 }),
    Button("Clear", () => confirm({ title: "Clear?", action: "Clear", destructive: true }, () => { s.n = 0 })),
    Button("Load", async () => { s.n = (await get("https://example.com/n.json")).n })) })
"""

extension Node {
  func first(_ test: (Node) -> Bool) -> Node? {
    if test(self) { return self }
    for kid in kids + slots.values.joined() { if let found = kid.first(test) { return found } }
    return nil
  }
  func button(_ text: String) throws -> Node { try #require(first { $0.kind == "Button" && $0.string("text") == text }) }
}

struct RuntimeTests {
  @Test(arguments: fixtures) func generatedAppsPassTheCheck(name: String) async throws {
    let checked = await Checker.check(code: try fixture(name), state: nil)
    #expect(checked.problems == [])
    #expect(!checked.name.isEmpty && !checked.symbol.isEmpty)
  }

  @Test(arguments: fixtures) func generatedAppsDraw(name: String) throws {
    let app = MiniApp(code: try fixture(name), state: nil, tint: .blue)
    #expect(app.problem == nil)
    #expect(try #require(app.tree).kids.isEmpty == false)
  }

  @Test func aTapChangesTheDataAndSavesIt() throws {
    var saved: String?, glance: String?
    let app = MiniApp(code: counter, state: nil, tint: .teal) { state, line in if let state { saved = state }; if let line { glance = line } }
    app.send(try #require(app.tree).first { $0.string("text") == "Add" }!, "tap")
    #expect(app.tree?.first { $0.kind == "Text" }?.string("text") == "1")
    #expect(saved == #"{"n":1}"#)
    #expect(glance == "1 so far")
  }

  @Test func dataSurvivesNewCode() throws {
    let app = MiniApp(code: counter, state: #"{"n":41}"#, tint: .teal)
    app.replace(code: """
    app({ name: "Counter", state: { n: 0, goal: 50 }, migrate: (s) => { s.n += 1; return s }, view: (s) => Screen("Counter", Text(`${s.n} of ${s.goal}`)) })
    """)
    #expect(app.tree?.first { $0.kind == "Text" }?.string("text") == "42 of 50")
  }

  @Test func confirmWaitsForAnAnswer() async throws {
    let app = MiniApp(code: counter, state: #"{"n":3}"#, tint: .teal)
    app.send(try #require(app.tree).button("Clear"), "tap")
    try await until { app.question != nil }
    app.answer(try #require(app.question), yes: false)
    #expect(app.tree?.first { $0.kind == "Text" }?.string("text") == "3")
    app.send(try #require(app.tree).button("Clear"), "tap")
    try await until { app.question != nil }
    app.answer(try #require(app.question), yes: true)
    #expect(app.tree?.first { $0.kind == "Text" }?.string("text") == "0")
  }

  @Test func aNewSiteNeedsPermission() async throws {
    let app = MiniApp(code: counter, state: nil, tint: .teal)
    app.send(try #require(app.tree).button("Load"), "tap")
    try await until { app.question != nil }
    #expect(app.question?.title == "Connect to example.com?")
  }

  @Test func questionsWaitTheirTurn() async throws {
    let app = MiniApp(code: """
    app({ name: "Two", icon: { symbol: "cloud", color: "blue" }, state: { log: [] },
      appear(s) { for (const url of ["https://a.example/1", "https://b.example/1", "https://a.example/2"]) get(url).catch(() => { s.log.push(url); }); },
      view: (s) => Screen("Two", Text(s.log.length)) })
    """, state: nil, tint: .blue)
    try await until { app.question != nil }
    #expect(app.question?.title == "Connect to a.example?")
    app.answer(try #require(app.question), yes: false)
    // Saying no once covers both requests to the first site, then the second site gets asked about.
    #expect(app.tree?.first { $0.kind == "Text" }?.string("text") == "2")
    #expect(app.question?.title == "Connect to b.example?")
    app.answer(try #require(app.question), yes: false)
    #expect(app.tree?.first { $0.kind == "Text" }?.string("text") == "3")
    #expect(app.question == nil)
  }

  @Test func screensOpenAndClose() throws {
    let app = MiniApp(code: """
    app({ name: "Notes", state: { notes: ["Milk", "Eggs"] }, view: (s) => Screen("Notes", Section(s.notes.map((n, i) =>
      Link(n, () => Screen(n, Button("Delete", () => { s.notes.splice(i, 1); back() })))))) })
    """, state: nil, tint: .blue)
    let link = try #require(app.tree?.first { $0.kind == "Link" && $0.string("text") == "Eggs" })
    app.setPath([link.id], in: "root")
    let screen = try #require(app.screens[link.id])
    app.send(try screen.button("Delete"), "tap")
    #expect(app.paths["root"] == [])
    #expect(app.tree?.first { $0.string("text") == "Eggs" } == nil)
  }

  @Test(.timeLimit(.minutes(1))) func anEndlessLoopIsStopped() throws {
    let app = MiniApp(code: #"app({ name: "Spin", view: (s) => Screen("Spin", Button("Go", () => { while (true) {} })) })"#, state: nil, tint: .blue)
    app.send(try #require(app.tree).button("Go"), "tap")
    #expect(app.problem?.message.contains("stopped responding") == true)
  }

  @Test(arguments: [
    (#"app({ name: "A", icon: { symbol: "plus" }, view: (s) => Screen("A", Button("Break", () => { s.missing.push(1) })) })"#, "Break"),
    (#"app({ name: "A", icon: { symbol: "definitely.not.real" }, view: (s) => Screen("A") })"#, "definitely.not.real"),
    ("const x = 1", "never called app"),
    ("app({ name: ", "SyntaxError"),
  ]) func theCheckCatches(code: String, clue: String) async {
    let checked = await Checker.check(code: code, state: nil)
    #expect(checked.problems.contains { $0.contains(clue) }, "\(checked.problems)")
  }

  @Test func appsCannotReachTheHostDirectly() async {
    let checked = await Checker.check(code: #"app({ name: "A", icon: { symbol: "plus" }, view: () => Screen("A", Text([typeof __host, typeof __wheel, typeof fetch, typeof XMLHttpRequest].join())) })"#, state: nil)
    #expect(checked.problems == [])
    let app = MiniApp(code: #"app({ name: "A", view: () => Screen("A", Text([typeof __host, typeof __wheel, typeof fetch, typeof XMLHttpRequest].join())) })"#, state: nil, tint: .blue)
    #expect(app.tree?.first { $0.kind == "Text" }?.string("text") == "undefined,undefined,undefined,undefined")
  }

  @Test func colorsWithoutAValueAreNothing() {
    #expect(Palette.color(nil) == nil)
    #expect(Palette.color(.string("nonsense")) == nil)
    #expect(Palette.color(.string("#ff0000")) != nil)
  }
}

func until(_ test: () -> Bool) async throws {
  for _ in 0..<200 where !test() { try await Task.sleep(for: .milliseconds(10)) }
  try #require(test())
}
