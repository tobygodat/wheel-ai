import SwiftUI

/// A running mini app. Views read `tree`; taps go in through `send`; whatever the JavaScript
/// changed comes back as the next tree.
@Observable final class MiniApp {
  private(set) var tree: Node?
  private(set) var screens: [String: Node] = [:]
  private(set) var problem: Problem?
  private(set) var code: String
  /// Open screens for each navigation stack: the root's, one per tab, one per sheet.
  private(set) var paths: [String: [String]] = [:]
  /// What the app is asking right now. Anything else it asks waits its turn.
  private(set) var question: Question?
  var sharing: String?
  /// Something that went wrong and that the person wants fixed.
  var fixing: Problem?
  var tint: Color
  private(set) var theme = Theme()

  /// What the person set by hand, on top of what the code draws.
  private(set) var arrangement: Arrangement
  /// While this is on, the screens hold still and their parts can be picked, moved and restyled.
  var arranging = false { didSet { if arranging != oldValue { picked = nil; dress() } } }
  /// The part picked while arranging.
  var picked: String?
  /// A sketch stands in for an app that is still being written.
  let isSketch: Bool
  /// Out of sight, having its picture taken. It leaves the keyboard alone.
  let isPosing: Bool
  /// The tab that's open, by element. Nil for the first.
  var tab: String?

  struct Question: Identifiable {
    let id = UUID()
    var title: String, message: String, action: String, destructive = false, callback: Int? = nil
    /// Set when the app wants something it needs permission for.
    var wish: Wish?
    /// Set when wheel.ai is the one asking.
    var decide: ((Bool) -> Void)?
    var isTrouble = false
    /// Something that happened to it on another phone. That has to reach them, whatever happens to the app in the meantime.
    var isWord = false
  }

  struct Wish {
    /// What to remember if the answer is yes, as in `AppRecord.allowed`.
    var permission: String
    var granted: () -> Void
    var refused: () -> Void
    /// True if a page that was brought in is waiting for this one.
    var isPage = false
  }

  @ObservationIgnored private var engine: Engine?
  /// The web pages on its screens, by element. They stay loaded while something covers them.
  @ObservationIgnored private var pages: [String: PageHost] = [:]
  /// Goes up with each new set of pages. Their code can change when nothing else on the screen does.
  private var edition = 0
  @ObservationIgnored private var source: Source
  var isWeb: Bool { source.isWeb }
  /// The screens as the code drew them.
  @ObservationIgnored private var drawn: Commit?
  @ObservationIgnored private(set) var state: String?
  /// Called whenever it has drawn, for as long as other phones use it too.
  @ObservationIgnored var changed: (() -> Void)?
  @ObservationIgnored var isShared = false
  /// It's shared by another phone, and only that one can have it changed.
  @ObservationIgnored var isGuest = false
  /// This phone's own name in this app, as `me()` gives it.
  @ObservationIgnored let me: String
  /// The data it last started on, and what it had made of that by the time it was first drawn.
  @ObservationIgnored private(set) var loaded: (from: String?, to: String?)
  /// True if the code couldn't even start on the data it has.
  @ObservationIgnored private(set) var isLost = false
  @ObservationIgnored private var waiting: [Question] = []
  @ObservationIgnored private var timers: [Int: Task<Void, Never>] = [:]
  @ObservationIgnored private var allowed: Set<String>
  /// The services and other apps it has ever read from. What it saved from them is still there.
  @ObservationIgnored private var used: Set<String>
  @ObservationIgnored let web = Outside()
  /// What the person said no to since it was opened, so a page that keeps trying doesn't keep asking.
  @ObservationIgnored private var denied: Set<String> = []
  /// Changes and links to other apps only work just after a tap, so nothing happens behind the person's back.
  @ObservationIgnored private var lastTap = Date.distantPast
  /// How many `get`, `tool` and `other` calls haven't been answered yet.
  @ObservationIgnored private var loading = 0
  @ObservationIgnored private let connectors: Connectors?
  @ObservationIgnored private let save: (_ state: String?, _ glance: String?) -> Void
  @ObservationIgnored private let allow: (String) -> Void
  /// What it has already said went wrong on its own, so it doesn't keep saying it.
  @ObservationIgnored private var told: Set<String> = []
  @ObservationIgnored private var lastFall = Date.distantPast
  /// How many times its script took too long and was left behind.
  @ObservationIgnored private(set) var falls = 0
  @ObservationIgnored private let keep: (Arrangement) -> Void
  /// Takes the new list of reminders and says whether to ask the person about them.
  @ObservationIgnored private let remind: ([Reminder]) -> Bool
  @ObservationIgnored private let reminding: (Bool) -> Void
  /// Another app on this phone, by its id.
  @ObservationIgnored private let neighbor: (String) -> Neighbor?
  /// The person's agent, for a page that asks it things. Throws if this app mustn't ask.
  @ObservationIgnored let agent: () throws -> (any Agent)?
  /// What went wrong in a page that was brought in. It carries on, so this waits for the next change.
  @ObservationIgnored private(set) var faults: [String] = []

