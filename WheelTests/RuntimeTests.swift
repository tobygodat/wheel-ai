import Foundation
import Testing
@testable import Wheel

/// Apps written by Claude Opus 5.6 from `prompt.md`, saved exactly as they came back.
nonisolated let fixtures = ["brick", "cards", "drums", "focus", "lifts", "plants", "snake", "split"]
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

  /// SwiftUI drops the keyboard from a field whose id changes, whatever `keepFocus` says.
  @Test func aFieldStaysItselfWhenTheListAboveItGrows() throws {
    let app = MiniApp(code: """
    app({ name: "Friends", state: { names: ["Ana"] }, ui: { name: "" }, view: (s, ui) => Screen("Friends", Section(
      s.names.map((n) => Row(n, { id: n })),
      TextField("Add a person", { bind: [ui, "name"], keepFocus: true, submit: () => { s.names.push(ui.name); ui.name = ""; } }))) })
    """, state: nil, tint: .blue)
    let field = try #require(app.tree?.first { $0.kind == "TextField" })
    app.send(field, "change", .string("Max"))
    app.send(field, "submit", .string("Max"))
    #expect(app.tree?.first { $0.string("text") == "Max" } != nil)
    #expect(app.tree?.first { $0.kind == "TextField" }?.id == field.id)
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
    // The app carries on in a new engine. The second time in a row, it's given up on.
    #expect(app.problem == nil && app.question?.title == "Something went wrong" && app.question?.message == "What you've saved is still there.")
    app.answer(try #require(app.question), yes: false)
    app.send(try #require(app.tree).button("Go"), "tap")
    #expect(app.problem?.message.contains("stopped responding") == true)
  }

  /// Everything a handler can leave half done before it breaks.
  private static let fragile = """
  app({ name: "Fragile", icon: { symbol: "plus" }, state: { people: { b: 1, a: 2 }, list: [1, 2] }, ui: { open: false, typed: "" },
    view: (s, ui) => Screen("Fragile", Text(JSON.stringify([s, ui])),
      Button("Type", () => { ui.typed = "Max"; ui.stop = () => {}; ui.open = true; }),
      Button("Add", () => { s.list.push(3); }),
      Button("Half", () => { delete s.people.b; s.list.length = 0; s.more = {}; ui.typed = ""; ui.open = false; s.gone.push(1); }),
      Button("Undrawable", () => { s.people = null; }),
      Button("Later", async () => { ui.typed = "waiting"; await get("https://a.example/x").catch(() => {}); s.list.push(9); s.gone.push(1); }),
      Button("Ask", () => confirm({ title: "Sure?" }, () => { s.list.push(9); ui.typed = ""; s.gone.push(1); })),
      Button("Tick", () => every(0.05, () => { s.list.push(9); s.gone.push(1); })),
      Section(Object.keys(s.people).map((p) => Row(p, { id: p }))),
      Link("Broken", () => Screen("Broken", Text(s.gone.x)))) })
  """

  @Test(arguments: ["Half", "Undrawable"]) func aTapThatBreaksChangesNothing(button: String) throws {
    var saved: [String] = []
    let app = MiniApp(code: Self.fragile, state: nil, tint: .blue, save: { state, _ in if let state { saved.append(state) } }), shown = { app.tree?.first { $0.kind == "Text" }?.string("text") }
    app.send(try #require(app.tree).button("Type"), "tap")
    let before = shown(), tree = app.tree, count = saved.count
    #expect(before == #"[{"people":{"b":1,"a":2},"list":[1,2]},{"open":true,"typed":"Max"}]"#)
    for _ in 0..<2 {
      app.send(try #require(app.tree).button(button), "tap")
      #expect(app.problem == nil && app.tree == tree && shown() == before && saved.count == count)
      #expect(app.question?.title == "That didn't work" && app.question?.message == "Everything is the way it was before.")
      app.answer(try #require(app.question), yes: false)
      #expect(app.fixing == nil)
    }
    // The buttons on that screen still work, on the same data.
    app.send(try #require(app.tree).button("Add"), "tap")
    #expect(shown()?.contains("[1,2,3]") == true && saved.count == count + 1)
    app.send(try #require(app.tree).button(button), "tap")
    app.answer(try #require(app.question), yes: true)
    #expect(app.fixing?.message.contains("TypeError") == true)
  }

  /// `ui` often points at something in the data, such as the item that's open. After a failed tap it still has to be that one.
  @Test func whatWasOpenIsStillTheSameThing() async throws {
    let app = MiniApp(code: """
    app({ name: "A", icon: { symbol: "plus" }, state: { items: [{ name: "Milk", n: 0 }, { name: "Eggs", n: 0 }] }, ui: { ticks: 0 },
      view: (s, ui) => Screen("A", Text(JSON.stringify(s.items)), Text(ui.open ? ui.open.name + ui.open.n : "none"), Text(ui.ticks),
        Button("Open", () => { ui.open = s.items[0]; ui.stop = every(0.05, () => { ui.ticks++; }); }),
        Button("More", () => { ui.open.n++; }),
        Button("Next", () => { ui.open = s.items[1]; ui.stop(); every(0.05, () => { ui.late = true; ui.ticks += 1000; }); s.gone.x = 1; }),
        Button("Done", () => { s.items.shift(); ui.open = null; s.gone.x = 1; })) })
    """, state: nil, tint: .blue), text = { (i: Int) in app.tree?.all("Text")[i].string("text") ?? "" }
    app.send(try #require(app.tree).button("Open"), "tap")
    for (step, button) in ["Next", "Done", "Next"].enumerated() {
      app.send(try #require(app.tree).button(button), "tap")
      app.answer(try #require(app.question), yes: false)
      #expect(app.problem == nil && text(1) == "Milk\(step)" && text(0).contains("Eggs"))
      // Still the one in the data, so what's done to it is kept.
      app.send(try #require(app.tree).button("More"), "tap")
      #expect(text(0) == #"[{"name":"Milk","n":\#(step + 1)},{"name":"Eggs","n":0}]"#)
    }
    // The timer the failed tap stopped is running again, and the ones it started aren't.
    let ticks = Double(text(2)) ?? 0
    try await until { (Double(text(2)) ?? 0) > ticks + 3 }
    #expect((Double(text(2)) ?? 0) < 1000)
  }

  /// New code waits for a sheet to close. When closing it is what fails, that would be forever.
  @Test func aSheetThatWillNotCloseIsNoTrap() async throws {
    let code = """
      app({ name: "A", icon: { symbol: "plus" }, state: { n: 0 }, view: (s, ui) => Screen("A", Text(s.n), Button("Open", () => { ui.open = true; }),
        Sheet({ open: !!ui.open, close: () => { s.n++; s.gone.x = 1; ui.open = false; } }, () => Text("In here"))) })
      """, fixed = code.replacing("s.gone.x = 1; ", with: "")
    let app = MiniApp(code: code, state: nil, tint: .blue), close = { app.send(try #require(app.tree?.all("Sheet").first), "close") }
    app.send(try #require(app.tree).button("Open"), "tap")
    try close()
    app.answer(try #require(app.question), yes: false)
    #expect(app.openSheets.count == 1 && app.state == #"{"n":0}"#)
    app.replace(code: fixed)
    #expect(app.code == code)
    try close()
    try await until { app.code == fixed }
    #expect(app.openSheets.isEmpty && app.question == nil && app.state == #"{"n":0}"#)

    app.replace(code: code)
    app.send(try #require(app.tree).button("Open"), "tap")
    app.restart()
    #expect(app.openSheets.isEmpty)
  }

  @Test func aScreenThatCannotBeDrawnDoesNotOpen() throws {
    let app = MiniApp(code: Self.fragile, state: nil, tint: .blue)
    app.open(try #require(app.tree?.first { $0.kind == "Link" }))
    #expect(app.problem == nil && app.paths["root"] == [] && app.screens.isEmpty && app.question?.title == "That didn't work")
    app.send(try #require(app.tree).button("Add"), "tap")
    #expect(app.tree?.first { $0.kind == "Text" }?.string("text")?.contains("[1,2,3]") == true)
  }

  @Test func whatBreaksAfterAWaitKeepsTheApp() async throws {
    let app = MiniApp(code: Self.fragile, state: nil, tint: .blue), shown = { app.tree?.first { $0.kind == "Text" }?.string("text") }
    app.send(try #require(app.tree).button("Later"), "tap")
    try await until { app.question != nil }
    app.answer(try #require(app.question), yes: false)
    try await until { app.question != nil }
    #expect(app.question?.title == "Something went wrong" && app.problem == nil)
    // What it had changed since the wait is gone. What the person sees stays.
    #expect(shown() == #"[{"people":{"b":1,"a":2},"list":[1,2]},{"open":false,"typed":"waiting"}]"#)

    let other = MiniApp(code: Self.fragile, state: nil, tint: .blue)
    other.send(try #require(other.tree).button("Type"), "tap")
    let before = other.tree
    other.send(try #require(other.tree).button("Ask"), "tap")
    try await until { other.question != nil }
    other.answer(try #require(other.question), yes: true)
    #expect(other.question?.title == "That didn't work" && other.tree == before)
  }

  @Test func aTimerThatBreaksStopsAndIsToldOnce() async throws {
    let app = MiniApp(code: Self.fragile, state: nil, tint: .blue)
    app.send(try #require(app.tree).button("Tick"), "tap")
    try await until { app.question != nil }
    #expect(app.question?.title == "Something went wrong" && app.problem == nil)
    app.answer(try #require(app.question), yes: false)
    try await Task.sleep(for: .milliseconds(300))
    #expect(app.question == nil && app.tree?.first { $0.kind == "Text" }?.string("text")?.contains("9") == false)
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

  /// Each hides a button that breaks somewhere the check has to work to reach.
  @Test(arguments: [
    ("past other buttons", #"[Button("One", () => {}), Button("Two", () => {}), Button("Three", () => {}), Link("More", () => Screen("More", Button("Break", broken)))]"#),
    ("in a sheet", #"[Button("Add", () => { ui.open = true }), Sheet({ open: ui.open, close: () => { ui.open = false } }, () => Screen("New", Button("Break", broken)))]"#),
    ("on something just made", #"[Button("Add", () => { s.items.push({ id: uid() }) }), Section(s.items.map((x) => Row("Item", { id: x.id }, Button("Break", broken))))]"#),
    ("after a form is saved", #"[TextField("Name", { bind: [ui, "name"] }), Button("Save", { disabled: !ui.name }, () => { s.items.push({ id: uid(), name: ui.name }); ui.name = "" }), Section(s.items.map((x) => Link(x.name, { id: x.id }, () => Screen(x.name, Button("Break", broken)))))]"#),
    ("where another button was", #"[s.items.length ? Button("Break", broken) : Button("Add", () => { s.items.push(1) })]"#),
  ]) func theCheckReaches(place: String, children: String) async {
    let checked = await Checker.check(code: """
    const broken = () => { missing.thing() };
    app({ name: "A", icon: { symbol: "plus" }, state: { items: [] }, ui: { open: false, name: "" }, view: (s, ui) => Screen("A", \(children)) })
    """, state: nil)
    #expect(checked.problems.contains { $0.contains("Break") }, "\(place): \(checked.problems)")
  }

  @Test(arguments: [("haptic(before", "Log set"), ("haptic(\"success\")", "Dumbbell press")]) func theCheckWorksTheWholeLiftsApp(line: String, control: String) async throws {
    let code = try fixture("lifts")
    try #require(code.contains(line))
    let checked = await Checker.check(code: code.replacing(line, with: "missing.thing(); \(line)"), state: nil)
    #expect(checked.problems.contains { $0.contains(control) }, "\(checked.problems)")
  }

  @Test func theCheckLeavesDisabledButtonsAlone() async {
    let checked = await Checker.check(code: #"app({ name: "A", icon: { symbol: "plus" }, state: { pick: null }, view: (s) => Screen("A", Button("Go", { disabled: !s.pick }, () => { s.pick.count += 1 })) })"#, state: nil)
    #expect(checked.problems == [])
  }

  /// Every tap makes a longer list with new screens in it, so there is always more to try. Slow drawing must
  /// not make the check run on until the app looks stuck.
  @Test(.timeLimit(.minutes(1)), arguments: [0, 30]) func theCheckStopsOnAnAppWithNoEnd(milliseconds: Int) async {
    let started = ContinuousClock.now
    let checked = await Checker.check(code: """
    const page = (s, n) => Screen(`Page ${n}`, [Button(`Add ${s.items.length}`, () => { for (let i = 0; i < 50; i++) s.items.push(uid()) }),
      Section(s.items.map((id) => Link(id, { id }, () => page(s, n + 1))))]);
    app({ name: "A", icon: { symbol: "plus" }, state: { items: [] }, view(s) { const start = Date.now(); while (Date.now() - start < \(milliseconds)) {} return page(s, 0) } })
    """, state: nil)
    #expect(checked.problems == [])
    #expect(ContinuousClock.now - started < .seconds(4))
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

func until(within seconds: Int = 5, _ test: () -> Bool) async throws {
  for _ in 0..<seconds * 100 where !test() { try await Task.sleep(for: .milliseconds(10)) }
  try #require(test())
}
