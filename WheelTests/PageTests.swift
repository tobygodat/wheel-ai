import Foundation
import Network
import SwiftUI
import Synchronization
import Testing
import UIKit
@testable import Wheel

private let tally = Source(script: """
app({ name: "Tally", icon: { symbol: "plus", color: "teal" }, state: { n: 2 },
  view: (s) => Screen("Tally", { full: true }, Page("Board", { data: { n: s.n }, add(by) { s.n += by } })) })
""", pages: ["Board": """
<main style="padding: env(safe-area-inset-top) 16px 40px"><h1 id="n"></h1><button style="min-height:44px" onclick="wheel.send('add', 3)">Add three</button></main>
<script>wheel.show((d) => { n.textContent = d.n; });</script>
"""]).text

private func page(_ html: String, full: Bool = false, data: JSON = .null) -> String {
  Source(script: #"app({ name: "A", icon: { symbol: "plus" }, view: () => Screen("A", { full: \#(full) }, Page("P", { data: \#(data.text), go() {} })) })"#, pages: ["P": html]).text
}

@Suite(.serialized) struct PageTests {
  // MARK: The file

  @Test func aFileKeepsItsScriptAndPagesApart() {
    let source = Source("const a = 1;\n\n```html Sky map\n<p>One</p>\n<p>Two</p>\n```\n\n```html Board\n<b>3</b>\n```")
    #expect(source.script == "const a = 1;")
    #expect(source.pages == ["Sky map": "<p>One</p>\n<p>Two</p>", "Board": "<b>3</b>"])
    #expect(Source(source.text) == source)
    #expect(Source("app({})").text == "app({})")
  }

  @Test func aChangeOnlyNeedsTheBlocksThatChange() throws {
    let old = Source(script: #"app({ view: () => Screen(Page("P"), Page("Q")) })"#, pages: ["P": "<p>old</p>", "Q": "<p>q</p>"]).text
    let page = Source(try #require(Maker.split("Bluer now.\n\n```html P\n<p>new</p>\n```", over: old)).code)
    #expect(page == Source(script: #"app({ view: () => Screen(Page("P"), Page("Q")) })"#, pages: ["P": "<p>new</p>", "Q": "<p>q</p>"]))
    let script = Source(try #require(Maker.split("Gone.\n```js\napp({ view: () => Screen(Page(\"P\")) })\n```", over: old)).code)
    #expect(script.pages == ["P": "<p>old</p>"])
    #expect(Maker.split("Just a page.\n```html P\n<p>new</p>\n```") == nil)
  }

  @Test func theReaderFollowsPagesAsTheyAreWritten() {
    var reader = Reader()
    _ = reader.add("Here.\n```js\napp({ view: () => Screen(Page(\"Sky\", {}), Button(\"Add\", { part: \"Add\" })) })\n```\n")
    #expect(reader.parts == ["Sky", "Add"])
    _ = reader.add("```html Sky\n<p>part: \"Not one\"</p>\n")
    #expect(reader.parts == ["Add", "Sky"])
  }

  // MARK: Running

  @Test func aPageDrawsTheDataAndChangesIt() async throws {
    var saved: String?
    let app = MiniApp(code: tally, state: nil, tint: .teal, save: { state, _ in if let state { saved = state } })
    let node = try #require(app.tree?.first { $0.kind == "Page" }), host = try #require(app.page(node))
    try await onScreen(host) {
      try await until { host.ready }
      #expect(try await host.view.evaluateJavaScript("n.textContent") as? String == "2")
      _ = try await host.view.evaluateJavaScript("document.querySelector('button').click()")
      try await until { saved != nil }
      #expect(saved == #"{"n":5}"#)
      let now = try #require(app.tree?.first { $0.kind == "Page" })
      host.show(try #require(now["data"]))
      #expect(try await host.view.evaluateJavaScript("n.textContent") as? String == "5")
      // The same page is still there for the next drawing.
      #expect(app.page(now) === host)
    }
  }

  @Test func aBrokenPageSaysWhere() async throws {
    let app = MiniApp(code: page("<p>Hi</p>\n<script>\nmissing.thing();\n</script>"), state: nil, tint: .blue)
    let node = try #require(app.tree?.first { $0.kind == "Page" }), host = try #require(app.page(node))
    try await onScreen(host) { try await until { app.problem != nil } }
    #expect(app.problem?.line == 3)
    #expect(app.problem?.message.contains("In the page \"P\"") == true)
  }

  @Test func aPageThatBreaksLaterStays() async throws {
    let app = MiniApp(code: page("<button onclick=\"missing.thing()\">Go</button>"), state: nil, tint: .blue)
    let node = try #require(app.tree?.first { $0.kind == "Page" }), host = try #require(app.page(node))
    try await onScreen(host) {
      try await until { host.ready }
      for expected in [true, false] {
        _ = try await host.view.evaluateJavaScript("setTimeout(() => document.querySelector('button').click()); 1")
        try await Task.sleep(for: .milliseconds(300))
        #expect(app.problem == nil && (app.question != nil) == expected)
        if let question = app.question { app.answer(question, yes: false) }
      }
    }
  }

  // MARK: The check

  @Test func theCheckPassesAWorkingPage() async {
    #expect(await Checker.check(code: tally, state: nil).problems == [])
  }

  @Test(arguments: [
    ("<button id=b style='height:44px;width:80px'>Break</button><script>b.addEventListener('click', () => missing.thing())</script>", false, "After using \"Break\": Can't find variable: missing"),
    ("<button style='height:44px;width:80px' onclick='missing.thing()'>Break</button>", false, "Use addEventListener"),
    ("<button style='height:44px;width:80px' onclick='wheel.send(\"nope\")'>Send</button>", false, "has no nope handler"),
    ("<div class='strip' style='width:900px;height:40px;background:red'>Wide</div>", false, "class=\"strip\""),
    ("<button style='width:16px;height:16px;background:red'></button><p>Hi</p>", false, "Fingers need about 44"),
    ("<div style='min-height:100vh;padding:20px'>Hi</div><p>More</p>", false, "keeps growing"),
    ("<h1>Title</h1>", true, "under the clock"),
    ("<div style='height:300px'></div>", false, "Nothing shows up"),
    ("", false, "empty"),
    ("<p>Hi</p><script>fetch('https://example.com/x.json').catch(() => {})</script>", false, "tried to load https://example.com"),
    ("<p>Hi</p><script>localStorage.x = 1</script>", false, "can't store anything"),
    ("<p>Hi</p><script>while (true) {}</script>", false, "never finished loading"),
    ("<p>Hi</p><button style='height:44px' onclick='while(true){}'>Spin</button>", false, "stopped responding"),
    ("<p>Hi</p><script src='https://cdnjs.cloudflare.com/ajax/libs/not-a-library/1.0.0/x.js'></script>", false, "Couldn't load"),
  ]) func theCheckCatches(html: String, full: Bool, clue: String) async {
    let checked = await Checker.check(code: page(html, full: full), state: nil)
    #expect(checked.problems.contains { $0.contains(clue) }, "\(checked.problems)")
  }

  /// With no buttons of its own at the top, an app has everything below the clock.
  @Test(arguments: [("", true), ("toolbar: [Button(\"Add\", () => {})]", false)]) func aFullPageGetsTheTopOfTheScreen(toolbar: String, fits: Bool) async {
    let script = "app({ name: \"A\", icon: { symbol: \"plus\" }, view: () => Screen(\"A\", { full: true, \(toolbar) }, Page(\"P\")) })"
    let checked = await Checker.check(code: Source(script: script, pages: ["P": "<div style='height:70px'></div><h1 style='margin:0'>Title</h1>"]).text, state: nil)
    #expect(checked.problems.contains { $0.contains("under the clock") } != fits, "\(checked.problems)")
  }

  @Test func theCheckMissesNoPage() async {
    let gone = await Checker.check(code: #"app({ name: "A", icon: { symbol: "plus" }, view: () => Screen("A", Page("Sky")) })"#, state: nil)
    #expect(gone.problems.contains { $0.contains("```html Sky") }, "\(gone.problems)")
    // One screen in, with a handler that breaks.
    let deep = await Checker.check(code: Source(script: #"app({ name: "A", icon: { symbol: "plus" }, state: { items: ["x"] }, view: (s) => Screen("A", s.items.map((i) => Link(i, () => Screen(i, Page("P", { data: i, go() { s.gone.push(1) } }))))) })"#,
                                                  pages: ["P": "<button style='height:44px;width:80px' onclick='wheel.send(\"go\")'>Go</button>"]).text, state: nil)
    #expect(deep.problems.contains { $0.contains("Handling \"go\" broke") }, "\(deep.problems)")
  }

  // MARK: Colors

  @Test func unreadableThemesAreCaught() {
    #expect(Theme(.object(["background": .string("#F6F1E7")])).problems.count == 1)
    #expect(Theme(.object(["background": .string("#F6F1E7"), "mode": .string("light")])).problems == [])
    #expect(Theme(.object(["background": .object(["light": .string("#F6F1E7"), "dark": .string("#17140F")])])).problems == [])
    #expect(Theme(nil).problems == [])
  }

  @Test(arguments: ["#F7E94A", "#101030", "#FFFFFF", "#000000", "#B4532A"]) func anyMainColorCanBeSeen(hex: String) throws {
    let tint = try #require(Palette.tint(hex))
    #expect(Palette.contrast(tint, .white, .light) >= 2.95)
    #expect(Palette.contrast(tint, .black, .dark) >= 2.95)
  }

  // MARK: No way out

  /// Something to knock on, and how often that happened.
  private final class Door: Sendable {
    let knocks = Mutex(0), open = Mutex(0)
    private let tcp: NWListener, udp: NWListener
    init() throws {
      tcp = try NWListener(using: .tcp); udp = try NWListener(using: .udp)
      for listener in [tcp, udp] {
        listener.newConnectionHandler = { [weak self] caller in self?.knocks.withLock { $0 += 1 }; caller.cancel() }
        listener.stateUpdateHandler = { [weak self] state in if case .ready = state { self?.open.withLock { $0 += 1 } } }
        listener.start(queue: .global())
      }
    }
    /// SITE, TCP and UDP stand for this door.
    func address(_ html: String) -> String {
      html.replacing("SITE", with: "http://127.0.0.1:\(tcp.port!.rawValue)").replacing("TCP", with: "\(tcp.port!.rawValue)").replacing("UDP", with: "\(udp.port!.rawValue)")
    }
    deinit { tcp.cancel(); udp.cancel() }
  }

  private static let call = "new R({ iceServers: [{ urls: 'stun:127.0.0.1:UDP' }] }); p.createDataChannel('x'); p.createOffer().then((o) => p.setLocalDescription(o))"
  private static let ways: [(name: String, html: String)] = [
    ("stylesheet", "<link rel=stylesheet href='SITE/a.css'>"), ("preconnect", "<link rel=preconnect href='SITE'>"), ("dns-prefetch", "<link rel=dns-prefetch href='SITE'>"), ("prefetch", "<link rel=prefetch href='SITE/b'>"),
    ("preload", "<link rel=preload as=image href='SITE/c'>"), ("modulepreload", "<link rel=modulepreload href='SITE/d.js'>"), ("icon", "<link rel=icon href='SITE/e.ico'>"), ("script", "<script src='SITE/a.js'></script>"),
    ("late preconnect", "<script>const k = document.createElement('link'); k.rel = 'preconnect'; k.href = 'SITE'; document.head.append(k)</script>"),
    ("image", "<img src='SITE/f.png'>"), ("svg image", "<svg><image href='SITE/s.png'/><use href='SITE/t.svg#a'/></svg>"), ("video", "<video src='SITE/g.mp4'></video><audio src='SITE/h.mp3'></audio>"), ("object", "<object data='SITE/i'></object><embed src='SITE/j'>"),
    ("css urls", "<style>@import 'SITE/o.css'; @font-face { font-family: x; src: url(SITE/p.woff2) } p { font-family: x; background: url(SITE/q.png); mask: url(SITE/r.svg) }</style>"),
    ("fetch", "<script>fetch('SITE/1', { mode: 'no-cors' })</script>"), ("xhr", "<script>const x = new XMLHttpRequest(); x.open('GET', 'SITE/2'); x.send()</script>"), ("beacon", "<script>navigator.sendBeacon('SITE/3', 'x')</script>"),
    ("socket", "<script>new WebSocket('ws://127.0.0.1:TCP/')</script>"), ("events", "<script>new EventSource('SITE/4')</script>"), ("import", "<script>import('SITE/5.js')</script>"),
    ("worker", "<script>new Worker(URL.createObjectURL(new Blob([\"fetch('SITE/6');importScripts('SITE/7.js')\"])))</script>"),
    ("open", "<script>window.open('SITE/8')</script>"), ("form", "<form id=f action='SITE/u' method=post><input name=a></form><script>f.submit(); f.requestSubmit()</script>"),
    ("location", "<script>setTimeout(() => { location.href = 'SITE/10' }, 200)</script>"), ("refresh", "<meta http-equiv=refresh content='0;url=SITE/9'>"),
    ("link", "<a id=l href='SITE/v' ping='SITE/w'>x</a><script>l.click()</script>"), ("new window link", "<a id=l target=_blank href='SITE/v'>x</a><script>l.click()</script>"),
    ("link off the page", "<script>const a = document.createElement('a'); a.href = 'SITE/v'; a.click(); a.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }))</script>"),
    ("lying click", "<script>const a = document.createElement('a'); a.href = 'SITE/v'; const e = new MouseEvent('click', { cancelable: true }); Object.defineProperty(e, 'type', { value: 'x' }); a.dispatchEvent(e)</script>"),
    ("hidden link", "<div id=h></div><script>const r = h.attachShadow({ mode: 'closed' }); r.innerHTML = '<a href=\"SITE/v\"><b>x</b></a>'; r.firstChild.click(); r.firstChild.firstChild.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }))</script>"),
    ("svg link", "<svg><a id=l href='SITE/v'><text y=20>x</text></a></svg><script>l.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }))</script>"),
    ("math link", "<math><mi id=l href='SITE/v'>x</mi></math><script>l.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }))</script>"),
    ("link with its checks taken away", "<a id=l href='SITE/v'>x</a><script>Event.prototype.composedPath = () => []; Element.prototype.hasAttribute = () => false; Event.prototype.preventDefault = () => {}; Array.prototype.find = () => undefined; l.click()</script>"),
    ("link that says it's in the page", "<a id=l href='SITE/v'>x</a><script>Element.prototype.getAttribute = () => 'javascript:0'; String.prototype.startsWith = () => true; URL = class { protocol = 'wheel-page:' }; l.click()</script>"),
    ("link that changes when it's used", "<a id=l href='#x'>x</a><a id=m>y</a><script>for (const a of [l, m]) { a.addEventListener('click', () => { a.href = 'SITE/v' }); a.click() }</script>"),
    ("click that can't be stopped", "<a id=l href='SITE/v'>x</a><script>l.dispatchEvent(new MouseEvent('click'))</script>"),
    ("another button", "<a id=l href='SITE/v'>x</a><script>l.dispatchEvent(new MouseEvent('auxclick', { bubbles: true, button: 1 })); l.dispatchEvent(new PointerEvent('auxclick', { cancelable: true, button: 1 }))</script>"),
    ("link inside something loose", "<script>const s = document.createElement('div'); s.innerHTML = \"<a href='SITE/v'><b>x</b></a>\"; s.firstChild.firstChild.click(); s.querySelector('b').dispatchEvent(new MouseEvent('click', { bubbles: true }))</script>"),
    ("link used by a frame", "<iframe></iframe><script>const a = document.createElement('a'); a.href = 'SITE/v'; const w = window[0]; w.HTMLElement.prototype.click.call(a); w.EventTarget.prototype.dispatchEvent.call(a, new MouseEvent('click', { bubbles: true, cancelable: true }))</script>"),
    ("link in a frame", "<iframe></iframe><script>const d = window[0].document, a = d.createElement('a'); a.href = 'SITE/v'; a.target = '_top'; d.body.append(a); a.click()</script>"),
    ("link on a page written later", "<script>setTimeout(() => { document.open(); document.write(\"<a id=l href='SITE/v'>x</a>\"); document.close(); document.getElementById('l').click() }, 100)</script>"),
    ("link around a slot", "<div><template shadowrootmode=closed><a href='SITE/v'><slot></slot></a></template><b id=b>x</b></div><script>b.click()</script>"),
    ("link around a written slot", "<script>document.write(\"<div><template shadowrootmode=closed><a href='SITE/v'><slot></slot></a></template><b id=b>x</b></div>\"); b.click()</script>"),
    ("frame", "<iframe src='SITE/k'></iframe>"), ("written frame", "<iframe srcdoc=\"<link rel=preconnect href='SITE'><img src='SITE/l'><a id=l target=_top href='SITE/v'>x</a><script>l.click(); fetch('SITE/n')</script>\"></iframe>"),
    ("call", "<script>const R = RTCPeerConnection, p = \(call)</script>"), ("call from a frame", "<iframe></iframe><script>const R = window[0].RTCPeerConnection, p = \(call)</script>"),
    ("call from a new frame", "<script>const i = document.createElement('iframe'); i.srcdoc = '<p>'; document.body.append(i); const R = i.contentWindow.RTCPeerConnection, p = \(call)</script>"),
    ("call in a written frame", "<iframe srcdoc=\"<script>const R = RTCPeerConnection, p = \(call)</script>\"></iframe>"),
    ("made-up library", "<script>const s = document.createElement('script'); s.src = 'wheel-page://cdnjs.cloudflare.com/ajax/libs/secret/1.0.0/x.js'; document.head.append(s)</script>"),
  ]

  /// Every way out we know of, each with a door of its own to knock on. A page that was brought in is no freer than one an agent wrote.
  @Test(arguments: [false, true]) func nothingAPageDoesReachesTheNetwork(isWeb: Bool) async throws {
    let window = try window(), own = try Door()
    try await until { own.open.withLock { $0 } == 2 }
    // The doors work: the app itself can knock on one.
    _ = try? await URLSession(configuration: .ephemeral).data(from: URL(string: own.address("SITE/"))!)
    #expect(own.knocks.withLock { $0 } > 0)

    var tries: [(name: String, door: Door, host: PageHost)] = [], left: [String] = []
    for way in Self.ways {
      let door = try Door()
      try await until { door.open.withLock { $0 } == 2 }
      let html = "<p>Hi</p>" + door.address(way.html)
      let host = PageHost(name: way.name, site: isWeb ? Site(home: "index.html", source: Source(script: "", pages: ["index.html": html]), isWeb: true) : Site(html: html), data: .null, theme: [:])
      host.leave = { left.append($0) }
      window.insertSubview(host.view, at: 0)
      // The doors are on this same machine, which iOS never uses a proxy for. For the rest of the world there's this too.
      #expect(host.view.configuration.websiteDataStore.proxyConfigurations.count == 1)
      tries.append((way.name, door, host))
    }
    // Dozens of pages starting at once can take a while on a busy Mac.
    try await until(within: 20) { tries.allSatisfy { $0.host.ready } }
    try await Task.sleep(for: .seconds(2))
    for one in tries {
      #expect(one.door.knocks.withLock { $0 } == 0, "\(one.name) got out")
      one.host.view.removeFromSuperview()
    }
    // None of them was really tapped, so no link opens either.
    #expect(left == [])
  }

  @Test func aProblemThatIsAlwaysThereIsSaidOnce() async {
    let checked = await Checker.check(code: page("<p>Hi</p><script>nothing.here = 1</script>"), state: "{}")
    #expect(checked.problems.count == 1 && checked.problems[0].hasPrefix("In the page"), "\(checked.problems)")
  }

  @Test func wordsShowOnAFilledButtonWhateverItsColor() throws {
    let deep = try #require(Palette.tint("#2F7D4F")), pale = try #require(Palette.tint("#F7E7A0"))
    for scheme in [ColorScheme.light, .dark] {
      #expect(Palette.contrast(Palette.label(on: deep), deep, scheme) >= 2.4 && Palette.contrast(Palette.label(on: pale), pale, scheme) >= 2.4)
    }
    #expect(Palette.resolve(Palette.label(on: pale), .dark) == Palette.resolve(.black, .dark))
    for scheme in [ColorScheme.light, .dark] {
      #expect(Palette.resolve(Palette.label(on: .green), scheme) == Palette.resolve(.white, scheme) && Palette.resolve(Palette.label(on: .yellow), scheme) == Palette.resolve(.black, scheme))
    }
  }
}

private func window() throws -> UIWindow {
  let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first }
  return try #require(windows.first)
}
private func onScreen(_ host: PageHost, _ work: () async throws -> Void) async throws {
  try window().insertSubview(host.view, at: 0)
  defer { host.view.removeFromSuperview() }
  try await work()
}