  init(code: String, state: String?, tint: Color, me: String = "me", allowed: Set<String> = [], used: Set<String> = [], connectors: Connectors? = nil, arrangement: Arrangement = Arrangement(), isSketch: Bool = false, posing: Engine? = nil,
       save: @escaping (String?, String?) -> Void = { _, _ in }, allow: @escaping (String) -> Void = { _ in },
       keep: @escaping (Arrangement) -> Void = { _ in }, remind: @escaping ([Reminder]) -> Bool = { _ in false }, reminding: @escaping (Bool) -> Void = { _ in },
       neighbor: @escaping (String) -> Neighbor? = { _ in nil }, agent: @escaping () throws -> (any Agent)? = { nil }) {
    self.code = code; source = Source(code); self.state = state; self.tint = tint; self.me = me; self.allowed = allowed; self.used = used; self.connectors = connectors
    self.save = save; self.allow = allow; self.keep = keep; self.remind = remind; self.reminding = reminding; self.neighbor = neighbor; self.agent = agent
    self.arrangement = arrangement; self.isSketch = isSketch; isPosing = posing != nil; arranging = isSketch
    if let posing { engine = posing; theme = Theme(try? posing.info()["theme"]) } else { load() }
  }

  /// Newer code that is waiting its turn, so it doesn't take away what the person is in the middle of.
  private(set) var next: String?
  /// True while there's a sheet open or a keyboard up. What's in them isn't saved.
  private var isBusy: Bool { !openSheets.isEmpty || isTyping }
  @ObservationIgnored var isTyping = false { didSet { catchUp() } }
  var openSheets: [String] { ([tree].compactMap(\.self) + screens.values).flatMap { $0.all("Sheet") }.map(\.id).filter { screens[$0] != nil } }

  /// Swaps in new code and keeps the data. The person stays on the screen they were on, if the new code has it too.
  /// `now` doesn't wait for them to finish what they're in the middle of.
  func replace(code: String, now: Bool = false) {
    offered = false
    guard !isBusy || problem != nil || now else { next = code; return }
    let before = paths
    next = nil
    dressing?()
    dressing = nil
    self.code = code
    source = Source(code)
    withAnimation(.smooth) {
      paths = [:]
      load()
      guard problem == nil, before.values.contains(where: { !$0.isEmpty }) else { return }
      paths = before
      perform { try $0.navigate(before.values.flatMap { $0 }) }
    }
  }

  /// New code the person didn't ask for just now. It waits until they say so, or until they next open the app.
  /// `dress` puts on the color and arrangement that go with it.
  func offer(code: String, dress: @escaping () -> Void = {}) {
    // The change they did ask for may still be waiting for a sheet to close. This is that change, only better.
    offered = next == nil || offered
    dressing = dress
    if problem == nil { next = code } else { replace(code: code) }
  }
  @ObservationIgnored private var dressing: (() -> Void)?
  private(set) var offered = false
  func accept() { offered = false; catchUp() }
  private func catchUp() {
    guard let next, !offered, !isBusy else { return }
    // Not from inside the change that closed the sheet.
    Task { if self.next == next, !offered, !isBusy { replace(code: next) } }
  }

  // MARK: Several phones

  /// Works in what another phone did since `base`. False if this app can't show the result. Then it stays as it was.
  func merge(_ theirs: String, since base: String, winning: Bool) -> Bool {
    guard problem == nil, let engine else { return false }
    do {
      let commit = try engine.merge(theirs, since: base, winning: winning)
      withAnimation(.snappy) { apply(commit) }
      return commit.problem == nil
    } catch {
      if engine.isStuck { startOver(after: error) }
      return false
    }
  }

