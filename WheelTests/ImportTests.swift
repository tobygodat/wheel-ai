import Foundation
import Testing
import UIKit
@testable import Wheel

/// A little counter the way it might come out of Claude: a page, a stylesheet, modules, data and a picture.
private let tallyFiles: [String: Data] = [
  "index.html": Data("""
    <!DOCTYPE html>
    <html><head><title>Tally Ho — a counter</title><meta name="viewport" content="width=device-width, initial-scale=1">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'"><link rel="stylesheet" href="css/site.css" integrity="sha384-nope">
    <script type="module" src="./js/app.js"></script></head>
    <body><h1 id="n">?</h1><button id="add">Add</button><img id="dot" src="img/dot.png"><p id="unit"></p></body></html>
    """.utf8),
  "css/site.css": Data("body { background: #204060; color: white; font: 20px system-ui }\nh1 { width: 123px }".utf8),
  "js/app.js": Data("""
    import { step } from "./step";
    const show = () => { n.textContent = localStorage.getItem("n") ?? "0"; };
    add.addEventListener("click", () => { localStorage.setItem("n", Number(localStorage.n ?? 0) + step); show(); });
    unit.textContent = (await (await fetch("data/unit.json")).json()).name;
    show();
    """.utf8),
  "js/step.js": Data("export const step = 2;\n".utf8),
  "data/unit.json": Data(#"{"name":"sheep"}"#.utf8),
  "img/dot.png": UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).pngData { $0.fill(CGRect(x: 0, y: 0, width: 8, height: 8)) },
]

