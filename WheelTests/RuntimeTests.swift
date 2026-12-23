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

  /// Each works on the first try and goes wrong later.
  @Test(arguments: [
    ("the next day", "appear(s) { if (!s.log.length) s.log.push({ day: day(), n: 0 }) },", #"Text(s.log.find((x) => x.day === day()).n)"#, "undefined is not an object"),
    ("after agreeing", "", #"Button("Clear", () => confirm({ title: "Clear?" }, () => { missing.thing() }))"#, #"Agree to "Clear?""#),
    ("when a timer goes off", "", #"Button("Start", () => { after(30, () => { missing.thing() }) })"#, "A timer"),
    ("when a connection drops", "", #"Button("Load", async () => { s.log = await get("https://example.com") })"#, "The connection dropped"),
    ("once it's reopened", "", #"[Button("Log", () => { s.log.push(new Date()) }), Section(s.log.map((x) => Row(x.toLocaleDateString())))]"#, "s.log[] is a"),
    ("with an empty field", "", #"[TextField("Cost", { bind: [ui, "cost"], keyboard: "decimal" }), Text(parseFloat(ui.cost) * 2)]"#, "NaN"),
  ]) func aMonthFinds(time: String, more: String, children: String, clue: String) async {
    let checked = await Checker.check(code: """
    app({ name: "A", icon: { symbol: "plus" }, state: { log: [] }, ui: { cost: "1" }, \(more) view: (s, ui) => Screen("A", \(children)) })
    """, state: nil)
    #expect(checked.problems.contains { $0.contains(clue) }, "\(time): \(checked.problems)")
  }

  /// A page sends the same things all month, but about what it's showing by then.
  @Test func aMonthUsesThePagesToo() async {
    let code = { (more: String) in Source(script: """
    app({ name: "A", icon: { symbol: "plus" }, state: { items: [{ id: "one", n: 0 }, { id: "two", n: 0 }], taken: 0 }, view: (s) => Screen("A",
      Page("P", { data: { items: s.items }, take({ id }) { const x = s.items.find((x) => x.id === id); x.n++; s.taken++; \(more) } }),
      Button("Swap", () => { s.items = s.items.map(() => ({ id: uid(), n: 0 })); }), Button("Fewer", () => { if (s.items.length > 1) s.items.pop(); })) })
    """, pages: ["P": """
    <div id="all" style="height:120px"></div>
    <script>wheel.show((data) => { all.innerHTML = data.items.map((x) => `<button style="width:80px;height:50px" onclick="wheel.send('take', { id: '${x.id}' })">Take</button>`).join(""); });</script>
    """]).text }
    let fine = await Checker.check(code: code(""), state: nil)
    #expect(fine.problems == [] && fine.doubts == [] && fine.sent.map(\.event).contains("take"))
    // What the page would send by now is a guess, so it's only asked about.
    let broken = await Checker.check(code: code("if (s.taken > 5) missing.thing();"), state: nil)
    #expect(broken.problems == [] && broken.doubts.contains { $0.contains(#""take" from the page "P""#) })
  }

  /// `migrate` runs every time an app opens, so it also gets data it has already moved.
  @Test func aMonthRunsMigrateTwice() async {
    let code = { (test: String) in #"app({ name: "A", icon: { symbol: "plus" }, state: { items: [] }, migrate(s) { s.items = s.items.map((x) => (\#(test) ? { name: x } : x)); return s }, view: (s) => Screen("A", s.items.map((x) => Text(JSON.stringify(x)))) })"# }
    #expect(await Checker.check(code: code("true"), state: #"{"items":["a"]}"#).problems.contains { $0.hasPrefix("migrate changes data that is already in the new shape") })
    #expect(await Checker.check(code: code(#"typeof x === "string""#), state: #"{"items":["a"]}"#).problems == [])
  }

  /// Someone looking at "Loading…" for good can't tell that anything went wrong.
  @Test func aMonthNoticesAScreenThatWaitsForever() async {
    let code = { (after: String) in #"app({ name: "A", icon: { symbol: "plus" }, state: { n: 0 }, ui: { busy: false, bad: false }, view: (s, ui) => Screen("A", Text(ui.busy ? "Loading…" : ui.bad ? "Couldn't load that." : String(s.n)), Button("Load", async () => { ui.busy = true; ui.bad = false; try { s.n = await get("https://example.com"); ui.busy = false } catch { \#(after) } })) })"# }
    #expect(await Checker.check(code: code(""), state: nil).doubts.contains { $0.contains("the screen stays as it was while it waited") })
    let fine = await Checker.check(code: code("ui.busy = false; ui.bad = true"), state: nil)
    #expect(fine.problems == [] && fine.doubts == [])
  }

  /// Nothing is wrong with any of these. Each does something the month could easily get wrong itself.
  @Test(arguments: [
    ("a form that changes as it's filled in", #"""
    const KINDS = { food: "fork.knife", rent: "house" };
    app({ name: "A", icon: { symbol: "plus" }, state: { items: [] }, ui: { name: "", note: "", kind: "food" }, view: (s, ui) => Screen("A", [
      TextField("Name", { bind: [ui, "name"] }), !ui.name && Text("Give it a name first"), TextField("Note", { bind: [ui, "note"] }),
      Picker("Kind", { bind: [ui, "kind"], options: Object.keys(KINDS) }), Text(KINDS[ui.kind].split(".")[0]),
      Button("Add", { disabled: !ui.name }, () => { s.items.push({ id: uid(), name: ui.name, note: ui.note }); ui.name = ""; ui.note = ""; }),
      Section(s.items.map((x) => Row(x.name, { id: x.id, detail: x.note }))) ]) })
    """#),
    ("a small canvas", #"""
    app({ name: "A", icon: { symbol: "plus" }, state: { board: [["", ""], ["", ""]] }, view: (s) => Screen("A", Canvas({ width: 160, height: 160,
      draw(c) { s.board.forEach((row, r) => row.forEach((x, i) => { c.rect(i * 80, r * 80, 76, 76, { fill: x ? "blue" : "gray/15" }); })); },
      tap(p) { s.board[Math.floor(p.y / 80)][Math.floor(p.x / 80)] = "X"; } })) })
    """#),
    ("a sheet on a sheet", #"""
    app({ name: "A", icon: { symbol: "plus" }, state: { trips: [{ id: "a", name: "Rome", bags: [{ id: "b", name: "Blue" }] }] }, ui: { trip: null, bag: null }, view: (s, ui) => Screen("A", [
      Section(s.trips.map((t) => Row(t.name, { id: t.id }, () => { ui.trip = t.id; }))),
      Sheet({ open: !!ui.trip, close: () => { ui.trip = null; } }, () => { const t = s.trips.find((x) => x.id === ui.trip); return Screen(t.name, [
        Section(t.bags.map((b) => Row(b.name, { id: b.id }, () => { ui.bag = b.id; }))), Button("Empty it", () => { t.bags = []; }),
        Sheet({ open: !!ui.bag, close: () => { ui.bag = null; } }, () => { const b = t.bags.find((x) => x.id === ui.bag); return Screen(b.name, TextField("Name", { bind: [b, "name"] })); }) ]); }) ]) })
    """#),
    ("a picker of ids and a time of day", #"""
    app({ name: "A", icon: { symbol: "plus" }, state: { lists: [{ id: "a", name: "Home" }, { id: "b", name: "Work" }], at: "a", mood: 0.5 }, ui: { time: now() }, view: (s, ui) => Screen("A", [
      Picker("List", { bind: [s, "at"], options: s.lists.map((l) => ({ id: l.id, text: l.name })) }), Text(s.lists.find((l) => l.id === s.at).name),
      DatePicker("Starts", { bind: [ui, "time"], show: "time" }), Text(["Night", "Morning", "Afternoon", "Evening"].map((name) => ({ name }))[Math.floor((ui.time - new Date().setHours(0, 0, 0, 0)) / 216e5)].name),
      Slider({ bind: [s, "mood"] }), Text(["Low", "Fine", "Great"].map((name) => ({ name }))[Math.round(s.mood * 2)].name) ]) })
    """#),
    ("a round kept outside the data", #"""
    let round = null;
    app({ name: "A", icon: { symbol: "plus" }, state: { best: 0 }, ui: { level: null }, view: (s, ui) => Screen("A", [
      Text(round ? `Level ${ui.level}` : "Ready"), Button("Play", { disabled: !!round }, () => { round = { left: 3 }; ui.level = 1; }),
      Button("Hit", { disabled: !round }, () => { ui.level += 1; if (--round.left === 0) { s.best = Math.max(s.best, ui.level); round = null; } }) ]) })
    """#),
    ("a board where a square can't be taken twice", #"""
    app({ name: "A", icon: { symbol: "plus" }, state: { board: Array(9).fill(""), turn: "X" }, view: (s) => Screen("A", [
      Grid(s.board.map((x, i) => Button(x || "–", { id: i }, () => { if (s.board[i]) return; s.board[i] = s.turn; s.turn = s.turn === "X" ? "O" : "X"; }))),
      Button("New game", () => { s.board = Array(9).fill(""); }) ]) })
    """#),
    ("two things to note down, one letter apart", #"""
    const FIELDS = [["weight", "Weight"], ["height", "Height"]];
    app({ name: "A", icon: { symbol: "plus" }, state: { visits: [] }, ui: { weight: "", height: "" }, view: (s, ui) => Screen("A", [
      FIELDS.map(([key, name]) => TextField(name, { bind: [ui, key], keyboard: "decimal" })),
      Button("Save", { style: "main" }, () => { const visit = { id: uid() }; for (const [key] of FIELDS) if (ui[key]) visit[key] = ui[key]; s.visits.push(visit); ui.weight = ui.height = ""; }),
      Section(s.visits.map((v) => Row(v.weight ? `Weighs ${v.weight}` : "Not weighed", { id: v.id, detail: v.height ? `${v.height} tall` : "" }))) ]) })
    """#),
    ("a page that offers what can be done now", Source(script: #"""
    app({ name: "A", icon: { symbol: "plus" }, state: { sessions: [] }, view: (s) => Screen("A", Page("P", { data: { running: s.sessions.some((x) => !x.end) },
      start() { s.sessions.push({ id: uid(), end: null }); }, stop() { s.sessions.find((x) => !x.end).end = now(); } })) })
    """#, pages: ["P": """
    <button id="go" style="width:120px;height:60px">Go</button>
    <script>let on; wheel.show((data) => { on = data.running; go.textContent = on ? "Stop" : "Start"; }); go.onclick = () => wheel.send(on ? "stop" : "start");</script>
    """]).text),
  ]) func aMonthLeavesGoodAppsAlone(what: String, code: String) async {
    let checked = await Checker.check(code: code, state: nil)
    #expect(checked.problems == [] && checked.doubts == [], "\(what)")
  }

  /// An app that hangs can't be asked anything more, but what it did wrong before that still counts.
  @Test func aMonthKeepsWhatItFoundBeforeAnAppHangs() async {
    let found = await Month.live(code: #"app({ name: "A", icon: { symbol: "plus" }, state: { n: 0 }, view: (s) => Screen("A", Text(`${s.nope}`), Button("Add", () => { s.n += 1; if (s.n > 9) while (true) {} })) })"#, state: nil)
    #expect(found.first?.what == "Text shows undefined" && found.last?.what.contains("stopped responding") == true && found.last?.trail.isEmpty == false)
  }

  /// An app's own names are its business.
  @Test func anAppCanUseTheSameNamesAsTheMonth() async {
    let checked = await Checker.check(code: #"let day = 3, page = 1, look = 2, s = 4; function turn() { return 0 } function report() { return "" } function show() {} app({ name: "A", icon: { symbol: "plus" }, state: { n: 0 }, view: (s) => Screen("A", Text(s.n + turn() + day), Button("Add", () => { s.n += 1; if (s.n > 2) missing.thing(); })) })"#, state: nil)
    #expect(checked.problems.count == 1 && checked.problems[0].contains("missing"))
  }

  @Test(arguments: [
    ("a misspelled name", #"Button("Add", () => { s.count = 1; s.itms = [] })"#, "s.itms"),
    ("a button that does nothing", #"Button("Add", () => { s.items.slice() })"#, "never does anything"),
  ]) func aMonthDoubts(what: String, child: String, clue: String) async {
    let checked = await Checker.check(code: #"app({ name: "A", icon: { symbol: "plus" }, state: { items: [], count: 0 }, view: (s) => Screen("A", \#(child)) })"#, state: nil)
    #expect(checked.problems == [])
    #expect(checked.doubts.contains { $0.contains(clue) }, "\(what): \(checked.doubts)")
  }

  /// Weights are rounded each time the unit changes, so they drift.
  @Test func aMonthFindsTheDriftInLifts() async throws {
    #expect(await Checker.check(code: try fixture("lifts"), state: nil).doubts.contains { $0.contains(#""Switch to kilograms" and then pressing it again doesn't undo it"#) })
    for name in fixtures where name != "lifts" { #expect(await Checker.check(code: try fixture(name), state: nil).doubts == [], "\(name)") }
  }

  @Test func anEmptyListIsNeverReordered() async {
    let code = """
    app({
      name: "Plants", icon: { symbol: "leaf.fill" }, state: { plants: [] },
      view: (s) => Screen("Plants", [
        Button("Add", () => { s.plants.push({ id: uid(), name: "Fern" }); }),
        Section("All", { move: ({ from, to }) => { const [p] = s.plants.splice(from, 1); s.plants.splice(to, 0, p); } },
          s.plants.map((p) => Row(p.name, { id: p.id, remove: () => { s.plants = s.plants.filter((x) => x.id !== p.id); } }))),
      ]),
    })
    """
    let found = await Checker.check(code: code, state: nil)
    #expect(found.problems == [] && found.doubts == [])
  }

  /// A developer's list can say "undefined" without anything being wrong.
  @Test func aMonthTrustsThePersonsOwnWords() async {
    let code = #"app({ name: "A", icon: { symbol: "plus" }, state: { items: [] }, view: (s) => Screen("A", Section(s.items.map((x) => Row(x, { id: x })))) })"#
    #expect(await Checker.check(code: code, state: #"{"items":["undefined is not a function"]}"#).problems == [])
  }

  @Test func appsCannotReachTheHostDirectly() async {
    let checked = await Checker.check(code: #"app({ name: "A", icon: { symbol: "plus" }, view: () => Screen("A", Text([typeof __host, typeof __wheel, typeof __month, typeof fetch].every((x) => x === "undefined") ? "Out of reach" : missing.thing())) })"#, state: nil)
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