  /// Data from another phone, in the shape this app's code has for it.
  func data(_ text: String) -> String? {
    guard let engine else { return nil }
    do { return try engine.data(state: text) } catch { if engine.isStuck { startOver(after: error) }; return nil }
  }

  /// Starts on data from another phone, for when the code here can't start on what this one has.
  func start(on theirs: String) {
    let mine = state
    state = theirs
    load()
    if isLost { state = mine } else { save(state, nil) }
  }

  func mix(_ first: String, _ second: String, since base: String) -> String? { try? engine?.mix(first, second, since: base) }

  /// The end of a question about letting it see something.
  private var audience: String { isShared ? " Everyone using this app with you can see what it saves." : "" }

  func restart() { paths = [:]; replace(code: next ?? code, now: true) }

  /// Shows what its engine has just drawn, with every screen that's open where it belongs.
  func pose(_ commit: Commit, tab: String? = nil) {
    var stacks: [String: [String]] = [:]
    let nodes = [commit.tree] + commit.screens.values, tabs = commit.tree.kind == "Tabs" ? commit.tree.kids.map(\.id) : []
    let sheets = nodes.flatMap { $0.all("Sheet") }.map(\.id).filter { commit.screens[$0] != nil }
    for link in nodes.flatMap({ $0.all("Link") }).map(\.id).filter({ commit.screens[$0] != nil }).sorted(by: { $0.count < $1.count }) {
      let sheet = sheets.filter { link.hasPrefix($0 + ">") }.max { $0.count < $1.count }
      stacks[sheet ?? tabs.first { link.hasPrefix($0 + "/") } ?? "root", default: []].append(link)
    }
    paths = stacks
    // Whatever is open has to be in front.
    self.tab = tab ?? tabs.first { tab in commit.screens.keys.contains { $0.hasPrefix(tab + "/") } }
    apply(commit)
  }

  /// False while a web page on the screen in front is still on its way, or hasn't been asked for yet.
  var isDrawn: Bool {
    guard let tree else { return true }
    let front = screens.isEmpty ? [tree.kind == "Tabs" ? tree.kids.first { $0.id == tab } ?? tree.kids.first ?? tree : tree] : Array(screens.values)
    return front.flatMap { $0.all("Page") }.allSatisfy { source.pages[$0.string("text") ?? ""] == nil || pages[$0.id]?.ready == true }
  }

  /// Draws again after time away. It may be tomorrow by now.
  func wake() { perform(animated: false) { try $0.redraw() } }

  func close() {
    isClosed = true
    stopAll()
    // They left before they could read these.
    if let later { words.forEach { later($0.title, $0.message) } }
    waiting.removeAll(where: \.isWord)
    if question?.isWord == true { question = nil }
  }
  private var words: [Question] { ([question] + waiting).compactMap { $0 }.filter(\.isWord) }
  /// It can still get new data and new code after that, while the last of it goes out. It just doesn't do anything by itself.
  @ObservationIgnored private var isClosed = false

  private func stopAll() {
    pages.values.forEach { $0.close() }
    // Whatever a page was asking has to hear something.
    let unanswered = ([question] + waiting).compactMap { $0?.wish }.filter(\.isPage)
    if question?.wish?.isPage == true { question = nil }
    waiting.removeAll { $0.wish?.isPage == true }
    unanswered.forEach { $0.refused() }
    denied = []
    timers.values.forEach { $0.cancel() }
    timers = [:]
    pages = [:]
    edition += 1
  }

  private func load() {
    stopAll()
    let unanswered = ([question] + waiting).compactMap { $0?.wish }
    (question, waiting) = (words.first, Array(words.dropFirst()))
    faults = []
    problem = nil
    told = []
    loading = 0
    engine = nil
    isLost = true
    unanswered.forEach { $0.refused() }
    do {
      let engine = try Engine(code: code, host: host())
      self.engine = engine
      theme = Theme(try engine.info()["theme"])
      let first = try engine.start(state: state)
      (loaded, isLost) = ((state, first.state ?? state), false)
      apply(first)
    } catch { stop(error) }
  }

  func send(_ node: Node, _ event: String, _ arg: JSON? = nil, animated: Bool = true) {
    guard node.handles(event) else { return }
    lastTap = .now
    perform(animated: animated) { try $0.call(node.id + ":" + event, arg) }
  }