private func web(_ html: String, files: [String: String] = [:]) -> String {
  Source(script: #"app({ name: "A", icon: { symbol: "plus" }, state: { saved: {} }, view: () => Screen("A", { full: true }, Page("index.html", { web: true, storage: "saved" })) })"#, pages: ["index.html": html], files: files).text
}

@Suite(.serialized) struct ImportTests {
  // MARK: Unpacking

  /// iOS makes the zip, so this is a real one.
  @Test func aZipComesInAsItWas() async throws {
    let folder = URL.temporaryDirectory.appending(path: "tally \(UUID().uuidString)")
    for (path, data) in tallyFiles.merging(["__MACOSX/x": Data([1]), "node_modules/a/index.html": Data("no".utf8)], uniquingKeysWith: { $1 }) {
      let file = folder.appending(path: path)
      try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try data.write(to: file)
    }
    let zip = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).zip")
    var problem: NSError?
    NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &problem) { try? FileManager.default.copyItem(at: $0, to: zip) }
    #expect(problem == nil)
    let crate = try await Crate.read([zip])
    // Without the folder around it, or what isn't part of it.
    #expect(crate.files == tallyFiles)
    #expect(try await Crate.read([folder]).files == tallyFiles)
    var damaged = try Data(contentsOf: zip)
    damaged.removeLast(30)
    try damaged.write(to: zip)
    await #expect(throws: Problem.self) { try await Crate.read([zip]) }
  }

  @Test func theCodeOfAnAppHoldsItsFiles() throws {
    let (source, home) = try Crate(name: "tally.zip", files: tallyFiles).packed()
    #expect(home == "index.html" && source.pages.keys.sorted() == ["index.html"])
    #expect(source.files.keys.sorted() == ["css/site.css", "data/unit.json", "js/app.js", "js/step.js"])
    let dot = try #require(source.assets["img/dot.png"])
    #expect(Cellar.data(dot.hash) == tallyFiles["img/dot.png"])
    #expect(Source(source.text) == source)
    #expect(Crate.title(source, home: home, file: "tally.zip") == "Tally Ho")
  }

  /// Files can have fences in them, which mustn't end the block they're in.
  @Test func aFileMayHaveBlocksOfItsOwn() {
    let source = Source(script: "app({})", pages: ["index.html": "<p>a</p>"], files: ["help.txt": "Try:\n```html Sky\n<b>x</b>\n```\nor\n````\nmore\n````", "empty.css": ""])
    #expect(Source(source.text) == source)
  }

  @Test func longStretchesAreKeptApart() throws {
    let long = String(repeating: "iVBORw0KGgo", count: 400), text = "a { background: url(data:image/png;base64,\(long)) }"
    let short = try Cellar.lift(text)
    #expect(short.count < 150 && short.contains("@@"))
    #expect(Cellar.whole(short) == text)
    #expect(Cellar.whole("me@@example and @@nothing@@") == "me@@example and @@nothing@@")
  }

  @Test func pastedCodeIsRecognized() {
    #expect(Crate(pasted: "```html\n<!DOCTYPE html><html><body>Hi</body></html>\n```")?.files.keys.first == "index.html")
    #expect(Crate(pasted: "import { useState } from 'react';\nexport default function App() { return <div>Hi</div>; }")?.files.keys.first == "App.jsx")
    #expect(Crate(pasted: "interface Item { id: number }\nexport default function App() { return <div>Hi</div>; }")?.files.keys.first == "App.tsx")
    for words in ["A budget app with <3 categories", "Make a page like the one I export from work", "https://claude.ai/artifact/abc"] { #expect(Crate(pasted: words) == nil) }
    #expect(Crate.isLink(" https://claude.ai/public/artifacts/1f2e ") && !Crate.isLink("Make an app for https://claude.ai/x") && !Crate.isLink("https://notclaude.ai/x"))
  }

  @Test func aComponentGetsAPageAndItsLibraries() throws {
    let code = "import { useState } from \"react\";\nimport { Plus } from \"lucide-react\";\nimport { Button } from \"@/components/ui/button\";\nexport default function TipJar() { return <Button><Plus /></Button>; }"
    let (source, home) = try Crate(name: "", files: ["App.jsx": Data(code.utf8)]).packed()
    let map = Site.importMap(source)
    #expect(map["react"] == "https://esm.sh/react@18.3.1" && map["lucide-react"]?.hasPrefix("https://esm.sh/lucide-react@") == true && map["@/"] == "/")
    #expect(source.files["components/ui/button.jsx"]?.contains("Button") == true)
    #expect(Site.libraries(in: source).contains("https://esm.sh/react@18.3.1"))
    #expect(Crate.title(source, home: home, file: "") == "Tip Jar")
    #expect(Crate.title(Source(script: ""), home: "", file: "SavingsPlanner.tsx") == "Savings Planner")
    #expect(throws: Problem.self) { try Crate(name: "", files: ["notes.txt": Data("hi".utf8)]).packed() }
  }

  // MARK: Running

  @Test func itRunsAndRemembers() async throws {
    let brought = try await Importer.run(Crate(name: "tally.zip", files: tallyFiles)) { _ in }
    #expect(brought.flaws == [] && brought.notes == [] && brought.made.checked.name == "Tally Ho")
    #expect(brought.made.code.contains("#204060"))
    var saved: String?
    let app = MiniApp(code: brought.made.code, state: nil, tint: .blue, save: { state, _ in if let state { saved = state } })
    try await shown(app) { host in
      try await host.says("0sheep", "n.textContent + unit.textContent")
      // The styles and the picture are there too.
      #expect(try await host.js("getComputedStyle(n).width + dot.naturalWidth").hasPrefix("123px"))
      #expect(try await host.js("add.click(), add.click(), n.textContent") == "4")
      try await until { saved?.contains(#""n":"4""#) == true }
    }
    app.close()
    let later = MiniApp(code: brought.made.code, state: saved, tint: .blue)
    try await shown(later) { host in try await host.says("4", "n.textContent") }
    later.close()
    #expect(later.faults == [])
  }

  @Test func whatWontWorkIsSaid() async throws {
    let page = "<!DOCTYPE html><title>Desk</title><p>Hi</p><script type=module>const mail = await window.claude.use('mcp'), db = await claude.use(\"db\");</script>"
    let brought = try await Importer.run(Crate(name: "", files: ["index.html": Data(page.utf8)])) { _ in }
    #expect(brought.notes.count == 2 && brought.notes[0].contains("starts empty") && brought.notes[1].contains("services"), "\(brought.notes)")
    #expect(brought.canAdapt && brought.flaws == [])
  }

  /// Leaving straight after a change is when it's easiest to lose.
  @Test func nothingIsLostByLeavingAtOnce() async throws {
    var saved: String?
    let app = MiniApp(code: web("<p>Hi</p>"), state: nil, tint: .blue, save: { state, _ in if let state { saved = state } })
    try await shown(app) { host in _ = try await host.js("localStorage.late = 'yes', await new Promise((r) => setTimeout(r, 30)), 1") }
    app.close()
    #expect(saved?.contains(#""late":"yes""#) == true)
  }

  @Test func claudesOwnFeaturesAreHere() async throws {
    let script = Script(["Meow", #"Sure: {"legs": 4}"#, "Older"])
    let app = MiniApp(code: web("<p>Hi</p>"), state: nil, tint: .blue, allowed: [AppRecord.agent], agent: { script })
    try await shown(app) { host in
      #expect(try await host.js("(await (await claude.use('sample'))('What does a cat say?')).text") == "Meow")
      #expect(try await host.js("(await (await claude.use('sample')).json('Describe a cat')).legs") == "4")
      #expect(try await host.js("(await (await fetch('https://api.anthropic.com/v1/messages', { method: 'POST', body: JSON.stringify({ model: 'x', messages: [{ role: 'user', content: 'Hi' }] }) })).json()).content[0].text") == "Older")
      #expect(script.heard[0].map(\.text) == ["What does a cat say?"])
      #expect(try await host.js("await storage.set('a:1', 'x'), await storage.set('b', 'y'), (await storage.get('a:1')).value + (await storage.list('a:')).keys") == "xa:1")
      let db = "const db = await claude.use('db'), cats = db.collection('cats'); await cats.doc('a').set({ age: 3 }); await cats.doc('b').set({ age: 9 }); await db.doc('cats/a').update({ name: 'Mo' });"
      #expect(try await host.run(db + "return (await cats.where('age', '>', 2).orderBy('age', 'desc').get()).docs.map((d) => d.id + (d.data().name ?? '')).join()") == "b,aMo")
      #expect(try await host.js("String(await claude.use('mcp'))") == "null")
      try await until { app.faults.contains { $0.contains("\"mcp\"") } }
    }
    app.close()
  }

  @Test func aSiteIsAskedAboutFirst() async throws {
    let app = MiniApp(code: web("<p>Hi</p>"), state: nil, tint: .blue)
    try await shown(app) { host in
      async let answer = host.js("await fetch('https://example.com/x.json').then(() => 'in', (e) => e.message)")
      try await until { app.question != nil }
      #expect(app.question?.title == "Connect to example.com?")
      app.answer(try #require(app.question), yes: false)
      #expect(try await answer.contains("allow"))
    }
    app.close()
  }

  @Test func whatIsBrokenIsFoundButDoesNotStopIt() async throws {
    let html = "<h1>Hi</h1><button id=b>Break</button><script>\nb.onclick = () => missing.thing();\n</script>"
    let checked = await Checker.check(code: web(html), state: nil, alone: true)
    #expect(checked.problems.count == 1 && checked.problems[0].contains("After using \"Break\": Can't find variable: missing"), "\(checked.problems)")
    let app = MiniApp(code: web(html), state: nil, tint: .blue)
    try await shown(app) { host in
      _ = try await host.js("b.click(), 1")
      try await until { !app.faults.isEmpty }
      #expect(app.problem == nil && app.faults[0].contains("(line 2)"), "\(app.faults)")
    }
    app.close()
  }

  /// A page may only load an address that's written out in it. One that's put together could carry something away.
  @Test func madeUpAddressesAreRefused() async {
    let site = Site(home: "index.html", source: Source(script: "", pages: ["index.html": "<script>const at = 'https://esm.sh/' + secret</script>"]), isWeb: true)
    for address in ["wheel-page://esm.sh/secret", "wheel-page://example.com/a.png", "wheel-page://app/nothing.js"] { #expect(await site.answer(URL(string: address)!).status == 404) }
    #expect(Shelf.addresses(in: Array("x('https://esm.sh/a@1?b&c'); y(\"//unpkg.com/z.js\"); // see https://esm.sh/words\nz(`https://esm.sh/${name}`)".utf8)) == ["https://esm.sh/a@1?b&c", "https://unpkg.com/z.js"])
  }

  // MARK: Changing

  @Test func theAgentCanChangeAnyFile() throws {
    let old = web("<p>one</p>\n<i>same</i>", files: ["a.js": "let a = 1;\nsame();", "b.js": "let b = 1;\nsame();"])
    let reply = "Done.\n```edit\n<<<<<<<\nlet a = 1;\n=======\nlet a = 2;\n>>>>>>>\n```\n```edit b.js\n<<<<<<<\nsame();\n=======\nother();\n>>>>>>>\n```\n```file c/new.css\np { color: red }\n```\n```file index.html\n<p>two</p>\n```"
    let split = try #require(Maker.split(reply, over: old)), new = Source(split.code)
    #expect(split.missed.isEmpty && split.note == "Done.")
    #expect(new.files == ["a.js": "let a = 2;\nsame();", "b.js": "let b = 1;\nother();", "c/new.css": "p { color: red }"])
    #expect(new.pages == ["index.html": "<p>two</p>"])
    // In two files at once, or copied from what was only a summary.
    #expect(try #require(Maker.split("```edit\n<<<<<<<\nsame();\n=======\nx\n>>>>>>>\n```", over: old)).missed.count == 1)
    let copied = try #require(Maker.split("```file a.js\nlet a = 1;\n…(20 lines left out)\nend\n```", over: old))
    #expect(copied.missed.count == 1 && Source(copied.code).files["a.js"] == "let a = 1;\nsame();")
  }

  @Test func aLongAppIsShortenedAndReadInParts() throws {
    let lines = (1...6_000).map { "function part\($0)() { return \($0); }" }.joined(separator: "\n"), wide = "x".padding(toLength: 9_000, withPad: "ab ", startingAt: 0) + "needle" + String(repeating: " y", count: 4_000)
    let source = Source(web("<p>Hi</p>", files: ["big.js": lines, "wide.js": wide])), brief = source.brief(within: 60_000)
    #expect(brief.utf8.count < 70_000 && brief.contains("lines left out)") && brief.contains("this line goes on for") && brief.contains("function part6000()"))
    #expect(brief.split(separator: "\n").allSatisfy { !Source.isShortened(String($0)) || $0.contains("…(") })
    let part = try #require(Maker.read(#"[{"file":"big.js","from":3000,"to":3002},{"file":"big.js","find":"part5000("},{"file":"wide.js","find":"needle"},{"file":"no.js"}]"#, in: source))
    for words in ["Lines 3000 to 3002 of the 6000", "3001: function part3001()", "is on 1 line of big.js", "4997: ", "needle", "There's no file called no.js"] { #expect(part.contains(words), "\(words)") }
    #expect(part.utf8.count < 8_000)
    #expect(Maker.read(#"[{"connector":"linear","tool":"list"}]"#, in: source) == nil)
  }

  @Test func whatWasAlreadyWrongIsLeftAlone() async throws {
    let html = "<h1>Hi</h1><button id=b>Break</button><script>b.onclick = () => missing.thing();</script>", code = web(html)
    let flaws = await Checker.check(code: code, state: nil, alone: true).problems
    #expect(flaws.count == 1)
    let edit = "Said hello.\n```edit\n<<<<<<<\n<h1>Hi</h1>\n=======\n<h1>Hello</h1>\n>>>>>>>\n```"
    // The file is written on one line here, so the edit has to be the whole of it.
    let whole = "Said hello.\n```html index.html\n\(html.replacing("Hi", with: "Hello"))\n```"
    let script = Script([edit, whole])
    let made = try await Maker(agent: script).make(.init(request: "say hello", code: code, flaws: flaws)) { _ in }
    #expect(made.code.contains("<h1>Hello</h1>") && made.checked.problems.count == 1)
    let opening = try #require(script.heard[0].first?.text)
    #expect(opening.contains("brought in") && opening.contains("missing") && opening.contains("say hello"))
    // Asked to put it right, nothing is let go.
    let fixer = Script([whole, "Fixed.\n```html index.html\n<h1>Hi</h1><button id=b>Break</button>\n```"])
    let fixed = try await Maker(agent: fixer).make(.init(request: Maker.adapt, code: code, flaws: flaws)) { _ in }
    #expect(fixer.heard.count == 2 && fixed.checked.problems == [])
  }

  @Test func newerFilesKeepTheScriptAndTheData() async throws {
    let library = Library(root: URL.temporaryDirectory.appending(path: "Imports \(UUID().uuidString)"))
    let first = try await Importer.run(Crate(name: "tally.zip", files: tallyFiles)) { _ in }, id = try library.bring(first, named: "tally.zip")
    #expect(library[id]?.versions.map(\.request) == ["Brought in tally.zip"] && library[id]?.flaws == nil)
    let old = Source(try #require(library.code(id, 1)).replacing("Tally Ho", with: "Sheep"))
    var files = tallyFiles
    files["js/step.js"] = Data("export const step = 5;\n".utf8)
    let second = try await Importer.run(Crate(name: "tally2.zip", files: files), over: old) { _ in }
    #expect(try library.bring(second, named: "tally2.zip", over: id) == id)
    #expect(library[id]?.current == 2 && library[id]?.name == "Sheep")
    #expect(Source(library.code(id, 2) ?? "").files["js/step.js"] == "export const step = 5;\n")
  }

  // MARK: Other phones and other apps

  private func library(_ connectors: Connectors? = nil, agent: Script? = nil) -> Library {
    Library(root: URL.temporaryDirectory.appending(path: "Imports \(UUID().uuidString)"), connectors: connectors, agent: { agent })
  }

  @Test func aCopyBringsItsPicturesAlong() async throws {
    var files = tallyFiles
    // No two runs share these, so nothing left in the cellar by another test can stand in for them.
    let sound = Data((0..<3_000).map { _ in UInt8.random(in: 0...255) }).base64EncodedString(), dot = Data((0..<500).map { _ in UInt8.random(in: 0...255) })
    files["img/dot.png"] = dot
    files["js/step.js"] = Data("export const step = 2, sound = \"\(sound)\";\n".utf8)
    let mine = library(), id = try mine.bring(try await Importer.run(Crate(name: "tally.zip", files: files)) { _ in }, named: "tally.zip")
    let parcel = try #require(mine.parcel(id)).packed(), data = try JSONEncoder().encode(parcel)
    let names = Cellar.names(in: Source(parcel.code))
    #expect(parcel.format == 2 && names.count == 2 && parcel.assets.map { Set($0.keys) } == names)

    // The other phone has none of it.
    for name in names { try FileManager.default.removeItem(at: .applicationSupportDirectory.appending(path: "Cellar/\(name)")) }
    let theirs = library(), copy = try await theirs.install(try Parcel(data)), code = try #require(theirs.code(copy, 1))
    #expect(names.allSatisfy { Cellar.data($0) != nil } && code == parcel.code && theirs.state(copy) == nil && theirs[copy]?.allowed == [])
    let app = try #require(theirs.open(copy))
    try await shown(app) { host in
      try await host.says("0sheep", "n.textContent + unit.textContent")
      #expect(try await host.run("return (await import('/js/step.js')).sound") == sound)
    }
    theirs.close(copy)
  }

  @Test func onlyWhatWasSentIsKept() throws {
    // Something sent under another thing's name can't take its place.
    let real = Data(UUID().uuidString.utf8), name = Cellar.hash(real)
    var parcel = Parcel(name: "A", symbol: "", color: "", code: "")
    parcel.assets = [name: Data("not it".utf8), "../../out": Data("up".utf8)]
    try parcel.unpack()
    #expect(Cellar.data(name) == nil && !FileManager.default.fileExists(atPath: URL.applicationSupportDirectory.deletingLastPathComponent().appending(path: "out").path))
  }

  @Test func itIsNotUsedTogether() async throws {
    let library = library()
    try library.add(.init(code: web("<p>Hi</p>"), note: "", checked: Checked(name: "A")), to: "page", request: "")
    try library.add(.init(code: counter, note: "", checked: Checked(name: "B")), to: "plain", request: "")
    library.share("page"); library.share("plain")
    #expect(library["page"]?.seat == nil && library["plain"]?.seat != nil)
    library.unshare("plain")
  }

  @Test func newerFilesHaveToAskAgain() async throws {
    let library = library(), brought = Importer.Brought(made: .init(code: web("<p>Hi</p>"), note: "", checked: Checked(name: "A")), notes: [], flaws: [], canAdapt: false)
    let id = try library.bring(brought, named: "a.zip")
    var app = try #require(library[id])
    app.allowed = ["api.example.com", AppRecord.agent, "app:other", "linear"]
    library.save(app)
    _ = try library.bring(brought, named: "b.zip", over: id)
    // What it read before is still in what it saved.
    #expect(library[id]?.allowed == [] && library[id]?.sources == ["app:other", "linear"])
  }

  /// A page puts its own questions together. Once it can have something the agent mustn't see, it can't ask any.
  @Test func aPageCannotTellTheAgentWhatIsPrivate() async throws {
    let connectors = Connectors(file: .temporaryDirectory.appending(path: "\(UUID().uuidString).json")), agent = Script(["Hello", "Hello again"]), library = library(connectors, agent: agent)
    try library.add(.init(code: web("<p>Hi</p>"), note: "", checked: Checked(name: "A")), to: "page", request: "")
    var record = try #require(library["page"])
    record.allowed = [AppRecord.agent]
    library.save(record)
    let app = try #require(library.open("page"))
    try await shown(app) { host in
      let ask = "return await claude.complete('One ' + Math.random()).catch((e) => e.code)"
      let first = try await host.run(ask)
      #expect(first == "Hello")
      record.used = [AppRecord.elsewhere]
      library.save(record)
      let second = try await host.run(ask)
      #expect(second == "not_granted")
      #expect(agent.heard.count == 1)
    }
    library.close("page")
  }

  /// Everything a page can say to wheel.ai, aimed at the person's other apps and services.
  @Test func aPageCannotReadOtherApps() async throws {
    let library = library()
    try library.add(.init(code: counter, note: "", checked: Checked(name: "B")), to: "bbbb", request: "")
    try library.add(.init(code: web("<p>Hi</p>"), note: "", checked: Checked(name: "A")), to: "page", request: "")
    let app = try #require(library.open("page"))
    try await shown(app) { host in
      for name in ["other", "tool", "get", "read", "neighbor", "share"] {
        host.receive(.object(["kind": .string("ask"), "id": .number(1), "name": .string(name), "value": .string(#""bbbb""#)]))
        host.receive(.object(["kind": .string("send"), "name": .string(name), "value": .string(#""bbbb""#)]))
      }
      let bad = #"{"__proto__":{"n":7,"web":false},"constructor":{"prototype":{"n":7}},"local":{"__proto__":"x","ok":"1"},"db":null}"#
      host.receive(.object(["kind": .string("keep"), "value": .string(bad)]))
      try await until { library.state("page")?.contains("ok") == true }
      #expect(try await host.run("return [typeof other, typeof tool, typeof state, typeof app].join()") == "undefined,undefined,undefined,undefined")
    }
    #expect(app.question == nil && app.problem == nil)
    let saved = try JSONDecoder().decode(JSON.self, from: Data(#require(library.state("page")).utf8))
    #expect(saved["saved"] == .object(["local": .object(["ok": .string("1")])]) && saved["n"] == nil, "\(saved)")
    library.close("page")
  }

  /// What a page saved is words inside words. An app that reads it gets all of it, and the agent only its shape.
  @Test func anotherAppCanReadItAndTheAgentCannot() async throws {
    let code = web("<script>const list = JSON.parse(localStorage.notes ?? '[]'); // { title, done }</script>"), state = #"{"saved":{"local":{"notes":"[{\"title\":\"Call Sam\",\"done\":true,\"by\":3}]"}}}"#
    let one = Neighbor(id: "page", name: "A", request: "", code: code, state: state)
    let all = try await one.data()
    #expect(all.contains("Call Sam"))
    let shape = await one.example()
    #expect(shape.contains("notes") && shape.contains("title") && !shape.contains("Sam") && !shape.contains("true") && !shape.contains("3"), "\(shape)")
  }

  @Test func theQuestionsSayWhereThingsCouldGo() async throws {
    let reader = #"app({ name: "R", state: { n: "" }, appear: (s) => { other("bbbb").then((x) => { s.n = String(x.n); }, () => {}); }, view: (s) => Screen("R", Text(s.n)) })"#
    let other = Neighbor(id: "bbbb", name: "Diary", request: "", code: counter, state: nil)
    let app = MiniApp(code: reader, state: nil, tint: .blue, allowed: ["api.example.com", AppRecord.agent], neighbor: { $0 == "bbbb" ? other : nil })
    try await until { app.question != nil }
    let words = try #require(app.question?.message)
    #expect(words.contains("connects to api.example.com, so") && words.contains("asks your agent"))
    app.answer(try #require(app.question), yes: true)
    #expect(app.warning.contains("Diary"))
    // What it saved from there is still in it.
    app.revoke("app:bbbb")
    #expect(app.warning.contains("Diary"))
    app.close()
  }

  // MARK: What a page could try

  /// Names end up on the lines between files, so one could end its line and carry on as the app's own script.
  @Test func fileNamesStayNames() throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for name in ["index.html", "Icon\r", "a.css\n```\napp({})\n```file b.css", " c.css", "ok.css"] { try Data("<p>Hi</p>\rp\r\n```".utf8).write(to: folder.appending(path: name)) }
    let crate = try Crate.open([folder]), source = try crate.packed().source
    #expect(crate.files.keys.sorted() == ["index.html", "ok.css"])
    #expect(source.pages["index.html"] == "<p>Hi</p>\np\n```" && Source(source.text) == source)
  }

  /// A zip can say one size and hold another.
  @Test func aZipCannotLieAboutItsSize() throws {
    func zip(_ size: UInt32) -> Data {
      func little(_ n: UInt32, _ count: Int) -> [UInt8] { (0..<count).map { UInt8(truncatingIfNeeded: n >> (8 * $0)) } }
      let sizes = little(0, 4) + little(5, 4) + little(size, 4) + little(5, 2) + little(0, 2)
      let local = little(0x04034b50, 4) + little(20, 2) + little(0, 8) + sizes + Array("a.txt".utf8) + Array("hello".utf8)
      let list = little(0x02014b50, 4) + little(20, 2) + little(20, 2) + little(0, 8) + sizes + little(0, 14) + Array("a.txt".utf8)
      return Data(local + list + little(0x06054b50, 4) + little(0, 4) + little(1, 2) + little(1, 2) + little(UInt32(list.count), 4) + little(UInt32(local.count), 4) + little(0, 2))
    }
    #expect(try Unzip.files(in: zip(5)) == ["a.txt": Data("hello".utf8)])
    #expect(throws: Problem.self) { try Unzip.files(in: zip(1)) }
  }

  @Test func aSiteIsNeverTakenForAnythingElse() async throws {
    let sites = ["https://API.Example.com/a": "api.example.com", "https://linear/x": nil, "https://localhost/": nil, "http://example.com": nil, "https://your%20agent/": nil, "https://your.agent/": "your.agent"]
    for (address, site) in sites { #expect(URL(string: address).flatMap(Outside.site) == site, "\(address)") }
    #expect(AppRecord.source(AppRecord.agent) == nil && AppRecord.source(AppRecord.opening("mailto")) == nil && AppRecord.source("linear/make") == "linear")
    #expect(AppRecord.site(AppRecord.opening("a.com")) == "a.com" && AppRecord.site(AppRecord.agent) == nil && AppRecord.site("linear/v1.make") == nil && AppRecord.site(AppRecord.opening("zoom.us:")) == nil)
    // It can send someone around itself, and nowhere else.
    let guide = Outside.Guide(site: "a.com"), task = URLSession.shared.dataTask(with: URL(string: "https://a.com")!), moved = HTTPURLResponse(url: URL(string: "https://a.com")!, statusCode: 302, httpVersion: nil, headerFields: nil)!
    for (to, goes) in ["https://a.com/b": true, "https://b.com/": false, "http://a.com/": false] {
      guide.urlSession(.shared, task: task, willPerformHTTPRedirection: moved, newRequest: URLRequest(url: URL(string: to)!)) { #expect(($0 != nil) == goes, "\(to)") }
    }
  }

  /// Numbers no phone can count to, half an emoji, and a page that won't take no for an answer.
  @Test func oddMessagesDoNoHarm() async throws {
    var saved: String?
    let app = MiniApp(code: web("<p>Hi</p>"), state: nil, tint: .blue, save: { state, _ in if let state { saved = state } })
    try await shown(app) { host in
      for number in [1e300, .infinity, .nan, -1.5] { for kind in ["error", "ask", "stop", "height"] {
        host.receive(.object(["kind": .string(kind), "name": .string("no"), "id": .number(number), "line": .number(number), "height": .number(number)]))
      } }
      _ = try await host.run("localStorage.half = 'a\\ud83d'; localStorage.whole = '\\ud83d\\ude00 \\\\ud83d'; return 1")
      try await until { saved?.contains("half") == true }
      let kept = try JSONDecoder().decode(JSON.self, from: Data(#require(saved).utf8))["saved"]?["local"]
      #expect(kept?["half"] == .string("a\u{fffd}") && kept?["whole"] == .string("😀 \\ud83d"))

      let load = "return await fetch('https://example.com/').then(() => 'in', (e) => e.message)"
      async let first = host.run(load)
      try await until { app.question != nil }
      app.answer(try #require(app.question), yes: false)
      #expect(try await first.contains("allow"))
      #expect(try await host.run(load).contains("allow") && app.question == nil)
      // Closing it answers whatever is still waiting.
      async let last = app.permit("other.com", "", "")
      try await until { app.question != nil }
      app.close()
      #expect(await last == false && app.question == nil)
    }
  }

  @Test func linksDoWhatThePageMeant() async throws {
    let html = """
      <a id=a href="#two">1</a><a id=b href="#three" onclick="return false">2</a><a id=c href="#four">3</a><a id=d href="javascript:ran = true">4</a>
      <svg><a id=e href="#five"><text>5</text></a></svg><script>ran = false; c.addEventListener("click", (e) => e.preventDefault())</script>
      """
    let app = MiniApp(code: web(html), state: nil, tint: .blue)
    try await shown(app) { host in
      let tap = { (id: String) in try await host.run("\(id).dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true })); await new Promise((r) => setTimeout(r, 80)); return location.hash + ran") }
      for (id, then) in [("a", "#twofalse"), ("b", "#twofalse"), ("c", "#twofalse"), ("d", "#twotrue"), ("e", "#fivetrue")] { #expect(try await tap(id) == then, "\(id)") }
      // Things that are never put on the page still work.
      #expect(try await host.run("const i = document.createElement('input'); i.type = 'checkbox'; let n = 0; i.onclick = () => n++; i.click(); i.dispatchEvent(new MouseEvent('click')); return n + '' + i.checked") == "2false")
      // A page can pretend a link was tapped, so the first time the person is asked.
      host.leave("https://example.com/?a=1")
      try await until { app.question != nil }
      #expect(app.question?.title == "Open example.com?" && app.question?.action == "Open")
      app.answer(try #require(app.question), yes: false)
      host.leave("https://example.com/?a=2")
      try await Task.sleep(for: .milliseconds(50))
      #expect(app.question == nil)
      // Another app is another matter, whatever its address says.
      host.leave("zoomus://example.com/join")
      try await until { app.question != nil }
      #expect(app.question?.title == "Open another app?" && app.question?.message.contains("zoomus:") == true)
      app.answer(try #require(app.question), yes: false)
      host.leave("wheel-page://unpkg.com/a.js")
      try await until { app.question != nil }
      #expect(app.question?.title == "Open unpkg.com?")
    }
    app.close()
  }

  /// Moving about in a page and then loading it again used to bring back what was saved at the start.
  @Test func aReloadHasEverythingSaved() async throws {
    let app = MiniApp(code: web("<p id=n></p><script>n.textContent = localStorage.n ?? 'none'</script>"), state: nil, tint: .blue)
    try await shown(app) { host in
      try await host.says("none", "n.textContent")
      _ = try await host.run("localStorage.n = 'kept'; location.hash = 'x'; return 1")
      try await Task.sleep(for: .milliseconds(100))
      host.view.reload()
      try await host.says("kept", "document.getElementById('n')?.textContent ?? ''")
    }
    app.close()
  }

  @Test func theSameFileCanBeLoadedInTwoWays() async {
    let site = Site(home: "index.html", source: Source(script: "", pages: ["index.html": "<p>"], files: ["a.css": "p { }"]), isWeb: true)
    let plain = await site.answer(URL(string: "wheel-page://app/a.css")!), style = await site.answer(URL(string: "wheel-page://app/a.css?style")!)
    #expect(plain.type == "text/css" && style.type == "text/javascript")
    #expect(site.hasPage(URL(string: "wheel-page://app/")!) && !site.hasPage(URL(string: "https://app/")!))
  }

  /// A page words its own errors, so with something private in it, the agent only hears that there was one.
  @Test func errorsDoNotCarryWhatIsPrivate() {
    let code = web("<p>Hi</p>"), said = "In index.html: Sam owes 40 (line 12)", job = { Maker.Job(request: "fix it", code: code, isPrivate: $0, problem: Problem(message: "Sam owes 40"), flaws: [said], faults: [said]) }
    #expect(!Maker.opening(job(true)).contains("Sam") && Maker.opening(job(true)).contains("(line 12)") && Maker.opening(job(false)).contains("Sam"))
    #expect(Maker.veil("Can't use Call Sam", in: counter, state: #"{"notes":"[{\"title\":\"Call Sam\"}]"}"#) == "Can't use …")
  }

  @Test func whatWasAllowedDoesNotOutliveThePage() async throws {
    let library = library(), page = Maker.Made(code: web("<p>Hi</p>"), note: "", checked: Checked(name: "A")), plain = Maker.Made(code: counter, note: "", checked: Checked(name: "B"))
    let allow = { (id: String) in var app = try #require(library[id]); app.allowed = ["a.com"]; library.save(app) }
    for made in [plain, plain, page] { try library.add(made, to: "app", request: "") }
    try allow("app")
    await library.use(version: 2, of: "app")
    #expect(library["app"]?.allowed == [])
    try allow("app")
    await library.use(version: 1, of: "app")
    #expect(library["app"]?.allowed == ["a.com"])
    // One that's used together stops being that once it's a page.
    library.share("app")
    #expect(library["app"]?.seat != nil)
    await library.use(version: 3, of: "app")
    #expect(library["app"]?.seat == nil && library["app"]?.allowed == [])
  }

  /// Newer files take the place of whatever the agent was still doing to the old ones.
  @Test func newerFilesEndAChange() async throws {
    let library = library(), brought = Importer.Brought(made: .init(code: web("<p>Hi</p>"), note: "", checked: Checked(name: "A")), notes: [], flaws: [], canAdapt: false), id = try library.bring(brought, named: "a.zip")
    library.change(id, "Make it blue", with: Script(["Never mind"]))
    #expect(library.jobs[id] != nil)
    _ = try library.bring(brought, named: "b.zip", over: id)
    #expect(library.jobs[id] == nil && library[id]?.current == 2)
  }
}

private extension PageHost {
  /// Runs an expression in the page, which may wait for things.
  func js(_ code: String) async throws -> String { try await run("return \(code.contains(",") && !code.hasPrefix("(") && !code.hasPrefix("String") ? "(\(code))" : code)") }
  func run(_ code: String) async throws -> String {
    let answer = try await view.callAsyncJavaScript(code, contentWorld: .page)
    return answer.map { "\($0)" } ?? ""
  }
}
private extension PageHost {
  /// Waits for an expression to come to this.
  func says(_ wanted: String, _ code: String) async throws {
    var now = ""
    for _ in 0..<60 { now = try await js(code); if now == wanted { return }; try await Task.sleep(for: .milliseconds(50)) }
    #expect(now == wanted)
  }
}
private func shown(_ app: MiniApp, _ work: (PageHost) async throws -> Void) async throws {
  let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first }
  let node = try #require(app.tree?.all("Page").first), host = try #require(app.page(node)), window = try #require(windows.first)
  host.view.frame = window.bounds
  window.insertSubview(host.view, at: 0)
  defer { host.view.removeFromSuperview() }
  try await until { host.ready }
  try await work(host)
}
