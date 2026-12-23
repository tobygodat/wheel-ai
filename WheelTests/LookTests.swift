import SwiftUI
import Testing
@testable import Wheel

private func reply(_ code: String, _ words: String = "Here you go.") -> String { "\(words)\n\n```js\n\(code)\n```" }

/// A list with a sheet and a screen behind each row, and data to show it with.
private let shelf = """
app({ name: "Shelf", icon: { symbol: "books.vertical", color: "indigo" }, state: { books: [] }, ui: { adding: false },
  sample: () => ({ books: Array.from({ length: 30 }, (_, i) => ({ id: "b" + i, title: "Book " + (i + 1) })) }),
  view: (s, ui) => Screen("Shelf", { toolbar: [Button("Add", { symbol: "plus" }, () => { ui.adding = true; })] }, [
    s.books.length === 0 && Text("Add the first book."),
    ...s.books.map((b) => Link(b.title, { id: b.id }, () => Screen(b.title, Text("By nobody yet")))),
    Sheet({ open: ui.adding, close: () => { ui.adding = false; } }, () => Screen("New book", Text("Title"))),
  ]) })
"""

struct SampleTests {
  @Test func theAppIsAlsoTriedWithItsSample() async {
    let code = shelf.replacing("Text(\"By nobody yet\")", with: "Text(b.author.name)")
    // With no books there's no row to press, so only the sample finds this.
    #expect(await Checker.check(code: code.replacing("sample:", with: "unused:"), state: nil).problems == [])
    let problems = await Checker.check(code: code, state: nil).problems
    #expect(!problems.isEmpty && problems.allSatisfy { $0.hasPrefix("With your sample data: ") })
    // The person's own data comes before the sample.
    #expect(await Checker.check(code: code, state: #"{"books":[]}"#).problems == [])
  }

  @Test func aSampleThatIsNotDataIsAProblem() async {
    let problems = await Checker.check(code: shelf.replacing("sample: () => ({ books: Array.from({ length: 30 }, (_, i) => ({ id: \"b\" + i, title: \"Book \" + (i + 1) })) })", with: "sample: () => 3"), state: nil).problems
    #expect(problems.count == 1 && problems[0].contains("sample() must return data in the shape of state"))
  }

  @Test func thePersonNeverSeesTheSample() throws {
    let app = MiniApp(code: shelf, state: nil, tint: .indigo)
    #expect(app.tree?.all("Link").isEmpty == true)
    #expect(app.tree?.all("Text").first?.string("text") == "Add the first book.")
  }

  /// Drawing it used to crash wheel.ai, and nothing looked wrong with the code.
  @Test func tabsThatDependOnTheDataAreCaught() async throws {
    let code = "app({ name: \"Trips\", icon: { symbol: \"map\" }, state: { trips: [] }, view: (s) => Tabs(s.trips.map((t) => Tab(t.name, { symbol: \"map\" }, Screen(t.name)))) })"
    let problems = await Checker.check(code: code, state: nil).problems
    #expect(problems.count == 1 && problems[0].hasPrefix("Tabs has no Tab in it"))
    #expect(MiniApp(code: code, state: nil, tint: .blue).isDrawn)
  }

  @Test func eachKindOfScreenIsOpenedOnce() async throws {
    let used = try #require(await Checker.check(code: shelf, state: nil).used)
    #expect(used.screens.sorted() == ["Book 1", "New book"])
    let sheet = try used.engine.reopen(1 + (used.screens.firstIndex(of: "New book") ?? 0))
    #expect(sheet.screens.values.map { $0.string("text") } == ["New book"])
    #expect(try used.engine.reopen(0).screens.isEmpty)
  }
}

@Suite(.serialized) struct CameraTests {
  @Test func everyScreenIsInThePictures() async throws {
    let checked = await Checker.check(code: shelf, state: nil)
    let pictures = await Camera.shoot(shelf, fresh: checked.fresh, used: checked.used)
    #expect(pictures.map(\.title) == ["In use", "In use, scrolled to the end", "In use, in dark mode", "“Book 1”, a screen it opens", "“New book”, a screen it opens", "The first time it's opened"])
    #expect(Set(pictures.map(\.jpeg)).count == pictures.count)
    let light = try brightness(pictures[0]), dark = try brightness(pictures[2])
    #expect(light > 0.8 && dark < 0.3)
    // In any other range the agent would see duller colors than the person does.
    #expect(UIImage(data: pictures[0].jpeg)?.cgImage?.colorSpace?.name == CGColorSpace.sRGB)
    // The hidden windows are gone again.
    #expect(UIApplication.shared.connectedScenes.flatMap { ($0 as? UIWindowScene)?.windows ?? [] }.allSatisfy { $0.windowLevel >= .normal || $0.isHidden })
  }