  // MARK: Pages

  /// The web page an element shows. Nil if the code doesn't have it, as in a sketch.
  func page(_ node: Node) -> PageHost? {
    let name = node.string("text") ?? "", id = node.id
    _ = edition
    if let page = pages[id], page.name == name { return page }
    guard let html = source.pages[name] else { return nil }
    let isWeb = isWeb && node.flag("web"), saved = node.string("storage").flatMap { try? engine?.saved($0) }
    let page = PageHost(name: name, site: isWeb ? Site(home: name, source: source, isWeb: true) : Site(html: html), data: node["data"] ?? .null, theme: theme.css(tint: tint), saved: saved ?? .null)
    page.send = { [weak self] name, value, tapped in
      if tapped { self?.lastTap = .now }
      self?.perform(animated: !isWeb) { try $0.call(id + ":" + name, value) }
    }
    page.leave = { [weak self] in self?.lastTap = .now; if isWeb { self?.follow($0) } else { self?.leave(for: $0) } }
    if isWeb {
      // Somebody else's page may well throw errors and still work, as it does in a browser.
      page.failed = { [weak self] in self?.note($0.localizedDescription) }
      page.blocked = { [weak self] in self?.note("It tried to load \($0), which it isn't allowed to.") }
      if !isPosing { page.helper = Helper(self) }
    } else {
      // One that was already showing still is.
      page.failed = { [weak self, weak page] in if page?.ready == true { self?.trouble($0) } else { self?.stop($0) } }
    }
    // Nobody is holding the phone for an app that's having its picture taken.
    if !isPosing { page.feel = Haptic.play }
    pages[id] = page
    return page
  }

  func note(_ fault: String) { if !faults.contains(fault), faults.count < 8 { faults.append(fault) } }

  func color(_ value: JSON?) -> Color? { Palette.color(value, tint: tint, theme: theme) }
  var ink: Color { theme.color("text") ?? .primary }
  var card: Color { theme.color("card") ?? Color(uiColor: .secondarySystemGroupedBackground) }
  var background: Color { theme.color("background") ?? Color(uiColor: .systemGroupedBackground) }

  /// Pull to refresh. The spinner stays until everything the app asked for has arrived.
  func refresh(_ node: Node) async {
    send(node, "refresh")
    repeat { try? await Task.sleep(for: .milliseconds(100)) } while loading > 0 && problem == nil && !Task.isCancelled
  }

  func revoke(_ permission: String) {
    if allowed.remove(permission) != nil, let source = AppRecord.source(permission) { used.insert(source) }
  }

  func frame(_ node: Node, size: CGSize, time: Double) -> [Stroke] {
    guard problem == nil, let engine else { return [] }
    do { return try engine.frame(node.id, size, time) } catch {
      // This is called while SwiftUI is drawing, when changing state isn't allowed.
      Task { stop(error) }
      return []
    }
  }

  func setPath(_ path: [String], in stack: String) {
    // While posing, only `pose` says what's open. SwiftUI would like a say as sheets come and go.
    guard !isPosing else { return }
    paths[stack] = path
    perform(animated: false) { [paths] in try $0.navigate(paths.values.flatMap { $0 }) }
  }

  /// Opens the screen behind a link on top of the stack it's in.
  func open(_ link: Node) {
    let stack = tree?.kind == "Tabs" ? tree?.kids.first { link.id.hasPrefix($0.id) }?.id ?? "root" : "root"
    picked = nil
    setPath((paths[stack] ?? []) + [link.id], in: stack)
  }

  func answer(_ asked: Question, yes: Bool) {
    guard question?.id == asked.id else { return }
    question = nil
    lastTap = .now
    if let decide = asked.decide { decide(yes) } else if let wish = asked.wish {
      if yes { allowed.insert(wish.permission); allow(wish.permission) } else { denied.insert(wish.permission) }
      // One answer covers everything the app wants with that permission.
      let same = waiting.compactMap(\.wish).filter { $0.permission == wish.permission }
      waiting.removeAll { $0.wish?.permission == wish.permission }
      for one in [wish] + same { if yes { one.granted() } else { one.refused() } }
    } else if yes, let callback = asked.callback {
      perform { try $0.answer(callback, ok: true) }
    }
    if question == nil, problem == nil, !waiting.isEmpty { question = waiting.removeFirst() }
  }

