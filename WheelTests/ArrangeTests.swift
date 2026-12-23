import Foundation
import Testing
import UIKit
@testable import Wheel

/// A whole reply from Claude Opus 5.6 to "Log my lifts and chart my best sets", sketch included.
private func reply() throws -> String {
  try String(contentsOf: #require(Bundle(for: Marker.self).url(forResource: "lifts-with-sketch", withExtension: "md", subdirectory: "Fixtures")), encoding: .utf8)
}
private final class Marker {}

private let parts = """
app({ name: "Gym", icon: { symbol: "plus", color: "teal" }, state: { on: false }, view: (s) => Screen("Gym", { bottom: Button(s.on ? "Stop" : "Start", { part: "Start", style: "main" }, () => { s.on = !s.on }) }, [
  Section("Today", { part: "Today" }, [Row("Squat"), Link("Bench", { id: "x7" }, () => Screen("Bench", [Card("Best", { part: "Best" }, [Chart({ type: "line", data: [{ x: 1, y: 2 }, { x: 2, y: 3 }] })])]))]),
  Ring({ part: "Goal", value: 1, max: 2, size: 200 }),
  Card("Notes", [Text("hi")]),
]) })
"""

struct SketchTests {
  @Test(arguments: [1, 7, 400]) func aStreamedReplyGivesUpItsSketchAndPartsEarly(size: Int) throws {
    let text = Array(try reply())
    var reader = Reader(), sketchedAt: Int?, codeAt: Int?
    for start in stride(from: 0, to: text.count, by: size) {
      _ = reader.add(String(text[start..<min(start + size, text.count)]))
      if reader.sketch != nil, sketchedAt == nil { sketchedAt = start }
      if reader.writing, codeAt == nil { codeAt = start }
    }
    #expect(try #require(sketchedAt) < text.count / 4)
    #expect(try #require(codeAt) >= sketchedAt!)
    #expect(reader.sketch?.contains("Bench press") == true)
    #expect(reader.parts == ["Lift", "Weight and reps", "When", "No sets yet", "Best set", "Progress", "History", "Getting started", "Today", "Best sets"])
  }

  @Test func theSketchDrawsAndNamesWhatTheAppHas() async throws {
    let (_, code, _) = try #require(Maker.split(try reply()))
    var reader = Reader()
    _ = reader.add(try reply())
    let drawn = try #require(reader.sketch), sketch = try #require(await Sketch.read(drawn))
    #expect(sketch.name == "Lifts" && sketch.symbol == "dumbbell.fill" && sketch.color == "orange")
    #expect(sketch.parts == ["Today", "Best sets", "Best set", "Progress", "History"])
    #expect(Set(sketch.parts).isSubset(of: Reader.parts(in: Substring(code))))
    #expect(await Checker.check(code: code, state: nil).problems == [])
  }

  @Test func theSketchIsNeverTakenForTheApp() {
    #expect(Maker.split("One.\n```sketch\napp({ a: 1 })\n```\n```js\napp({ b: 1 })\n```")?.code == "app({ b: 1 })")
    #expect(Maker.split("Cut off.\n```sketch\napp({ a: 1 })\n```\n```js\napp({") == nil)
  }

  @Test func aBrokenSketchIsIgnored() async {
    #expect(await Sketch.read("app({ name: \"X\", view: () => nope() })") == nil)
    #expect(await Sketch.read("while (true) {}") == nil)
  }

  @Test func theStepsFollowTheReply() {
    let job = Library.Job(id: "a", request: "r", isNew: true)
    func states() -> [String] { job.steps.map { "\($0.name): \($0.state)" } }
    #expect(job.words == "Thinking it through")
    #expect(states() == ["Think it through: doing", "Sketch the screens: waiting", "Write the app: waiting", "Try every button: waiting"])
    job.progress = .init(began: true, writing: true, lines: 40, parts: ["A", "B"], sketch: "s")
    #expect(job.words == "Writing B")
    #expect(states() == ["Think it through: done", "Sketch the screens: done", "A: done", "B: doing", "Write the app: doing", "Try every button: waiting"])
    job.progress.checking = true
    #expect(job.words == "Trying every button" && states().last == "Try every button: doing")
    job.progress.checking = false; job.progress.fixing = 2
    #expect(job.words == "Fixing 2 problems" && states().last == "Fix 2 problems: doing")
  }
}

struct PaceTests {
  @Test func rangesComeFromThisPhoneOnceThereAreEnough() throws {
    let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
    for time in [20.0, 24] { Pace.record(seconds: time, letters: 100, "a", in: defaults) }
    #expect(Pace("a", in: defaults) == Pace())
    for time in [22.0, 30, 400] { Pace.record(seconds: time, letters: 5_000, "a", in: defaults) }
    #expect(Pace("a", in: defaults).seconds == 22...30 && Pace("a", in: defaults).letters == 100...5_000)
    #expect(Pace("b", in: defaults) == Pace())
  }

  @Test func wordsCountDownAndOwnUpWhenItRunsOver() {
    #expect([0, 55, 111, 132, 141].map { Pace().left(after: $0, .init()) } == ["About 1–3 min left", "About 15–85 sec left", "Less than 30 sec left", "A few seconds left", "Taking longer than usual"])
    #expect(Pace.words(70, 145) == "About 1–3 min left" && Pace.words(118, 119) == "About 1–2 min left" && Pace.words(20, 21) == "About 20–25 sec left")
  }

  @Test func aSlowAgentGetsMoreTimeWhateverTheClockSays() {
    let slow = Maker.Progress(began: true, writing: true, letters: 16_000, speed: 50), fast = Maker.Progress(began: true, writing: true, letters: 20_000, speed: 200)
    #expect(Pace().left(after: 65, slow) == "About 1–3 min left")
    #expect(Pace().left(after: 65, fast) == "Less than 20 sec left")
    #expect(Pace().left(after: 65, .init(began: true, letters: 9_000, speed: 50, checking: true)) == "A few seconds left")
  }
}

struct ArrangementTests {
  private func app(_ arrangement: Arrangement = .init(), sketch: Bool = false) -> MiniApp { MiniApp(code: parts, state: nil, tint: .teal, arrangement: arrangement, isSketch: sketch) }
  private func names(_ app: MiniApp) -> [String] { (app.tree?.kids ?? []).map { $0.string("text") ?? $0.kind } }

  @Test func partsMoveHideAndChangeWithoutTouchingTheCode() throws {
    let app = app()
    #expect(names(app) == ["Today", "Ring", "Notes"])
    app.arrange { $0.move("Goal", to: 0, among: ["Today", "Goal", "|Card 1"]) }
    #expect(names(app) == ["Ring", "Today", "Notes"])
    app.arrange { $0.parts["Today"] = .init(hidden: true); $0.parts["Goal"] = .init(size: 1.25) }
    #expect(names(app) == ["Ring", "Notes"])
    #expect(app.tree?.kids.first?.number(Node.scaleMark) == 1.25)
    app.arranging = true
    #expect(names(app) == ["Ring", "Today", "Notes"] && app.tree?.kids[1].isHidden == true)
    app.arranging = false
    app.arrange { $0 = .init() }
    #expect(names(app) == ["Today", "Ring", "Notes"])
  }

  @Test func settingsReachScreensFurtherIn() throws {
    let app = app()
    app.arrange { $0.parts["Best"] = .init(title: .init(was: "Best", now: "Records"), chart: "bar", size: 0.5) }
    app.open(try #require(app.tree?.links.first))
    let card = try #require(app.screens.values.first?.kids.first)
    #expect(card.string("text") == "Records")
    #expect(card.kids.first?.string("type") == "bar" && card.kids.first?.number("height") == 90)
  }

  @Test func aNewTitleGivesWayWhenTheWordsChange() throws {
    let app = app()
    var button: Node? { app.tree?.slots["bottom"]?.first }
    app.rename(try #require(button), "Go")
    #expect(button?.string("text") == "Go")
    app.send(try #require(button), "tap")
    #expect(button?.string("text") == "Stop")
    app.send(try #require(button), "tap")
    #expect(button?.string("text") == "Go")
    app.rename(try #require(button), "")
    #expect(button?.string("text") == "Start" && app.arrangement.parts["Start"]?.title == nil)
  }

  @Test func titlesFromTheSketchSettleOnTheRealWords() throws {
    let sketch = app(sketch: true)
    sketch.rename(try #require(sketch.tree?.slots["bottom"]?.first), "Go")
    #expect(sketch.arrangement.parts["Start"]?.title == .init(was: nil, now: "Go"))
    var kept: Arrangement?
    let real = MiniApp(code: parts.replacing(#""Start", { part"#, with: #""Begin", { part"#).replacing(#"? "Stop" : "Start""#, with: #"? "Stop" : "Begin""#), state: nil, tint: .teal, arrangement: sketch.arrangement, keep: { kept = $0 })
    #expect(real.tree?.slots["bottom"]?.first?.string("text") == "Go")
    #expect(kept?.parts["Start"]?.title == .init(was: "Begin", now: "Go"))
  }

  @Test func aPartThatIsAwayKeepsItsPlace() {
    var arrangement = Arrangement()
    arrangement.move("C", to: 0, among: ["A", "B", "C"])
    #expect(arrangement.order == ["C", "A", "B"])
    arrangement.move("B", to: 0, among: ["C", "B"])
    #expect(arrangement.order == ["B", "A", "C"])
  }

  @Test func theAgentCanLetGoOfAPart() {
    let (code, names) = Arrangement.resets(in: "app({\n  name: \"X\",\n  resetLook: [\"Today\", 'Goal'],\n  view: v })")
    #expect(names == ["Today", "Goal"] && !code.contains("resetLook") && code.contains("name: \"X\",") && code.contains("view: v"))
    var arrangement = Arrangement(order: ["Goal", "Notes", "Today"], parts: ["Goal": .init(hidden: true), "Notes": .init(size: 2)])
    arrangement.forget(names)
    #expect(arrangement == Arrangement(order: ["Notes"], parts: ["Notes": .init(size: 2)]))
  }

  @Test func theAgentHearsWhatWasSetByHand() {
    #expect(Arrangement().brief == nil)
    let brief = Arrangement(name: .init(was: "Gym", now: "Iron"), order: ["Goal", "Today"], parts: ["Goal": .init(hidden: true), "Best": .init(chart: "area", size: 1.4)]).brief
    #expect(brief == "- The app is called \"Iron\".\n- Parts go in this order: \"Goal\", \"Today\".\n- \"Best\" is drawn as an area chart and larger.\n- \"Goal\" is hidden.")
  }
}

struct BenchTests {
  let root = URL.temporaryDirectory.appending(path: "My Apps \(UUID().uuidString)")
  private func made(_ code: String) async -> Maker.Made { Maker.Made(code: code, note: "", checked: await Checker.check(code: code, state: nil)) }

  @Test func whatHappensWhileWaitingGoesWithTheApp() async throws {
    let library = Library(root: root), agent = Script(["Here.\n```js\n\(parts)\n```", "Done.\n```js\n\(parts.replacing("Squat", with: "Row"))\n```"])
    let id = library.make("a gym log", with: agent)
    library.keep(Arrangement(name: .init(was: "Gym", now: "Iron"), color: .init(was: nil, now: "Plum"), order: ["Goal", "Today"]), for: id)
    library.fire(.thrown(1), for: id)
    library.ask(id, "say Row", with: agent)
    let first = try #require(library.jobs[id])
    await first.task?.value
    #expect(first.finished && library.jobs[id] !== first)
    await library.jobs[id]?.task?.value

    let app = try #require(library[id])
    #expect(app.name == "Iron" && app.color == "Plum" && app.pot != nil)
    #expect(app.versions.map(\.request) == ["a gym log", "say Row"])
    #expect(agent.heard.last?.first?.text.contains("called \"Iron\"") == true)
    #expect(library.open(id)?.tree?.kids.first?.kind == "Ring" && library.open(id)?.tree?.string("text") == "Iron")
    #expect(library.picture(of: app)?.size == CGSize(width: 540, height: 540))

    let again = Library(root: root)
    #expect(again[id]?.arrangement == library[id]?.arrangement && again.picture(of: app) != nil)
    again.keep(Arrangement(), for: id)
    #expect(again[id]?.name == "Gym" && again[id]?.color == "teal" && again[id]?.fired == "teal")
    again.delete(id)
  }

  @Test func anIconPickedBeforeTheSketchSurvivesVersionsAndRelaunch() async throws {
    let library = Library(root: root)
    let id = library.make("a gym log", with: Script(["Here.\n```js\n\(parts)\n```"]))
    let job = try #require(library.jobs[id])
    library.choose(.print(.weights, .berry), for: id)
    #expect(job.touched)
    await job.task?.value
    #expect(library[id]?.color == "teal")
    try library.add(await made(parts.replacing("teal", with: "blue")), to: id, request: "blue")
    let again = Library(root: root)
    #expect(again[id]?.icon == .print(.weights, .berry) && again[id]?.color == "blue")
    await again.use(version: 1, of: id)
    #expect(again[id]?.icon == .print(.weights, .berry))
    again.choose(.original, for: id)
    #expect(again[id]?.icon == .original && again[id]?.symbol == "plus")
    again.delete(id)
  }

  @Test func aPrintCanReplacePotteryWithoutLosingThePot() async throws {
    let library = Library(root: root)
    try library.add(await made(parts), to: "gym", request: "a gym log")
    var pot = Pot.shaped(.bottle)
    pot.decorate(.stripes)
    pot.step = .fired
    library.fire(pot, for: "gym")
    let old = try #require(library["gym"])
    #expect(library.picture(of: old) != nil)
    library.choose(.print(.sprout, .sea), for: "gym")
    let again = Library(root: root)
    var app = try #require(again["gym"])
    #expect(app.pot == pot && again.picture(of: app) == nil)
    #expect(app.icon == .print(.sprout, .sea))
    again.choose(.original, for: "gym")
    #expect(again["gym"]?.icon == .original)
    app.chosenIcon = nil // Before icon choices were stored.
    let legacy = try JSONDecoder().decode(AppRecord.self, from: JSONEncoder().encode(app))
    #expect(legacy.icon == .pot && again.picture(of: legacy) != nil)
    again.delete("gym")
  }

  @Test func everySymbolAndColorProducesDistinctShortcutArtwork() throws {
    var app = AppRecord(id: "art", name: "Prints", symbol: "plus", color: "teal")
    var images = Set<Data>()
    for motif in Motif.allCases {
      if let symbol = motif.symbol { #expect(UIImage(systemName: symbol) != nil) }
      for ink in Ink.allCases {
        app.chosenIcon = .print(motif, ink)
        let png = try #require(MiniAppEntity.png(app))
        #expect(UIImage(data: png)?.size == CGSize(width: 360, height: 360))
        images.insert(png)
      }
    }
    #expect(images.count == Motif.allCases.count * Ink.allCases.count)
  }

  @Test func theAgentsNewNameWinsOverAnOldOneByHand() async throws {
    let library = Library(root: root)
    try library.add(await made(parts), to: "abc", request: "a gym log")
    library.keep(Arrangement(name: .init(was: "Gym", now: "Iron")), for: "abc")
    try library.add(await made(parts), to: "abc", request: "bigger ring")
    #expect(library["abc"]?.name == "Iron")
    try library.add(await made(parts.replacing("name: \"Gym\"", with: "name: \"Barbell\"")), to: "abc", request: "call it Barbell")
    #expect(library["abc"]?.name == "Barbell")
    library.delete("abc")
  }

  @Test func appsFromBuild1StillOpen() throws {
    let old = #"{"id":"abc","name":"Water","symbol":"drop.fill","color":"cyan","glance":"3 of 8","created":788000000,"current":1,"versions":[{"id":1,"request":"r","note":"n","date":788000000}],"allowedSites":[]}"#
    let app = try JSONDecoder().decode(AppRecord.self, from: Data(old.utf8))
    #expect(app.name == "Water" && app.arrangement == nil && app.pot == nil)
  }
}

struct ClayTests {
  /// Where a height on the pot's middle line shows on the stage.
  private func seen(_ t: Float, _ pot: Pot) -> Float { Stage.base - Stage.across * t * pot.height + Stage.tilt * pot.radii[Int(t * Float(Pot.last))] }

  @Test func aFingerFindsTheClayUnderIt() throws {
    let pot = Pot.thrown(1)
    for t in [Float(0.25), 0.5, 0.75] { #expect(abs(try #require(pot.touched(x: 0, y: seen(t, pot))) - t) < 0.03) }
    #expect(pot.touched(x: 0, y: 5) == nil && pot.touched(x: 170, y: 200) == nil)
  }

  @Test func aFingerBesideTheClayTakesHoldOfTheNearestWall() throws {
    let pot = Pot.thrown(1), y = Stage.base - Stage.across * 0.5 * pot.height
    #expect(abs(try #require(pot.beside(x: pot.radii[Pot.last / 2] + 15, y: y)) - 0.5) < 0.1)
    #expect(pot.beside(x: 0, y: Stage.base - Stage.across * pot.height) == 1)
    #expect(pot.beside(x: 175, y: y) == nil && pot.beside(x: 0, y: 5) == nil)
    // One that starts too far away takes hold when it gets there.
    let potter = Potter(pot: pot)
    potter.still = true
    potter.press(x: 175, y: y)
    #expect(!potter.canUndo)
    for x in stride(from: Float(165), to: 60, by: -5) { potter.press(x: x, y: y) }
    #expect(potter.canUndo && potter.pot.radii[Pot.last / 2] < pot.radii[Pot.last / 2] - 8)
  }

  @Test func pullingUpMakesItTallerAndPushingOutMakesItWider() {
    var pot = Pot.thrown(0), t: Float = 0.6
    let start = pot
    for _ in 0..<20 { t = pot.press(out: 0, down: -4, at: t) }
    #expect(pot.height > start.height + 40 && pot.open == 1)
    let before = pot, middle = Pot.last / 2
    t = 0.5
    for _ in 0..<8 { t = pot.press(out: 3, down: 0, at: t) }
    #expect(pot.radii[middle] > before.radii[middle] + 8)
    #expect(abs(pot.height - before.height) < 1)
  }

  @Test func wildHandsNeverBreakThePot() {
    var random = SystemRandomNumberGenerator(), pot = Pot.thrown(0), t: Float = 0.5
    for _ in 0..<3_000 { t = pot.press(out: .random(in: -9...9, using: &random), down: .random(in: -9...9, using: &random), at: t) }
    #expect(pot.radii.allSatisfy { (17...122).contains($0) } && pot.walls.allSatisfy { (3.1...16).contains($0) } && (66...Pot.tallest).contains(pot.height) && (0...1).contains(t))
    #expect(pot.rings().allSatisfy { $0.radius.isFinite && $0.height.isFinite && $0.out.isFinite })
  }

  @Test func thePotterUndoesAndRemembers() {
    let potter = Potter()
    potter.still = true
    let lump = potter.pot
    potter.press(x: 0, y: 200); potter.press(x: 0, y: 120); potter.release()
    #expect(potter.worked && potter.canUndo && potter.pot.height > lump.height)
    potter.undo()
    #expect(potter.pot == lump && !potter.canUndo)
    potter.turn(to: .glaze)
    #expect(potter.finished.open == 1)
    potter.press(x: 0, y: 200); potter.release()
    #expect(potter.pot.bands.contains(1))
    potter.turn(to: .fired)
    let height = potter.pot.height
    potter.press(x: 0, y: 200); potter.press(x: 0, y: 120); potter.release()
    #expect(potter.pot.height == height)
  }

  @Test func presetsCanBeReshapedAndUndone() {
    let potter = Potter()
    potter.still = true
    potter.shape(.bowl)
    let bowl = potter.finished
    potter.shape(.bottle)
    #expect(potter.finished.height > bowl.height && potter.finished.open == 1)
    potter.undo()
    #expect(potter.finished == bowl)
    potter.turn(to: .glaze)
    potter.decorate(.stripes)
    let stripes = potter.finished.bands
    #expect(stripes.contains(1))
    potter.decorate(.rim)
    #expect(potter.finished.bands != stripes)
    potter.undo()
    #expect(potter.finished.bands == stripes)
    potter.decorate(.plain)
    #expect(potter.finished.bands.isEmpty)
  }

  @Test func theIconIsAPictureOfThePot() throws {
    let data = try #require(Kiln.shared?.icon(.thrown(1), color: "Jade")), icon = try #require(UIImage(data: data)?.cgImage)
    let pixel = try #require(icon.cropping(to: CGRect(x: 250, y: 300, width: 40, height: 40)))
    var color = [UInt8](repeating: 0, count: 4)
    let pen = try #require(CGContext(data: &color, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    pen.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    #expect(color[1] > color[0] + 25 && color[3] == 255)
  }
}