  /// The first picture is how the person will see it. The other look has to say which one it is.
  @Test func aPhoneThatIsDarkHasALightPictureToo() async throws {
    let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
    scene.traitOverrides.userInterfaceStyle = .dark
    defer { scene.traitOverrides.remove(UITraitUserInterfaceStyle.self) }
    let checked = await Checker.check(code: shelf, state: nil)
    let pictures = await Camera.shoot(shelf, fresh: nil, used: checked.used), light = try #require(pictures.first { $0.title == "In use, in light mode" })
    #expect(!pictures.contains { $0.title.contains("dark") })
    #expect(try brightness(pictures[0]) < 0.3 && brightness(light) > 0.8)
  }

  /// It's up when the request was just typed, and belongs to the composer.
  @Test func aKeyboardThatIsUpLeavesNoGap() async throws {
    let code = shelf.replacing("ui: { adding", with: "theme: { background: \"#204080\", mode: \"dark\" }, ui: { adding")
      .replacing("Screen(\"New book\", ", with: "Screen(\"New book\", { bottom: Button(\"Save\", () => {}) }, ")
    let window = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.windowLevel == .normal })
    let field = UITextField(frame: CGRect(x: 0, y: 80, width: 200, height: 40))
    window.addSubview(field)
    defer { field.resignFirstResponder(); field.removeFromSuperview() }
    var isUp = false
    let watch = NotificationCenter.default.addObserver(forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { isUp = true } }
    defer { NotificationCenter.default.removeObserver(watch) }
    #expect(field.becomeFirstResponder())
    for _ in 0..<100 where !isUp { try await Task.sleep(for: .milliseconds(50)) }
    try #require(isUp, "This simulator is set to use the Mac's keyboard, so there's nothing to test.")
    let checked = await Checker.check(code: code, state: nil)
    let pictures = await Camera.shoot(code, fresh: nil, used: checked.used)
    #expect(pictures.count > 2)
    // Just above the bottom edge, beside the home indicator, there's only the app's own color.
    for picture in pictures { #expect(try color(picture, x: 0.03, y: 0.99).map { Int($0) / 24 } == [0x20, 0x40, 0x80].map { $0 / 24 }, "\(picture.title)") }
  }

  @Test func anAppWithOneLookHasNoDarkPicture() async throws {
    let code = shelf.replacing("ui: { adding", with: "theme: { mode: \"dark\" }, ui: { adding")
    let checked = await Checker.check(code: code, state: nil)
    #expect(await Camera.shoot(code, fresh: checked.fresh, used: nil).map(\.title) == ["The first time it's opened"])
  }

  /// The red, green and blue at a place given as shares of the picture.
  private func color(_ picture: Picture, x: Double, y: Double) throws -> [UInt8] {
    let image = try #require(UIImage(data: picture.jpeg)?.cgImage)
    let spot = try #require(image.cropping(to: CGRect(x: Double(image.width) * x, y: Double(image.height) * y, width: 1, height: 1)))
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(spot, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return Array(pixel.prefix(3))
  }

  /// How light it is on average, from 0 to 1.
  private func brightness(_ picture: Picture) throws -> Double {
    let image = try #require(UIImage(data: picture.jpeg)?.cgImage)
    var gray = [UInt8](repeating: 0, count: 400)
    let context = try #require(CGContext(data: &gray, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 20, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
    context.draw(image, in: CGRect(x: 0, y: 0, width: 20, height: 20))
    return gray.reduce(0) { $0 + Double($1) } / 400 / 255
  }
}

/// Answers from a list, and can fail or be blind.
private nonisolated final class Judge: Agent, @unchecked Sendable {
  let company = "Test"
  var replies: [Result<String, AgentError>], heard: [[Message]] = [], sees = true, canBeShut = true
  init(_ replies: [Result<String, AgentError>]) { self.replies = replies }
  func shut() { if canBeShut { sees = false } }
  func reply(system: String, messages: [Message]) -> AsyncThrowingStream<Piece, Error> {
    heard.append(messages)
    let next = replies.removeFirst()
    return AsyncThrowingStream { out in
      switch next {
      case .success(let text): out.yield(.text(text)); out.yield(.finished(raw: nil)); out.finish()
      case .failure(let error): out.finish(throwing: error)
      }
    }
  }
}