  /// Asks the person for a page that was brought in, unless they've already said. It can ask as often as it likes, so a no
  /// counts until the app is next opened.
  func permit(_ permission: String, _ title: String, _ message: String, action: String = "Allow") async -> Bool {
    if allowed.contains(permission) { return true }
    guard !isPosing, !Task.isCancelled, !denied.contains(permission) else { return false }
    return await withCheckedContinuation { answer in
      ask(Question(title: title, message: message, action: action, wish: Wish(permission: permission, granted: { answer.resume(returning: true) }, refused: { answer.resume(returning: false) }, isPage: true)))
    }
  }

  /// Opens a link from a page that was brought in. The page can pretend one was tapped, and an address can carry
  /// something away, so the person is asked once about each place.
  private func follow(_ address: String) {
    let address = Self.plain(address)
    guard let url = URL(string: address), let scheme = url.scheme?.lowercased() else { return }
    let isSite = ["http", "https"].contains(scheme)
    // No site's name has a colon in it, so a yes to a site is never a yes to another app.
    guard let place = isSite ? url.host()?.lowercased() : scheme + ":", !place.isEmpty else { return }
    Task {
      guard await permit(AppRecord.opening(place), "Open \(isSite ? place : "another app")?", (isSite ? "This app has a link to \(place)." : "This app has a link that starts with “\(place)”, which another app opens.") + warning, action: "Open") else { return }
      lastTap = .now
      leave(for: address)
    }
  }

  private func ask(_ new: Question) {
    if question == nil { question = new } else { waiting.append(new) }
  }

  private func perform(animated: Bool = true, _ work: (Engine) throws -> Commit) {
    guard problem == nil, let engine else { return }
    do {
      let commit = try work(engine)
      if animated { withAnimation(.snappy) { apply(commit) } } else { apply(commit) }
      if let slip = commit.problem { trouble(slip.problem, undone: slip.undone) }
    } catch { if engine.isStuck { startOver(after: error) } else { stop(error) } }
  }

  /// A script that never ends can't be stopped, only left behind. A new engine carries on from what was saved.
  private func startOver(after error: Error) {
    // Every one left behind keeps a processor busy until wheel.ai is quit.
    guard lastFall < .now.addingTimeInterval(-20), falls < 3 else { return stop(error) }
    (lastFall, falls) = (.now, falls + 1)
    let before = paths
    paths = [:]
    load()
    guard problem == nil else { return }
    if before.values.contains(where: { !$0.isEmpty }) {
      if let commit = try? engine?.navigate(before.values.flatMap { $0 }), commit.problem == nil { paths = before; apply(commit) } else { load() }
    }
    if problem == nil { trouble(error as? Problem ?? Problem(message: error.localizedDescription)) }
  }

  /// Says that something went wrong and offers to have it fixed. The app stays as it is. A guest can't have it fixed, so
  /// the second time it's offered a way out: what fails may be closing the sheet it's in.
  private func trouble(_ problem: Problem, undone: Bool = false) {
    let isNew = told.insert(problem.message).inserted
    guard !isPosing, !isSketch, undone || isNew, question?.isTrouble != true, !waiting.contains(where: \.isTrouble) else { return }
    // The fix waits for them to be done here, and being done here may be what fails.
    if undone, next != nil, !offered { Task { replace(code: next ?? code, now: true) }; return }
    Haptic.play("error")
    let title = undone ? "That didn't work" : "Something went wrong", message = undone ? "Everything is the way it was before." : "What you've saved is still there."
    if isGuest {
      ask(Question(title: title, message: message + " Only the phone that shares this app can have it fixed.", action: isNew ? "" : "Start Again", decide: isNew ? nil : { [weak self] in if $0 { self?.restart() } }, isTrouble: true))
    } else {
      ask(Question(title: title, message: message, action: "Ask Agent to Fix It", decide: { [weak self] in if $0 { self?.fixing = problem } }, isTrouble: true))
    }
  }

  private func apply(_ commit: Commit) {
    drawn = commit
    if !isPosing, commit.screens.keys.contains(where: { screens[$0] == nil }) {
      // Something is opening over a text field. iOS would bring that field's keyboard back once it closes.
      UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
    dress()
    // A screen can vanish under the person, for example when they delete the item it shows.
    for (stack, path) in paths {
      let alive = Array(path.prefix { commit.screens[$0] != nil })
      if alive != path { paths[stack] = alive }
    }
    if let new = commit.state { state = new }
    if commit.state != nil || commit.glance != nil { save(commit.state, commit.glance) }
    if let list = commit.reminders, remind(list) { askToRemind(list) }
    if next != nil { catchUp() }
    changed?()
  }

  /// Once, when there is first something to remind them of, with that as the example.
  private func askToRemind(_ list: [Reminder]) {
    guard question?.decide == nil || question?.isTrouble == true, !waiting.contains(where: { $0.decide != nil && !$0.isTrouble }),
          let (first, when) = list.compactMap({ one in one.slots(after: .now).first.map { (one, $0.next) } }).min(by: { $0.1 < $1.1 }) else { return }
    ask(Question(title: "Let this app remind you?", message: "The first would be “\(first.title)”, \(when.formatted(.dateTime.weekday(.wide).month().day().hour().minute())).", action: "Allow", decide: reminding))
  }

  /// Something wheel.ai has to say about this app.
  func tell(_ title: String, _ message: String) { ask(Question(title: title, message: message, action: "")) }

  /// Tells them what came from another phone. If they aren't looking, that waits until they are.
  func pass(_ title: String, _ message: String) { if let later { later(title, message) } else { ask(Question(title: title, message: message, action: "", isWord: true)) } }
  /// Takes what there is to say once nobody is looking at the app any more.
  @ObservationIgnored var later: ((_ title: String, _ message: String) -> Void)?

  /// Puts what the person set by hand on top of what the code drew.
  private func dress() {
    guard let drawn else { return }
    if !isSketch {
      let settled = ([drawn.tree] + drawn.screens.values).reduce(arrangement) { $0.settled(on: $1) }
      if settled != arrangement { arrangement = settled; keep(settled) }
    }
    let tree = arrangement.applied(to: drawn.tree, arranging: arranging), screens = drawn.screens.mapValues { arrangement.applied(to: $0, arranging: arranging) }
    if self.tree != tree { self.tree = tree }
    if self.screens != screens { self.screens = screens }
    if !pages.isEmpty {
      let here = Set(([tree] + screens.values).flatMap { $0.all("Page").map(\.id) })
      let gone = pages.filter { !here.contains($0.key) }
      pages = pages.filter { here.contains($0.key) }
      gone.values.forEach { $0.close() }
    }
  }

  func arrange(_ change: (inout Arrangement) -> Void) {
    var new = arrangement
    change(&new)
    guard new != arrangement else { return }
    wear(new)
    keep(new)
  }

  func wear(_ new: Arrangement) {
    guard new != arrangement else { return }
    arrangement = new
    dress()
  }

  /// Gives a part a new title. An empty one brings back what the code says.
  func rename(_ part: Node, _ title: String) {
    guard let name = part.string("part"), let shown = part.string("text"), title != shown else { return }
    arrange {
      $0.parts[name, default: .init()].title = Arrangement.swap($0.parts[name]?.title, shown: shown, to: title)
      // What the finished app will say there isn't known yet.
      if isSketch { $0.parts[name]?.title?.was = nil }
    }
  }

  private func stop(_ error: Error) {
    let problem = error as? Problem ?? Problem(message: error.localizedDescription)
    timers.values.forEach { $0.cancel() }
    timers = [:]
    self.problem = problem
  }

  private func host() -> Host {
    // These arrive on the engine's thread while the main thread waits for it, so each one hops over.
    Host(
      me: me,
      // The script keeps what went wrong until it next draws.
      fail: { [weak self] _ in Task { @MainActor in self?.perform { try $0.redraw() } } },
      haptic: { kind in Task { @MainActor in Haptic.play(kind) } },
      copy: { text in Task { @MainActor in UIPasteboard.general.string = text } },
      share: { [weak self] text in Task { @MainActor in self?.sharing = text } },
      back: { [weak self] in Task { @MainActor in self?.goBack() } },
      ask: { [weak self] title, message, action, destructive, callback in
        Task { @MainActor in self?.ask(Question(title: title, message: message, action: action, destructive: destructive, callback: callback)) }
      },
      get: { [weak self] url, callback in Task { @MainActor in self?.loading += 1; self?.request(url, callback) } },
      tool: { [weak self] connector, name, arguments, callback in Task { @MainActor in self?.loading += 1; self?.use(connector, name, arguments, callback) } },
      other: { [weak self] id, callback in Task { @MainActor in self?.loading += 1; self?.read(id, callback) } },
      open: { [weak self] address in Task { @MainActor in self?.leave(for: address) } },
      timer: { [weak self] id, seconds, repeats in Task { @MainActor in self?.startTimer(id, seconds, repeats) } },
      cancel: { [weak self] id in Task { @MainActor in self?.timers.removeValue(forKey: id)?.cancel() } }
    )
  }

  private func goBack() {
    guard let (stack, path) = paths.filter({ !$0.value.isEmpty }).max(by: { $0.key.count < $1.key.count }) else { return }
    setPath(path.dropLast(), in: stack)
  }

  private func startTimer(_ id: Int, _ seconds: Double, _ repeats: Bool) {
    guard !isClosed else { return }
    timers[id] = Task { [weak self] in
      repeat {
        try? await Task.sleep(for: .seconds(seconds))
        guard !Task.isCancelled else { return }
        self?.perform { try $0.fire(id) }
      } while repeats && self != nil
    }
  }

  /// Answers a `get`, `tool` or `other` call, unless the app has been changed since. The new one didn't ask for it.
  private func reply(_ callback: Int, _ ok: Bool, _ text: String, to asker: Engine? = nil) {
    guard asker == nil || engine === asker else { return }
    loading = max(0, loading - 1)
    perform { try $0.answer(callback, ok: ok, text) }
  }

  private var tappedJustNow: Bool { lastTap > .now.addingTimeInterval(-20) }

  /// One that was turned toward this phone is turned back.
  private static func plain(_ address: String) -> String { address.hasPrefix("wheel-page://") ? "https" + address.dropFirst(10) : address }

  private func leave(for address: String) {
    guard tappedJustNow, let url = URL(string: Self.plain(address)), let scheme = url.scheme?.lowercased(), !["file", "javascript", "data"].contains(scheme) else { return }
    UIApplication.shared.open(url) { [weak self] opened in
      if !opened { self?.ask(Question(title: "Couldn't open that", message: "The app it needs isn't on this phone.", action: "")) }
    }
  }

  // MARK: Sites

  private func request(_ text: String, _ callback: Int, hops: Int = 0) {
    guard let url = URL(string: text), let site = Outside.site(url) else { return reply(callback, false, "Only https addresses work.") }
    if allowed.contains(site) { return fetch(url, callback, hops) }
    let asker = engine
    ask(Question(title: "Connect to \(site)?", message: "This app wants to load data from \(site).\(warning)", action: "Allow", wish: Wish(permission: site, granted: { [weak self] in self?.fetch(url, callback, hops) }, refused: { [weak self] in self?.reply(callback, false, Self.no, to: asker) })))
  }
  private static let no = "You didn't allow this."

  /// Anything it can read, it could also send. Say so while there's a choice.
  var warning: String {
    let sources = used.union(allowed)
    let readable = (connectors?.all ?? []).filter { sources.contains($0.id) }.map(\.name) + sources.compactMap(AppRecord.app).compactMap { neighbor($0)?.name }.sorted()
    return readable.isEmpty ? "" : " It can also read your \(readable.formatted()), so it could send that there."
  }

  /// The same the other way round: where something it's about to read could go.
  private var outlets: String {
    let sites = Set(allowed.compactMap(AppRecord.site)).sorted()
    return (sites.isEmpty ? "" : " It also connects to \(sites.formatted()), so it could send that there.") + (allowed.contains(AppRecord.agent) ? " It also asks your agent things, so it could send that there." : "")
  }

  private func fetch(_ url: URL, _ callback: Int, _ hops: Int) {
    let asker = engine
    Task {
      do {
        let (data, response): (Data, HTTPURLResponse)
        switch try await web.load(URLRequest(url: url)) {
        case .here(let found, let answer): (data, response) = (found, answer)
        case .moved(let next):
          guard hops < 5 else { throw Problem(message: "\(url.host() ?? "The site") keeps sending it somewhere else.") }
          if engine === asker { request(next.url?.absoluteString ?? "", callback, hops: hops + 1) }
          return
        }
        guard (200..<300).contains(response.statusCode) else { throw Problem(message: "\(url.host() ?? "The site") answered with error \(response.statusCode).") }
        guard data.count < 2_000_000 else { throw Problem(message: "That download is too large.") }
        reply(callback, true, String(decoding: data, as: UTF8.self), to: asker)
      } catch { reply(callback, false, error.localizedDescription, to: asker) }
    }
  }

  // MARK: Other apps

  /// Gives it what another app has saved, once the person has said that's all right.
  private func read(_ id: String, _ callback: Int) {
    guard let app = neighbor(id) else { return reply(callback, false, "That app isn't on this phone any more.") }
    let permission = AppRecord.reading(id), asker = engine
    guard allowed.contains(permission) else {
      return ask(Question(title: "Let this app read \(app.name)?", message: "It sees everything you've saved in \(app.name), but can't change it.\(outlets)\(audience)", action: "Allow",
                          wish: Wish(permission: permission, granted: { [weak self] in self?.read(id, callback) }, refused: { [weak self] in self?.reply(callback, false, Self.no, to: asker) })))
    }
    Task {
      do { reply(callback, true, try await app.data(), to: asker) } catch { reply(callback, false, "\(app.name) couldn't be read.", to: asker) }
    }
  }

  // MARK: Connectors

  private func use(_ id: String, _ name: String, _ arguments: String, _ callback: Int) {
    guard let connectors, let service = connectors.name(id) else { return reply(callback, false, "\(id) isn't connected.") }
    let asker = engine, refused = { [weak self] in self?.reply(callback, false, Self.no, to: asker); return () }
    guard let connector = connectors[id], !connector.signedOut else {
      let again = connectors[id] != nil
      return ask(Question(title: again ? "Sign in to \(service) again?" : "Connect \(service)?", message: "This app reads from \(service). You sign in on \(service)'s own page.\(allowed.contains(id) ? "" : outlets + audience)", action: again ? "Sign In" : "Connect",
                          wish: Wish(permission: id, granted: { [weak self] in self?.connect(id, then: { self?.use(id, name, arguments, callback) }, or: callback) }, refused: refused)))
    }
    guard let tool = connector.tools.first(where: { $0.name == name }) else { return reply(callback, false, "\(service) can't do \(name).") }
    let permission = tool.reads ? id : "\(id)/\(name)"
    if !tool.reads && !tappedJustNow { return reply(callback, false, "\(service) can only be changed right after a tap.") }
    if allowed.contains(permission) { return run(tool, on: id, arguments, callback) }
    let (title, message) = if tool.reads { ("Let this app read your \(service)?", "It can't change anything there unless you allow that too.\(outlets)\(audience)") }
      else if tool.unlabelled == true { ("Let this app use “\(tool.title)” in \(service)?", "\(service) doesn't say whether this can change anything. The app can use it again whenever you tap something that needs it.") }
      else { ("Let this app change things in \(service)?", "It wants to use “\(tool.title)”. It can do that again whenever you tap something that needs it.") }
    ask(Question(title: title, message: message,
                 action: "Allow", wish: Wish(permission: permission, granted: { [weak self] in self?.run(tool, on: id, arguments, callback) }, refused: refused)))
  }

  private func run(_ tool: Tool, on id: String, _ arguments: String, _ callback: Int) {
    let asker = engine
    Task {
      do {
        let given = try JSONDecoder().decode(JSON.self, from: Data(arguments.utf8))
        reply(callback, true, try await connectors?.call(id, tool, given) ?? "", to: asker)
      } catch is MCP.Failure {
        // Signed out since last time. Asks to sign in, then carries on.
        if engine === asker { use(id, tool.name, arguments, callback) }
      } catch { reply(callback, false, error.localizedDescription, to: asker) }
    }
  }

  private func connect(_ id: String, then: @escaping () -> Void, or callback: Int) {
    let asker = engine
    Task {
      do { try await connectors?.connect(id); if engine === asker { lastTap = .now; then() } }
      catch is CancellationError { reply(callback, false, "You didn't finish signing in.", to: asker) }
      catch { reply(callback, false, error.localizedDescription, to: asker) }
    }
  }
}

enum Haptic {
  static func play(_ kind: String) {
    switch kind {
    case "success": UINotificationFeedbackGenerator().notificationOccurred(.success)
    case "warning": UINotificationFeedbackGenerator().notificationOccurred(.warning)
    case "error": UINotificationFeedbackGenerator().notificationOccurred(.error)
    case "heavy": UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
    case "medium": UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    case "select": UISelectionFeedbackGenerator().selectionChanged()
    default: UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
  }
}