struct SittingTests {
  private let picture = Picture(title: "In use", jpeg: Data([1, 2, 3]))
  private func code(_ word: String) -> String { "app({ name: \"Ok\", icon: { symbol: \"plus\" }, view: () => Screen(\"Ok\", Text(\"\(word)\")) })" }
  private func make(_ judge: Judge, _ job: Maker.Job = .init(request: "a thing")) async throws -> Maker.Made {
    var maker = Maker(agent: judge)
    maker.shoot = { [picture] _ in [picture] }
    return try await maker.make(job) { _ in }
  }

  @Test func nothingToFixEndsIt() async throws {
    let judge = Judge([.success(reply(code("one"))), .success("Looks good.")])
    let made = try await make(judge)
    #expect(made.code == code("one") && made.retouched == nil)
    #expect(judge.heard.count == 2 && judge.heard[1].last?.pictures.map(\.title) == ["In use"])
  }

  @Test func whatItImprovesIsLookedAtOnceMore() async throws {
    let judge = Judge([.success(reply(code("one"))), .success(reply(code("two"), "The title is larger.")), .success("Looks good.")])
    let made = try await make(judge)
    #expect(made.code == code("two") && made.note == "Here you go." && made.retouched == "The title is larger.")
    #expect(judge.heard.count == 3 && judge.heard[2].last?.text.contains("after your changes") == true)
  }

  private let idle = "app({ name: \"Ok\", icon: { symbol: \"plus\" }, view: () => Screen(\"Ok\", Text(\"one\"), Button(\"Go\", () => {})) })"

  /// They're only brought up once, and never cost a round of their own when there are pictures to send.
  @Test func oddThingsGoAlongWithThePictures() async throws {
    let judge = Judge([.success(reply(idle)), .success(reply(idle.replacing("one", with: "two"), "Larger.")), .success("Looks good.")])
    #expect(try await make(judge).retouched == "Larger.")
    let said = judge.heard.compactMap(\.last)
    #expect(said.map { $0.text.contains("never does anything") } == [false, true, false])
    #expect(said.map(\.pictures.count) == [0, 1, 1])
  }

  @Test func itStopsAfterTwoLooks() async throws {
    let judge = Judge(["one", "two", "three", "four"].map { .success(reply(code($0))) })
    #expect(try await make(judge).code == code("three"))
    #expect(judge.heard.count == 3)
  }

  @Test func aTouchUpThatBreaksItIsDropped() async throws {
    let broken = reply("app({ name: \"Ok\", view: () => nope() })")
    #expect(try await make(Judge([.success(reply(code("one"))), .success(broken), .success(broken)])).code == code("one"))
    #expect(try await make(Judge([.success(reply(code("one"))), .success(broken), .success(reply(code("two"))), .success("Looks good.")])).code == code("two"))
  }

  @Test(arguments: [AgentError.offline, .busy, .refused, .server("no"), .tooLong]) func anErrorNeverCostsTheAppThatWorks(error: AgentError) async throws {
    #expect(try await make(Judge([.success(reply(code("one"))), .failure(error)])).code == code("one"))
  }

  @Test func anAgentThatCannotSeeIsOnlySentWords() async throws {
    let judge = Judge([.failure(.server("images aren't supported")), .success(reply(code("two")))])
    let made = try await make(judge, .init(request: "bigger", code: code("one"), view: picture))
    #expect(made.code == code("two"))
    #expect(judge.heard.map { $0[0].pictures.count } == [1, 0])
    #expect(judge.heard.map { $0[0].text.contains("The picture is what they had in front of them") } == [true, false])
    #expect(judge.heard[1][0].text.contains("can't be sent to you") && judge.heard[1][0].text.hasSuffix("bigger"))
    #expect(judge.sees == false)
  }

  /// Some models can't see and don't say so until they're sent a picture.
  @Test func anyAgentGetsASecondTryWithoutThePicture() async throws {
    let judge = Judge([.failure(.server("no images")), .success(reply(code("two")))])
    judge.canBeShut = false
    #expect(try await make(judge, .init(request: "bigger", code: code("one"), view: picture)).code == code("two"))
    #expect(judge.heard.map { $0[0].pictures.count } == [1, 0])
  }

  @Test func anErrorThatIsNotAboutPicturesIsPassedOn() async {
    let judge = Judge([.failure(.server("broken")), .failure(.server("broken"))])
    judge.canBeShut = false
    await #expect(throws: AgentError.server("broken")) { try await make(judge, .init(request: "bigger", code: code("one"), view: picture)) }
    #expect(judge.replies.isEmpty)
  }
}

struct TakingTests {
  private func code(_ word: String) -> String { "app({ name: \"Ok\", icon: { symbol: \"plus\" }, state: { n: 0 }, view: (s) => Screen(\"Ok\", Text(\"\(word)\"), Button(\"Add\", () => { s.n += 1; })) })" }

  @Test func theAppCanBeOpenedBeforeTheAgentIsHappy() async throws {
    let library = Library(root: .temporaryDirectory.appending(path: "Apps \(UUID().uuidString)")), agent = Slow([reply(code("one")), reply(code("two"), "The words are clearer."), "Looks good."])
    let id = library.make("a thing", with: agent)
    agent.go()
    while library.jobs[id]?.passed == nil { try await Task.sleep(for: .milliseconds(20)) }
    #expect(library[id] == nil)
    library.take(id)
    #expect(library[id]?.versions.map(\.request) == ["a thing"])
    let app = try #require(library.open(id)), work = library.jobs[id]?.task
    app.send(try #require(app.tree?.first { $0.kind == "Button" }), "tap")
    agent.go(); agent.go()
    await work?.value
    // It waits for a yes, so nothing moves under their finger. The data stays.
    #expect(library[id]?.versions.map(\.note) == ["Here you go.", "The words are clearer."])
    #expect(app.offered && app.tree?.first { $0.kind == "Text" }?.string("text") == "one")
    app.accept()
    try await Task.sleep(for: .milliseconds(200))
    #expect(app.tree?.first { $0.kind == "Text" }?.string("text") == "two" && !app.offered)
    #expect(library.state(id) == #"{"n":1}"#)
    library.delete(id)
  }

  @Test func aChangeGoesInAsSoonAsItWorks() async throws {
    let library = Library(root: .temporaryDirectory.appending(path: "Apps \(UUID().uuidString)")), agent = Slow([reply(code("two"), "Changed."), reply(code("three"), "Lined up."), "Looks good.", reply(code("four")), "Looks good."])
    let checked = await Checker.check(code: code("one"), state: nil)
    try library.add(.init(code: code("one"), note: "", checked: checked), to: "a", request: "a thing")
    let app = try #require(library.open("a")), shown = { app.tree?.first { $0.kind == "Text" }?.string("text") }
    library.change("a", "say two", with: agent)
    #expect(library.jobs["a"]?.isExtra == false)
    agent.go()
    while shown() == "one" { try await Task.sleep(for: .milliseconds(20)) }
    #expect(shown() == "two" && library.jobs["a"]?.isExtra == true)
    let work = library.jobs["a"]?.task
    agent.go(); agent.go()
    await work?.value
    #expect(app.offered && shown() == "two")
    #expect(library["a"]?.versions.map(\.note) == ["", "Changed.", "Lined up."])
    // Asking for something else is as good as a yes: it's the newest version that gets changed.
    library.change("a", "say four", with: agent)
    agent.go(); agent.go()
    await library.jobs["a"]?.task?.value
    try await Task.sleep(for: .milliseconds(200))
    #expect(shown() == "four" && !app.offered)
    library.delete("a")
  }

  /// Going back means they didn't like it, so a nicer version of it isn't wanted either.
  @Test func goingBackIsNotUndoneByTouchUps() async throws {
    let library = Library(root: .temporaryDirectory.appending(path: "Apps \(UUID().uuidString)")), agent = Slow([reply(code("two")), reply(code("three")), "Looks good."])
    try library.add(.init(code: code("one"), note: "", checked: await Checker.check(code: code("one"), state: nil)), to: "a", request: "a thing")
    let app = try #require(library.open("a")), shown = { app.tree?.first { $0.kind == "Text" }?.string("text") }
    library.change("a", "say two", with: agent)
    agent.go()
    try await until(within: 10) { library.jobs["a"]?.isExtra == true }
    let work = library.jobs["a"]?.task
    await library.use(version: 1, of: "a")
    #expect(library.jobs["a"] == nil)
    agent.go(); agent.go()
    await work?.value
    #expect(library["a"]?.current == 1 && library["a"]?.versions.count == 2 && shown() == "one" && !app.offered)
    library.delete("a")
  }

  /// Something else is still in line, so the work goes on, but from the version they chose.
  @Test func goingBackHoldsWithARequestInLine() async throws {
    let library = Library(root: .temporaryDirectory.appending(path: "Apps \(UUID().uuidString)")), flag = Flag()
    let two = reply(code("two")), three = reply(code("three")), four = reply(code("four"))
    let agent = Quick { messages in
      if messages[0].text.hasSuffix("say four") { return messages.count == 1 ? (messages[0].text.contains("\"one\"") ? four : "It started from the wrong version.") : "Looks good." }
      if messages.count == 1 { return two }
      while !flag.isUp { try? await Task.sleep(for: .milliseconds(10)) }
      return messages.count == 3 ? three : "Looks good."
    }
    try library.add(.init(code: code("one"), note: "", checked: await Checker.check(code: code("one"), state: nil)), to: "a", request: "a thing")
    library.change("a", "say two", with: agent)
    library.ask("a", "say four", with: agent)
    try await until(within: 10) { library.jobs["a"]?.isExtra == true }
    let back = Task { await library.use(version: 1, of: "a") }
    await Task.yield()
    // The touch-ups can come in while the old version is still being checked.
    #expect(library["a"]?.current == 1)
    flag.isUp = true
    await back.value
    try await until(within: 30) { library.jobs["a"] == nil }
    #expect(library["a"]?.versions.map(\.request) == ["a thing", "say two", "say four"])
    #expect(library["a"]?.versions.last?.from == 1)
    library.delete("a")
  }

  /// Choosing the version they already have isn't going back.
  @Test func choosingTheSameVersionKeepsItsTouchUps() async throws {
    let library = Library(root: .temporaryDirectory.appending(path: "Apps \(UUID().uuidString)")), agent = Slow([reply(code("two")), reply(code("three")), "Looks good."])
    try library.add(.init(code: code("one"), note: "", checked: await Checker.check(code: code("one"), state: nil)), to: "a", request: "a thing")
    library.change("a", "say two", with: agent)
    agent.go()
    try await until(within: 10) { library.jobs["a"]?.isExtra == true }
    let work = library.jobs["a"]?.task
    await library.use(version: 2, of: "a")
    #expect(library.jobs["a"] != nil)
    agent.go(); agent.go()
    await work?.value
    #expect(library["a"]?.versions.count == 3)
    library.delete("a")
  }

  @Test func requestsInLineOutliveTheNextChange() async throws {
    let library = Library(root: .temporaryDirectory.appending(path: "Apps \(UUID().uuidString)")), code = code
    let words = ["say two", "say three", "say four"], codes = words.map { reply(code($0)) }
    let agent = Quick { messages in
      let asked = words.firstIndex { messages[0].text.hasSuffix($0) } ?? 0
      guard messages.last?.pictures.isEmpty == false else { return codes[asked] }
      // The first is looked at for as long as it takes to ask for something else.
      if asked == 0 { try? await Task.sleep(for: .seconds(60)) }
      return "Looks good."
    }
    try library.add(.init(code: code("one"), note: "", checked: await Checker.check(code: code("one"), state: nil)), to: "a", request: "a thing")
    library.change("a", "say two", with: agent)
    library.ask("a", "say four", with: agent)
    try await until(within: 10) { library.jobs["a"]?.isExtra == true }
    library.change("a", "say three", with: agent)
    #expect(library.jobs["a"]?.bench.asks == ["say four"])
    try await until(within: 30) { library["a"]?.versions.count == 4 && library.jobs["a"] == nil }
    #expect(library["a"]?.versions.map(\.request) == ["a thing", "say two", "say three", "say four"])
    library.delete("a")
  }

  @Test func aNewAppIsKeptFromTheMomentItWorks() async throws {
    let root = URL.temporaryDirectory.appending(path: "Apps \(UUID().uuidString)"), library = Library(root: root), agent = Slow([reply(code("one")), "Looks good."])
    let id = library.make("a thing", with: agent)
    agent.go()
    try await until(within: 10) { library.jobs[id]?.passed != nil }
    // As if wheel.ai had just been quit and opened again.
    let later = Library(root: root)
    #expect(library[id] == nil && later[id]?.versions.map(\.request) == ["a thing"])
    #expect(later.open(id)?.tree?.first { $0.kind == "Text" }?.string("text") == "one")
    // What they do by hand while it's looked over is kept too.
    var hidden = Arrangement()
    hidden.parts["Add"] = .init(hidden: true)
    library.keep(hidden, for: id)
    #expect(library[id] == nil && Library(root: root)[id]?.arrangement == hidden)
    library.take(id)
    #expect(library[id]?.versions.count == 1 && library[id]?.current == 1)
    library.delete(id)

    let other = library.make("a thing", with: Slow([reply(code("one"))]))
    library.cancel(other)
    let stopped = Slow([reply(code("one")), "Looks good."]), third = library.make("a thing", with: stopped)
    stopped.go()
    try await until(within: 10) { library.jobs[third]?.passed != nil }
    library.cancel(third)
    #expect(Library(root: root).apps.isEmpty)
  }

  /// The change resets a part once. What they do to that part afterwards is theirs.
  @Test func touchUpsLeaveNewArrangementsAlone() async throws {
    let reset = { (word: String) in self.code(word).replacing("view:", with: "resetLook: [\"Best sets\"], view:") }
    let library = Library(root: .temporaryDirectory.appending(path: "Apps \(UUID().uuidString)")), agent = Slow([reply(reset("two")), reply(reset("three")), "Looks good."])
    var hidden = Arrangement(), large = Arrangement()
    hidden.parts["Best sets"] = .init(hidden: true)
    large.parts["Best sets"] = .init(size: 1.5)
    try library.add(.init(code: code("one"), note: "", checked: await Checker.check(code: code("one"), state: nil)), to: "a", request: "a thing")
    library.keep(hidden, for: "a")
    library.change("a", "show my best sets", with: agent)
    agent.go()
    try await until(within: 10) { library.jobs["a"]?.isExtra == true }
    #expect(library["a"]?.arrangement?.parts.isEmpty == true)
    library.keep(large, for: "a")
    let work = library.jobs["a"]?.task
    agent.go(); agent.go()
    await work?.value
    #expect(library["a"]?.versions.count == 3 && library["a"]?.arrangement == large)
    library.delete("a")
  }

  /// A keyboard or sheet held the change back. Its touch-ups shouldn't put it behind a button.
  @Test func touchUpsToAChangeThatIsStillWaitingGoInWithIt() async throws {
    let app = MiniApp(code: shelf, state: nil, tint: .blue)
    app.send(try #require(app.tree?.slots["toolbar"]?.first), "tap")
    app.replace(code: shelf.replacing("Add the first book.", with: "Nothing here yet."))
    app.offer(code: shelf.replacing("Add the first book.", with: "Nothing here so far."))
    #expect(!app.offered && app.next != nil)
    app.send(try #require(app.tree?.all("Sheet").first), "close")
    try await until { app.next == nil }
    #expect(app.tree?.all("Text").first?.string("text") == "Nothing here so far.")
  }

  @Test func theNewColorWaitsWithTheRest() async throws {
    let app = MiniApp(code: shelf, state: nil, tint: .blue)
    app.offer(code: shelf) { app.tint = .red }
    #expect(app.tint == .blue)
    app.accept()
    try await until { app.next == nil }
    #expect(app.tint == .red)
  }

  @Test func newCodeWaitsForAnOpenSheet() async throws {
    let app = MiniApp(code: shelf, state: nil, tint: .blue), add = try #require(app.tree?.slots["toolbar"]?.first)
    app.send(add, "tap")
    // A touch-up was on offer when this came in. It's newer, so it doesn't wait for a yes to that.
    app.offer(code: shelf)
    app.replace(code: shelf.replacing("Add the first book.", with: "Nothing here yet."))
    #expect(app.next != nil && app.screens.count == 1)
    app.send(try #require(app.tree?.all("Sheet").first), "close")
    try await Task.sleep(for: .milliseconds(200))
    #expect(app.next == nil && app.tree?.all("Text").first?.string("text") == "Nothing here yet.")
  }

  /// Pages are see-through, so one left behind would show through the next.
  @Test func anOldPageLeavesOnceTheNewOneHasDrawn() async throws {
    let code = { (word: String) in Source(script: #"app({ name: "Ok", icon: { symbol: "plus" }, view: () => Screen("Ok", Page("P")) })"#, pages: ["P": "<p>\(word)</p>"]).text }
    let app = MiniApp(code: code("one"), state: nil, tint: .blue), scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
    let window = UIWindow(windowScene: scene)
    window.windowLevel = .normal - 1
    window.rootViewController = UIHostingController(rootView: StackView(root: try #require(app.tree), stack: "root").environment(app))
    window.isHidden = false
    defer { window.isHidden = true; app.close() }
    func pages(_ view: UIView) -> [PageWebView] { ((view as? PageWebView).map { [$0] } ?? []) + view.subviews.flatMap(pages) }
    func wait(_ test: () -> Bool) async throws { for _ in 0..<500 where !test() { try await Task.sleep(for: .milliseconds(20)) } }
    try await wait { app.isDrawn && pages(window).count == 1 }
    let old = try #require(pages(window).first)
    app.replace(code: code("two"))
    try await wait { pages(window).count == 2 }
    // Until then the old one covers for it.
    #expect(pages(window).last === old && !app.isDrawn)
    try await wait { app.isDrawn && pages(window).count == 1 }
    #expect(pages(window).count == 1 && pages(window).first !== old)
  }

  /// Touch-ups are often only to a page's own code. Nothing else on the screen is different then.
  @Test func aScreenHearsThatOnlyItsPageIsNew() throws {
    let code = { (word: String) in Source(script: #"app({ name: "Ok", icon: { symbol: "plus" }, view: () => Screen("Ok", Page("P")) })"#, pages: ["P": "<p>\(word)</p>"]).text }
    let app = MiniApp(code: code("one"), state: nil, tint: .blue), node = try #require(app.tree?.all("Page").first), told = Flag()
    let old = withObservationTracking { app.page(node) } onChange: { told.isUp = true }
    app.replace(code: code("two"))
    #expect(app.tree?.all("Page").first == node)
    #expect(told.isUp && app.page(node) !== old)
    app.close()
  }

  @Test func newCodeKeepsTheScreenThatIsOpen() throws {
    let app = MiniApp(code: shelf, state: #"{"books":[{"id":"x","title":"Dune"}]}"#, tint: .blue)
    let row = try #require(app.tree?.all("Link").first)
    app.setPath([row.id], in: "root")
    app.replace(code: shelf.replacing("By nobody yet", with: "By Frank Herbert"))
    #expect(app.paths["root"] == [row.id])
    #expect(app.screens[row.id]?.all("Text").first?.string("text") == "By Frank Herbert")
  }
}

private nonisolated final class Flag: @unchecked Sendable { var isUp = false }

/// Works out each answer from what it's asked.
private nonisolated struct Quick: Agent {
  let company = "Test"
  let answer: @Sendable ([Message]) async -> String
  func reply(system: String, messages: [Message]) -> AsyncThrowingStream<Piece, Error> {
    AsyncThrowingStream { out in
      let task = Task { out.yield(.text(await answer(messages))); out.yield(.finished(raw: nil)); out.finish() }
      out.onTermination = { _ in task.cancel() }
    }
  }
}

/// Holds each answer back until it's told to go.
private nonisolated final class Slow: Agent, @unchecked Sendable {
  let company = "Test"
  private var replies: [String]
  private let (gate, opener) = AsyncStream<Void>.makeStream()
  init(_ replies: [String]) { self.replies = replies }
  func go() { opener.yield() }
  func reply(system: String, messages: [Message]) -> AsyncThrowingStream<Piece, Error> {
    let text = replies.removeFirst(), gate = gate
    return AsyncThrowingStream { out in
      Task { for await _ in gate { break }; out.yield(.text(text)); out.yield(.finished(raw: nil)); out.finish() }
    }
  }
}

struct PointingTests {
  @Test func aLineCanStartWhereAnUndoneOneDid() {
    var mark = Mark()
    let size = CGSize(width: 100, height: 200), start = CGPoint(x: 10, y: 20)
    mark.draw(from: start, to: CGPoint(x: 50, y: 20), in: size)
    mark.undo()
    mark.undo()
    #expect(mark.lines.isEmpty)
    mark.draw(from: start, to: CGPoint(x: 50, y: 400), in: size)
    mark.lift()
    mark.draw(from: start, to: CGPoint(x: 90, y: 20), in: size)
    #expect(mark.lines == [[CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.5, y: 1)], [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.9, y: 0.1)]])
  }

  @Test func aLineIsDrawnWhereTheFingerWent() throws {
    let white = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 200)).image { UIColor.white.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 100, height: 200)) }
    #expect(Mark().drawn(on: white) === white)
    let image = Mark(lines: [[CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5)]]).drawn(on: white)
    #expect(image.size == white.size)
    func isWhite(_ y: Int) throws -> Bool {
      let dot = try #require(image.cgImage?.cropping(to: CGRect(x: 50 * image.scale, y: CGFloat(y) * image.scale, width: 1, height: 1)))
      var rgba = [UInt8](repeating: 0, count: 4)
      CGContext(data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(dot, in: CGRect(x: 0, y: 0, width: 1, height: 1))
      return rgba[2] > 200
    }
    #expect(try isWhite(100) == false)
    #expect(try isWhite(40))
  }
}

struct EditTests {
  private let old = Source(script: "const a = 1;\n  const b = 2;\napp({ name: \"Sky\" }); // Sky", pages: ["Sky": "<p>\n  high\n</p>"]).text
  private func reply(_ edits: String...) -> String { "Better.\n\n```edit\n" + edits.joined(separator: "\n") + "\n```" }

  @Test func editsReachTheScriptAndThePages() throws {
    let split = try #require(Maker.split(reply("<<<<<<<\nconst a = 1;\n=======\nconst a = 5;\nconst c = 3;\n>>>>>>>", "<<<<<<<\n  high\n=======\n  low\n>>>>>>>"), over: old))
    #expect(split.note == "Better." && split.missed.isEmpty)
    #expect(split.code == Source(script: "const a = 5;\nconst c = 3;\n  const b = 2;\napp({ name: \"Sky\" }); // Sky", pages: ["Sky": "<p>\n  low\n</p>"]).text)
  }

  @Test func spaceAroundALineIsLetGo() throws {
    let split = try #require(Maker.split(reply("<<<<<<<\nconst a = 1;\nconst b = 2;\n=======\nlet c;\n>>>>>>>"), over: old))
    #expect(split.missed.isEmpty && Source(split.code).script == "let c;\napp({ name: \"Sky\" }); // Sky")
  }

  @Test(arguments: ["const z = 1;", "Sky", "", "const"]) func linesThatAreNotThereOnceAreMissed(line: String) throws {
    let split = try #require(Maker.split(reply("<<<<<<<\n\(line)\n=======\nx\n>>>>>>>"), over: old))
    #expect(split.missed.map(\.old) == [line] && split.code == old)
  }

  /// The good edit beside it would otherwise go in, and the person would hear that everything had.
  @Test(arguments: ["<<<<<<<\n  high\n=======\n  low", "<<<<<<<\n  high\n  low\n>>>>>>>", "  high\n=======\n  low\n>>>>>>>"]) func anEditWithoutAnEndIsMissed(edit: String) throws {
    let good = "<<<<<<<\nconst a = 1;\n=======\nconst a = 5;\n>>>>>>>"
    for edits in [[good, edit], [edit, good]] {
      let split = try #require(Maker.split(reply(edits.joined(separator: "\n")), over: old))
      #expect(split.missed.count == 1 && split.missed[0].old.hasPrefix("  high"))
    }
  }

  @Test func wordsBetweenEditsAreIgnored() throws {
    let split = try #require(Maker.split(reply("First:", "<<<<<<<\nconst a = 1;\n=======\nconst a = 5;\n>>>>>>>", "", ">>>>>>>", "Done."), over: old))
    #expect(split.missed.isEmpty && split.code.contains("const a = 5;"))
  }

  @Test func aReplyThatStopsInsideABlockIsNoticed() throws {
    let script = "Done.\n\n```js\napp({ name: \"Sky\" }); // Sky\n```\n"
    #expect(try #require(Maker.split(script)).cut == nil)
    #expect(try #require(Maker.split(script + "\n```html Sky\n<p>hi")).cut == "html Sky")
    #expect(try #require(Maker.split(script + "```")).cut == nil)
  }

  @Test func theAgentHearsWhichLinesItGotWrong() async throws {
    let one = "app({ name: \"Ok\", icon: { symbol: \"plus\" }, view: () => Screen(\"Ok\", Text(\"one\")) })"
    let script = Script([reply("<<<<<<<\nnot there\n=======\nx\n>>>>>>>"), reply("<<<<<<<\n\(one)\n=======\n\(one.replacing("one", with: "two"))\n>>>>>>>")])
    var maker = Maker(agent: script)
    maker.shoot = { _ in [] }
    #expect(try await maker.make(.init(request: "say two", code: one)) { _ in }.code == one.replacing("one", with: "two"))
    #expect(script.heard[1].last?.text.contains("not there") == true)
  }
}
