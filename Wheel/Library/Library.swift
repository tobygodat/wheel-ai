import CryptoKit
import OSLog
import SwiftUI

/// Every mini app on this phone, one folder each: `app.json`, `state.json`, and `v1.js`, `v2.js`…
/// Code and data are separate files, so a new version never touches what the person has saved.
@Observable final class Library {
  private(set) var apps: [AppRecord] = []
  /// Apps being made or changed right now, by app id.
  private(set) var jobs: [String: Job] = [:]

  @Observable final class Job: Identifiable {
    let id: String
    let request: String
    fileprivate(set) var isNew: Bool
    /// The error this change is meant to fix, and what was on screen, kept so a second try mentions them too.
    let problem: Problem?
    fileprivate var view: Picture?
    let began = Date.now
    /// How this usually goes, for saying how long is left.
    fileprivate(set) var pace = Pace()
    var progress = Maker.Progress()
    var error: String?
    /// A service to connect before trying again.
    var needs: String?
    /// False for an agent that can't be shown pictures.
    let sees: Bool
    /// A version that works, there for the taking while the agent looks it over.
    fileprivate(set) var passed: Maker.Made?
    fileprivate(set) var passedAt: Date?
    /// That version, once the person has it, and its number.
    fileprivate var taken: Maker.Made?
    fileprivate var landed: Int?
    /// True once they have what they asked for, and only the look is still being worked on.
    var isExtra: Bool { taken != nil }
    /// The length of its longest reply before the looking over, for telling how long the next app takes.
    fileprivate var letters = 0
    /// The parts it should end up with: from the sketch, or from the code before the change.
    fileprivate(set) var plan: [String] = []
    fileprivate(set) var sketch: Sketch?
    /// What the person did while they waited. It goes with the app once there is one.
    fileprivate(set) var bench = Bench()
    /// True once their hands are on something. The finished app then waits to be opened instead of taking over.
    var touched = false
    /// The clay on this app's wheel.
    @ObservationIgnored fileprivate(set) lazy var potter = Potter()
    fileprivate(set) var finished = false
    /// True if wheel.ai quit or was away for too long before this was done. It starts again by itself.
    fileprivate(set) var isCut = false
    /// How many times it has started again after wheel.ai quit.
    fileprivate var restarts = 0
    /// False if it stopped to ask the person something. Then its time says nothing about the next one.
    fileprivate var steady = true
    fileprivate var read: String?
    @ObservationIgnored fileprivate(set) var task: Task<Void, Never>?
    init(id: String, request: String, isNew: Bool, sees: Bool = false, problem: Problem? = nil) { self.id = id; self.request = request; self.isNew = isNew; self.sees = sees; self.problem = problem }
  }

  /// What was asked for and isn't done yet, kept on the phone in case wheel.ai quits before it is.
  private struct Order: Codable {
    var request: String, isNew: Bool, problem: Problem?, view: Picture?, bench = Bench(), restarts = 0, error: String?, needs: String?
    /// True if it was already stopped when this was written.
    var isCut = false

    /// Nil if nothing is left to do that can't be missed.
    init?(_ job: Job) {
      if job.isExtra || job.passed != nil {
        guard !job.bench.asks.isEmpty else { return nil }
        (request, isNew) = (job.bench.asks.joined(separator: "\n"), false)
      } else { (request, isNew, problem, view, bench, restarts, error, needs, isCut) = (job.request, job.isNew, job.problem, job.view, job.bench, job.restarts, job.error, job.needs, job.isCut) }
    }
  }

  struct Bench: Codable {
    var arrangement: Arrangement?
    var pot: Pot?
    var icon: Data?
    var choice = IconChoice.original
    /// Changes asked for along the way, made as soon as this one is done.
    var asks: [String] = []
  }

  @ObservationIgnored private var running: [String: MiniApp] = [:]
  /// The open apps that are used together with other phones.
  private(set) var rooms: [String: Room] = [:]
  /// The open apps that are shared through iCloud, and the ones that were just closed and still have something to send.
  private(set) var boards: [String: Board] = [:]
  @ObservationIgnored private var closing: [String: Board] = [:]
  /// Places this phone is done with and iCloud doesn't know about yet.
  @ObservationIgnored private var leaving: [Place] { didSet { try? JSONEncoder().encode(leaving).write(to: root.appending(path: "leaving.json"), options: .atomic) } }
  @ObservationIgnored private var visits: [String: UUID] = [:]
  @ObservationIgnored private var pictures: [String: UIImage] = [:]
  @ObservationIgnored private let root: URL
  @ObservationIgnored private let connectors: Connectors?
  @ObservationIgnored private let reminders: Reminders?
  private let log = Logger(subsystem: "com.tobygodat.wheel", category: "library")

  @ObservationIgnored private let agent: () -> (any Agent)?

  @ObservationIgnored let cloud: any Cloud

  init(root: URL = URL.applicationSupportDirectory.appending(path: "Apps"), connectors: Connectors? = nil, reminders: Reminders? = nil, cloud: any Cloud = ICloud(), agent: @escaping () -> (any Agent)? = { nil }) {
    self.agent = agent
    self.cloud = cloud
    leaving = (try? JSONDecoder().decode([Place].self, from: Data(contentsOf: root.appending(path: "leaving.json")))) ?? []
    self.root = root
    self.connectors = connectors
    self.reminders = reminders
    let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
    apps = folders.compactMap { try? JSONDecoder().decode(AppRecord.self, from: Data(contentsOf: $0.appending(path: "app.json"))) }
      .sorted { $0.created > $1.created }
    for folder in folders {
      guard let order = try? JSONDecoder().decode(Order.self, from: Data(contentsOf: folder.appending(path: "request.json"))) else { continue }
      let id = folder.lastPathComponent, job = Job(id: id, request: order.request, isNew: order.isNew, problem: order.problem)
      (job.view, job.bench, job.restarts, job.error, job.needs) = (order.view, order.bench, order.restarts + (order.isCut ? 0 : 1), order.error, order.needs)
      job.isCut = job.error == nil
      if order.isNew == (self[id] == nil) { jobs[id] = job }
    }
  }

  /// Starts again on what was cut short. Not over and over, because the work itself could be what made wheel.ai quit.
  /// Quitting it while it was away doesn't count.
  func resume(with agent: (any Agent)?) {
    for job in jobs.values where job.isCut {
      if let agent, job.restarts <= 2 { retry(job, restarts: job.restarts, with: agent) }
      else { job.isCut = false; job.error = "wheel.ai was closed before this was done." }
    }
  }

  subscript(id: String) -> AppRecord? { apps.first { $0.id == id } }

  // MARK: Making and changing

  private static func newID() -> String { UUID().uuidString.prefix(8).lowercased() }

  /// Starts a new app and returns its id straight away, so there is somewhere to watch it take shape.
  func make(_ request: String, with agent: any Agent) -> String {
    let id = Self.newID()
    start(Job(id: id, request: request, isNew: true, sees: agent.sees), Maker.Job(request: request), agent)
    return id
  }

  /// `view` is a picture of what the person has in front of them, for the agent.
  func change(_ id: String, _ request: String, problem: Problem? = nil, view: Picture? = nil, with agent: any Agent) {
    change(id, request, problem: problem, view: view, restarts: 0, with: agent)
  }

  private func change(_ id: String, _ request: String, problem: Problem?, view: Picture?, restarts: Int, with agent: any Agent) {
    guard let app = self[id] else { return }
    let job = Job(id: id, request: request, isNew: false, sees: agent.sees, problem: problem), code = code(id, app.current), view = isPrivate(id) ? nil : view
    job.plan = Reader.parts(in: Substring(Source(code ?? "").script))
    let arranged = isPrivate(id) ? app.arrangement?.known(in: code ?? "") : app.arrangement
    // What was asked for while the last one was being worked on still comes after this.
    job.bench.asks = jobs[id]?.bench.asks ?? []
    (job.view, job.restarts) = (view, restarts)
    let readers = apps.filter { $0.allowed.contains(AppRecord.reading(id)) }.map(\.name)
    start(job, Maker.Job(request: request, code: code, state: state(id), isPrivate: isPrivate(id), problem: problem, earlier: app.lineage.map(\.request).suffix(8), arranged: arranged?.brief, view: view,
                         flaws: app.flaws ?? [], faults: running[id]?.faults ?? [], readers: readers), agent)
  }

  /// True if the app has read from a service the agent isn't allowed to look at, or one that's gone.
  /// Then neither its screens nor its data go to the agent.
  func isPrivate(_ id: String) -> Bool {
    guard let connectors else { return false }
    return reach(id).contains { connectors[$0]?.agentCanLook != true }
  }

  /// Every service this app's data can have come from, its own and those of the apps it has read.
  private func reach(_ id: String) -> Set<String> {
    var found: Set<String> = [], seen: Set<String> = [], next = [id]
    while let id = next.popLast() {
      guard seen.insert(id).inserted, let app = self[id] else { continue }
      for source in app.sources { if let other = AppRecord.app(source) { next.append(other) } else { found.insert(source) } }
    }
    return found
  }

  /// The services and other apps it has read from, by name.
  func sources(of id: String) -> [String] {
    let names = (self[id]?.sources ?? []).subtracting([AppRecord.elsewhere]).compactMap { source in AppRecord.app(source).map { self[$0]?.name } ?? connectors?.name(source) ?? source }
    return Set(names).sorted()
  }

  private func neighbor(_ id: String) -> Neighbor? {
    guard let app = self[id], let code = code(id, app.current) else { return nil }
    return Neighbor(id: id, name: app.name, request: app.versions.first?.request ?? "", code: code, state: state(id))
  }

  func retry(_ job: Job, with agent: any Agent) { retry(job, restarts: 0, with: agent) }

  private func retry(_ job: Job, restarts: Int, with agent: any Agent) {
    if job.isNew {
      let again = Job(id: job.id, request: job.request, isNew: true, sees: agent.sees)
      (again.bench, again.sketch, again.plan, again.touched) = (job.bench, job.sketch, job.plan, job.touched)
      (again.potter, again.restarts) = (job.potter, restarts)
      start(again, Maker.Job(request: job.request), agent)
    } else {
      change(job.id, job.request, problem: job.problem, view: job.view, restarts: restarts, with: agent)
    }
  }

  /// Asks for a change, or keeps it for later if this app is still being worked on.
  func ask(_ id: String, _ request: String, with agent: any Agent) {
    guard let job = jobs[id], job.error == nil, job.taken == nil else { return change(id, request, with: agent) }
    job.bench.asks.append(request)
    file(job)
  }

  func cancel(_ id: String) {
    guard let job = jobs.removeValue(forKey: id) else { return }
    job.task?.cancel()
    // What was kept in case wheel.ai quit goes too.
    try? FileManager.default.removeItem(at: job.isNew && self[id] == nil ? folder(id) : order(id))
  }

  private func start(_ job: Job, _ work: Maker.Job, _ agent: any Agent) {
    cancel(job.id)
    jobs[job.id] = job
    file(job)
    let pace = "\(agent.company).\(job.isNew ? "new" : "change")"
    job.pace = Pace(pace)
    // iOS allows about half a minute after the person leaves. It quits the app if this isn't given back in time.
    var time = UIBackgroundTaskIdentifier.invalid
    let giveBack: @MainActor @Sendable () -> Void = { UIApplication.shared.endBackgroundTask(time); time = .invalid }
    time = UIApplication.shared.beginBackgroundTask {
      if self.jobs[job.id] === job { self.pause(job) }
      giveBack()
    }
    job.task = Task {
      defer { giveBack() }
      do {
        await connectors?.refresh()
        var maker = Maker(agent: agent, connectors: (connectors?.all ?? []).filter { !$0.signedOut }) { [connectors] service, tool, arguments in
          try await connectors?.look(service, tool, arguments, for: agent.company) ?? ""
        }
        maker.shoot = { made in await self.sit(job, made, work) }
        maker.land = { made in await self.land(job, made) }
        maker.apps = apps.lazy.filter { $0.id != job.id }.prefix(30).compactMap { self.neighbor($0.id) }
        let made = try await maker.make(work) { progress in await self.follow(job, progress) }
        guard !Task.isCancelled else { return }
        if job.steady { Pace.record(seconds: (job.passedAt ?? .now).timeIntervalSince(job.began), letters: job.letters, sitting: job.passedAt.map { Date.now.timeIntervalSince($0) }, pace) }
        if let taken = job.taken {
          // They may have gone back to an older version since.
          if made.code != taken.code, self[job.id]?.current == job.landed { try add(.init(code: made.code, note: made.retouched ?? "", checked: made.checked), to: job.id, request: "Touch-ups after seeing it", gently: true) }
        } else { try add(made, to: job.id, request: job.request) }
        job.finished = true
        jobs[job.id] = nil
        try? FileManager.default.removeItem(at: order(job.id))
        if !job.bench.asks.isEmpty { change(job.id, job.bench.asks.joined(separator: "\n"), with: agent) }
      } catch is CancellationError {
      } catch {
        log.error("Making \(job.id) failed: \(error.localizedDescription)")
        job.error = error.localizedDescription
        if case .needs(let service, _) = error as? AgentError { job.needs = service }
        file(job)
      }
    }
  }

  /// For when iOS won't let it go on. Looking it over may never finish now, so what works is kept. Anything else has to start again.
  func pause(_ job: Job) {
    take(job.id)
    guard job.taken == nil, job.error == nil else { return }
    job.task?.cancel()
    job.isCut = true
    file(job)
  }

  /// Keeps a version that works while the agent goes over it once more.
  private func land(_ job: Job, _ made: Maker.Made) {
    guard !Task.isCancelled, jobs[job.id] === job else { return }
    if job.taken == nil { job.passed = made }
    if job.passedAt == nil { job.passedAt = .now }
    // Someone who asked for a change is in the app, waiting for it.
    if job.isNew { file(job) } else { take(job.id) }
  }

  /// Has the new version's pictures taken, looking the way it will on this phone.
  private func sit(_ job: Job, _ made: Maker.Made, _ work: Maker.Job) async -> [Picture] {
    guard !work.isPrivate, !Task.isCancelled, jobs[job.id] === job else { return [] }
    land(job, made)
    let (code, resets) = resets(in: made, after: job.taken)
    var arrangement = (job.isNew ? job.bench.arrangement : self[job.id]?.arrangement) ?? Arrangement()
    arrangement.forget(resets)
    let tint = Palette.tint(arrangement.color?.over(made.checked.color) ?? made.checked.color) ?? .gray
    // Someone who has been using it won't see its first screen again.
    return await Camera.shoot(code, fresh: work.state == nil || made.checked.used == nil ? made.checked.fresh : nil, used: made.checked.used, look: .init(tint: tint, arrangement: arrangement))
  }

  /// Keeps the work so far on the phone: a new app that works, without listing it yet, and whatever is still to do.
  private func file(_ job: Job) {
    if job.isNew, self[job.id] == nil, let made = job.passed, let app = try? write(made, to: job.id, request: job.request) { store(app) }
    guard let left = Order(job) else { try? FileManager.default.removeItem(at: order(job.id)); return }
    do {
      try FileManager.default.createDirectory(at: folder(job.id), withIntermediateDirectories: true)
      try JSONEncoder().encode(left).write(to: order(job.id), options: .atomic)
    } catch { log.error("Keeping the request for \(job.id) failed: \(error.localizedDescription)") }
  }

  /// Hands over the version that works without waiting for the agent to finish looking. What it improves is offered later, as the next version.
  func take(_ id: String) {
    guard let job = jobs[id], let made = job.passed else { return }
    job.passed = nil
    do { try add(made, to: id, request: job.request) } catch { log.error("Taking \(id) early failed: \(error.localizedDescription)"); return }
    job.taken = made
    job.landed = self[id]?.current
    job.isNew = false
    file(job)
  }

  /// The code without the parts it resets, and those parts, less the ones that were already reset by the version they have.
  private func resets(in made: Maker.Made, after taken: Maker.Made?) -> (code: String, parts: [String]) {
    let (code, parts) = Arrangement.resets(in: made.code), done = taken.map { Arrangement.resets(in: $0.code).parts } ?? []
    return (code, parts.filter { !done.contains($0) })
  }

  private func follow(_ job: Job, _ progress: Maker.Progress) {
    job.progress = progress
    if progress.sitting == nil { job.letters = max(job.letters, progress.letters) }
    if progress.looking { job.steady = false }
    guard job.isNew, let code = progress.sketch, job.read != code else { return }
    job.read = code
    Task {
      guard let sketch = await Sketch.read(code) else { return }
      job.sketch = sketch
      job.plan = sketch.parts
    }
  }

  // MARK: Bringing in

  /// Puts in an app somebody made elsewhere, or a newer version of one. Returns its id.
  func bring(_ brought: Importer.Brought, named file: String, over old: String? = nil) throws -> String {
    if let old { cancel(old) }
    return try bring(brought, request: file.isEmpty ? "Pasted in" : "Brought in \(file)", over: old)
  }

  private func bring(_ brought: Importer.Brought, request: String, over old: String?) throws -> String {
    let id = old ?? Self.newID()
    if old != nil { forget(id) }
    try add(brought.made, to: id, request: request)
    return id
  }

  /// Puts in a page one of the person's agents sent, as a new version if it's one that came before. An app that was
  /// changed here since stays the way it is, and the newer page becomes an app of its own. Returns false if it has to wait.
  func receive(_ crate: Crate, page: String, seq: Int, from agent: String) async throws -> Bool {
    let brought = try await Importer.run(crate, over: untouched(page).flatMap { code($0.id, $0.current) }.map { Source($0) }) { _ in }
    // Trying it takes a few seconds, and they may have deleted, opened or changed it meanwhile.
    guard wants(page) else { return true }
    guard !isBusy(page: page) else { return false }
    let old = untouched(page)?.id
    let id = try bring(brought, request: old == nil ? "Made by \(agent)" : "Changed by \(agent)", over: old)
    if var before = app(from: page), before.id != id { before.origin?.page = nil; save(before) }
    guard var app = self[id] else { return true }
    app.origin = Origin(agent: agent, page: page, seq: seq, landed: app.current)
    save(app)
    return true
  }

  private func app(from page: String) -> AppRecord? { apps.first { $0.origin?.page == page } }
  /// Its app, if that's still the way it came.
  private func untouched(_ page: String) -> AppRecord? { app(from: page).flatMap { $0.origin?.landed == $0.current ? $0 : nil } }
  /// True while a newer one would land in the middle of something. One that was changed here isn't written over, so it can come any time.
  func isBusy(page: String) -> Bool { untouched(page).map { running[$0.id] != nil || jobs[$0.id].map { $0.error == nil } ?? false } ?? false }
  /// True if this one is already in the library, and only the server hasn't heard.
  func has(page: String, seq: Int) -> Bool { app(from: page)?.origin.map { $0.seq >= seq } ?? false }

  /// False for a page whose app the person deleted. Its agent may well go on working on it.
  func wants(_ page: String) -> Bool { !unwanted.contains(page) }
  private var unwanted: [String] {
    get { (try? JSONDecoder().decode([String].self, from: Data(contentsOf: root.appending(path: "unwanted.json")))) ?? [] }
    set { try? JSONEncoder().encode(Array(newValue.suffix(500))).write(to: root.appending(path: "unwanted.json"), options: .atomic) }
  }

  /// Takes back what the person allowed, because that was for the code it had until now.
  private func forget(_ id: String) {
    guard var app = self[id] else { return }
    app.used = app.sources
    for permission in app.allowed { running[id]?.revoke(permission) }
    (app.allowed, app.reminding, app.reminders) = ([], nil, nil)
    save(app)
    reminders?.sync(apps)
  }

  /// `gently` leaves an open app as it is until the person wants the new version.
  func add(_ made: Maker.Made, to id: String, request: String, gently: Bool = false) throws {
    let app = try write(made, to: id, request: request, after: gently ? jobs[id]?.taken : nil), code = code(id, app.current) ?? ""
    save(app)
    if app.isTogether, Source(code).isWeb { unshare(id) }
    if let open = running[id] {
      let dress = { [weak self] in
        guard let app = self?[id], let open = self?.running[id] else { return }
        open.tint = app.tint
        open.wear(app.arrangement ?? .init())
      }
      if gently { open.offer(code: code, dress: dress) } else { dress(); open.replace(code: code) }
    } else { Task { await refresh() } }
  }

  /// Puts a new version's code on the phone, and returns the record that points at it.
  private func write(_ made: Maker.Made, to id: String, request: String, after taken: Maker.Made? = nil) throws -> AppRecord {
    var app = self[id] ?? AppRecord(id: id, name: "", symbol: "", color: "")
    let version = AppRecord.Version(id: (app.versions.map(\.id).max() ?? 0) + 1, request: request, note: made.note, date: .now, from: app.current)
    app.versions.append(version)
    app.current = version.id
    let (code, resets) = resets(in: made, after: taken), bench = jobs[id]?.isNew == true ? jobs[id]?.bench : nil
    if let bench { app.chosenIcon = bench.choice }
    if var arrangement = bench?.arrangement {
      // The sketch may have said something slightly different.
      arrangement.name?.was = made.checked.name
      arrangement.color?.was = made.checked.color
      app.arrangement = arrangement
    }
    app.arrangement?.forget(resets)
    dress(&app, in: made.checked)
    note(made.checked.problems, in: code, &app)
    try FileManager.default.createDirectory(at: folder(id), withIntermediateDirectories: true)
    try Data(code.utf8).write(to: folder(id).appending(path: "v\(app.current).js"), options: .atomic)
    if let pot = bench?.pot {
      app.pot = pot
      if let icon = bench?.icon { app.fired = app.color; hang(icon, for: id) }
    }
    return app
  }

  func use(version: Int, of id: String) async {
    guard var app = self[id], let code = code(id, version) else { return }
    // Touch-ups to a version they're leaving aren't wanted any more.
    if let job = jobs[id], job.isExtra, version != job.landed, job.bench.asks.isEmpty { cancel(id) }
    // What they allowed was for the page that was there.
    let isWeb = Source(code).isWeb, changes = isWeb || self.code(id, app.current).map { Source($0).isWeb } == true
    app.current = version
    save(app)
    if changes { forget(id) }
    if isWeb, app.isTogether { unshare(id) }
    running[id]?.replace(code: code)
    let checked = await Checker.check(code: code, state: nil, alone: true)
    // Keep any icon or other edits made while this version was being checked.
    guard var app = self[id], app.current == version else { return }
    dress(&app, in: checked)
    note(checked.problems, in: code, &app)
    save(app)
    running[id]?.tint = app.tint
  }

  private func note(_ flaws: [String], in code: String, _ app: inout AppRecord) { app.flaws = flaws.isEmpty || !Source(code).isWeb ? nil : flaws }

  private func dress(_ app: inout AppRecord, in checked: Checked) {
    if !checked.name.isEmpty { app.name = app.arrangement?.name?.over(checked.name) ?? checked.name }
    app.symbol = UIImage(systemName: checked.symbol) == nil ? "app.dashed" : checked.symbol
    let color = Palette.tint(checked.color) == nil ? "gray" : checked.color
    app.color = app.arrangement?.color?.over(color) ?? color
  }

  // MARK: To and from other phones

  /// The version in use, for someone else.
  func parcel(_ id: String) -> Parcel? {
    guard let app = self[id], let code = code(id, app.current) else { return nil }
    return Parcel(name: app.name, symbol: app.symbol, color: app.color, code: code, arrangement: app.arrangement?.known(in: code), choice: app.chosenIcon, pot: app.pot)
  }

  /// Adds an app from someone else as a new one, if it opens here, and returns its id. It starts with no permissions, and
  /// with no data unless it's one to use together.
  func install(_ parcel: Parcel, state: String? = nil, seat: Seat? = nil, place: Place? = nil, memory: Room.Memory? = nil, isPrivate: Bool = false) async throws -> String {
    try await Self.unpack(parcel)
    let checked = await Checker.check(code: parcel.code, state: nil, alone: true)
    try Task.checkCancellation()
    guard !checked.name.isEmpty else { throw Problem(message: "This app doesn't open. Ask whoever sent it for a newer copy.") }
    let id = Self.newID()
    try add(.init(code: parcel.code, note: "", checked: checked), to: id, request: seat == nil && place == nil ? "An app someone sent you" : "An app you use together")
    if let state, var app = self[id], seat != nil || place != nil {
      try Data(state.utf8).write(to: folder(id).appending(path: "state.json"), options: .atomic)
      remember(memory ?? Room.Memory(shared: state, code: Room.mark(parcel.code)), for: id)
      (app.seat, app.place) = (seat, place)
      save(app)
      if isPrivate { makePrivate(id) }
    }
    if let arrangement = parcel.arrangement { keep(arrangement, for: id) }
    if let pot = parcel.pot { fire(pot, for: id) }
    if let choice = parcel.choice { choose(choice, for: id) }
    return id
  }

  /// One that was made for the web also gets the libraries it names now, so it works later with no connection.
  @concurrent private static func unpack(_ parcel: Parcel) async throws {
    let source = Source(parcel.code)
    guard source.isWeb else { return }
    try parcel.unpack()
    guard await Importer.gather(source, progress: { _, _ in }) else { throw Problem(message: "It uses code from the web, and there's no connection. Try again when you're online.") }
  }

  // MARK: Together

  /// False for one that was made for the web. Its page has its own copy of what's saved, and wouldn't hear about anyone else's changes.
  func canShare(_ id: String) -> Bool { self[id].flatMap { code(id, $0.current) }.map { !Source($0).isWeb } ?? false }

  /// Lets other phones use this app with this one while both have it open. Returns what they need to join.
  func share(_ id: String) {
    guard var app = self[id], !app.isTogether, canShare(id) else { return }
    app.seat = .new()
    save(app)
    gather(id)
  }

  /// Ends it for this phone. Everyone keeps the app, with what's in it now.
  func unshare(_ id: String) {
    rooms.removeValue(forKey: id)?.close(over: true)
    if let place = self[id]?.place { leave(place) }
    separate(id)
  }

  /// Makes an app that's used together this phone's own.
  private func separate(_ id: String) {
    [boards.removeValue(forKey: id), closing.removeValue(forKey: id)].forEach { $0?.drop() }
    try? FileManager.default.removeItem(at: folder(id).appending(path: "shared.json"))
    guard var app = self[id] else { return }
    (app.seat, app.place) = (nil, nil)
    save(app)
  }

  // MARK: Through iCloud

  /// Gives an app a place in this person's iCloud, where the ones they invite can get at it. Nobody can until then.
  func publish(_ id: String) async throws {
    guard let app = self[id], !app.isTogether, canShare(id) else { return }
    var new = Place.new()
    new.account = try await cloud.account()
    let place = new
    // If this is cut short, there may be an empty place left.
    do { try await cloud.make(place, title: app.name, picture: MiniAppEntity.png(app)) } catch { leave(place); throw error }
    guard var app = self[id], !app.isTogether, canShare(id) else { return leave(place) }
    app.place = place
    save(app)
    gather(id)
  }

  /// Ends it for this phone, once iCloud knows. For the one who shares it, that's the end of it for everyone.
  func stop(_ id: String) async throws {
    guard let place = self[id]?.place else { return }
    // Or it would find out for itself that it's over.
    boards.removeValue(forKey: id)?.drop()
    do { try await cloud.leave(place) } catch { gather(id); throw error }
    separate(id)
  }

  /// Lets go of a place as soon as iCloud can be reached. Nobody waits for it.
  private func leave(_ place: Place) {
    expected.remove(place.zone)
    leaving.append(place)
    Task { await settle() }
  }

  /// wheel.ai is in front again. It may have been away for days.
  func wake() {
    boards.values.forEach { $0.wake() }
    // It may be an invitation back to one of them that brought them here.
    if !leaving.isEmpty { Task { try? await Task.sleep(for: .seconds(2)); await settle() } }
    // What was done in one of these without a connection. Opening it out of sight for a moment sends that.
    for app in apps where app.place != nil && running[app.id] == nil && closing[app.id] == nil && isBehind(app) {
      _ = open(app.id)
      close(app.id)
    }
  }

  private func isBehind(_ app: AppRecord) -> Bool {
    guard let place = app.place, let code = code(app.id, app.current), let memory = memory(app.id) else { return false }
    return Board.isBehind(memory, state: state(app.id), code: Room.mark(code), isHost: place.isHost, isPrivate: isPrivate(app.id))
  }

  private func memory(_ id: String) -> Room.Memory? { try? JSONDecoder().decode(Room.Memory.self, from: Data(contentsOf: folder(id).appending(path: "shared.json"))) }

  func settle() async {
    // One they shared themselves is over for everyone, whoever is invited to it.
    for place in leaving where leaving.contains(place) && (place.isHost || !expected.contains(place.zone)) { if (try? await cloud.leave(place)) != nil { leaving.removeAll { $0 == place } } }
  }

  /// They're looking at an invitation. It can be to one they left before, and if that hasn't gone through yet, it waits.
  func expect(_ welcome: Welcome) { expected.insert(welcome.place.zone) }
  /// They've closed it. If they didn't join, what was waiting goes through now.
  func dismiss(_ welcome: Welcome) { if expected.remove(welcome.place.zone) != nil, !leaving.isEmpty { Task { await settle() } } }
  @ObservationIgnored private var expected: Set<String> = []

  /// Gets an app that someone shares through iCloud, with what's in it.
  func join(_ welcome: Welcome) async throws -> String {
    var place = welcome.place
    place.key = nil
    if let mine = apps.first(where: { $0.place?.zone == place.zone }) {
      // They may have been let out and in again, and this phone may not know about either.
      if mine.isGuest { try await cloud.accept(welcome); boards[mine.id]?.wake() }
      return mine.id
    }
    guard !leaving.contains(where: { $0.zone == place.zone && $0.isHost }) else { throw Problem(message: "You deleted this app, so it isn't shared any more.") }
    expect(welcome)
    place.account = try await cloud.account()
    try await cloud.accept(welcome)
    let news = try await cloud.news(in: place, since: nil)
    guard let app = news.found[.app], let data = news.found[.data] else { throw Problem(message: "It isn't there yet. Whoever shares it has to open it once. Then try again.") }
    let (parcel, edition) = try place.open(app.content), contents = try Contents(data.content), code = Room.mark(parcel.code)
    guard !Source(parcel.code).isWeb else { throw Problem(message: "That app can't be used together.") }
    guard contents.code == code else { throw Problem(message: "It's being changed right now. Try again in a moment.") }
    let memory = Room.Memory(shared: contents.state, code: code, heard: contents.heard, tags: news.found.mapValues(\.tag), token: news.token, edition: edition, isPrivate: contents.isPrivate)
    let id = try await install(parcel, state: contents.state, place: place, memory: memory, isPrivate: contents.isPrivate)
    leaving.removeAll { $0.zone == place.zone }
    expected.remove(place.zone)
    return id
  }

  /// Finds the phone that shares an app, and gets the app and its data from it. `arrived` is called once it has those.
  func join(_ invite: Invite, find: (Seat) async throws -> any Line = { try await Radio.host(of: $0) { _ in } }, arrived: () -> Void = {}) async throws -> String {
    if let mine = apps.first(where: { $0.seat?.room == invite.seat.room }) { return mine.id }
    let line = try await find(invite.seat)
    defer { line.close() }
    line.send(.hello(name: nil, code: nil))
    for await case .now(let parcel?, let state, _, _, let isPrivate) in line.inbox {
      guard parcel.format <= Parcel.latest else { throw Problem(message: "The other phone has a newer wheel.ai. Update yours to join.") }
      guard !Source(parcel.code).isWeb else { throw Problem(message: "That app can't be used together.") }
      arrived()
      return try await install(parcel.clean, state: state, seat: invite.seat, isPrivate: isPrivate)
    }
    try Task.checkCancellation()
    throw Problem(message: "The other phone went away. Try again.")
  }

  private func gather(_ id: String) {
    guard rooms[id] == nil, boards[id] == nil, let app = running[id], let record = self[id], record.isTogether else { return }
    // It was opened again before the last of it was sent. That's still in its memory.
    closing.removeValue(forKey: id)?.drop()
    let desk = Room.Desk(memory: memory(id) ?? .init(), keep: { [weak self] in self?.remember($0, for: id) }, parcel: { [weak self, weak app] in
      var parcel = self?.parcel(id)
      // The code on screen, which is the one the data goes with.
      if let app { parcel?.code = app.code }
      return parcel
    }, update: { [weak self, weak app] in self?.follow($0, for: id, app) }, over: { [weak self, weak app] in
      let open = app
      if record.place == nil { self?.unshare(id) } else { self?.separate(id) }
      open?.pass("This isn't shared any more", "You keep the app, with what's in it now.")
    }, isPrivate: { [weak self] in self?.isPrivate(id) == true }, makePrivate: { [weak self] in self?.makePrivate(id) })
    if let place = record.place { boards[id] = Board(place, app: app, desk: desk, cloud: cloud) }
    else if let seat = record.seat { rooms[id] = Room(seat, app: app, desk: desk) }
  }

  private func remember(_ memory: Room.Memory, for id: String) {
    guard self[id] != nil else { return }
    try? JSONEncoder().encode(memory).write(to: folder(id).appending(path: "shared.json"), options: .atomic)
  }

  /// Keeps what came from another phone away from this phone's agent too.
  private func makePrivate(_ id: String) {
    guard var app = self[id], !app.sources.contains(AppRecord.elsewhere) else { return }
    app.used = app.sources.union([AppRecord.elsewhere])
    save(app)
  }

  /// Takes the code the host has now. What the person allowed was for the code before it.
  private func follow(_ parcel: Parcel, for id: String, _ open: MiniApp?) {
    guard self[id] != nil, !Source(parcel.code).isWeb, let app = try? write(.init(code: parcel.code, note: "", checked: Checked(name: parcel.name, symbol: parcel.symbol, color: parcel.color)), to: id, request: "Changed on the phone that shares it") else { return }
    save(app)
    forget(id)
    open?.tint = app.tint
    open?.replace(code: parcel.code, now: true)
    // It was on its way out already.
    if running[id] !== open { open?.close() }
  }

  /// Keeps what there is to say about an app until the person next opens it.
  private func leaveWord(_ title: String, _ message: String, for id: String) {
    guard var app = self[id], app.unsaid?.contains(where: { $0.title == title }) != true else { return }
    app.unsaid = (app.unsaid ?? []) + [.init(title: title, message: message)]
    save(app)
  }

  /// This phone's name for itself in an app. It's a different one in each, so apps can't compare.
  private func me(_ id: String) -> String {
    let phone = UserDefaults.standard.string(forKey: "phone") ?? UUID().uuidString
    UserDefaults.standard.set(phone, forKey: "phone")
    return SHA256.hash(data: Data((phone + id).utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
  }

  // MARK: By hand

  /// Saves what the person arranged, for an app or for one that's still being made.
  func keep(_ new: Arrangement, for id: String) {
    if let job = jobs[id], job.isNew {
      job.bench.arrangement = new
      if let pot = job.bench.pot { job.bench.icon = Kiln.shared?.icon(pot, color: new.color?.now ?? job.sketch?.color) }
      file(job)
    }
    guard var app = self[id] else { return }
    app.name = Arrangement.moved(app.name, from: app.arrangement?.name, to: new.name)
    app.color = Arrangement.moved(app.color, from: app.arrangement?.color, to: new.color)
    app.arrangement = new == Arrangement() ? nil : new
    fire(&app)
    save(app)
    running[id]?.tint = app.tint
    running[id]?.wear(new)
  }

  /// Switching designs leaves the last fired pot on the shelf.
  func choose(_ choice: IconChoice, for id: String) {
    if let job = jobs[id], job.isNew {
      job.touched = true
      job.bench.choice = choice
      file(job)
    } else if var app = self[id] {
      app.chosenIcon = choice
      save(app)
    }
  }

  /// Makes a thrown pot the app's icon.
  func fire(_ pot: Pot, for id: String) {
    if let job = jobs[id], job.isNew {
      job.touched = true
      job.bench.choice = .pot
      job.bench.pot = pot
      job.bench.icon = Kiln.shared?.icon(pot, color: job.bench.arrangement?.color?.now)
      file(job)
    }
    guard var app = self[id] else { return }
    app.chosenIcon = .pot
    app.pot = pot
    app.fired = nil
    fire(&app)
    save(app)
  }

  /// Paints the icon again if the app's color has changed. iOS doesn't let apps draw with Metal in the
  /// background, so if that's where this happens, it waits until the app is next opened.
  private func fire(_ app: inout AppRecord) {
    guard let pot = app.pot, app.fired != app.color, UIApplication.shared.applicationState != .background,
          let icon = Kiln.shared?.icon(pot, color: app.color) else { return }
    app.fired = app.color
    hang(icon, for: app.id)
  }

  private func hang(_ icon: Data, for id: String) {
    pictures[id] = nil
    try? icon.write(to: folder(id).appending(path: "icon.png"), options: .atomic)
  }

  /// The picture of an app's pot, if it has one.
  func picture(of app: AppRecord) -> UIImage? {
    guard app.icon == .pot, app.pot != nil else { return nil }
    if pictures[app.id] == nil { pictures[app.id] = (try? Data(contentsOf: folder(app.id).appending(path: "icon.png"))).flatMap(UIImage.init) }
    return pictures[app.id]
  }

  // MARK: Running

  func open(_ id: String) -> MiniApp? {
    if let app = running[id] { return app }
    guard var record = self[id], let code = code(id, record.current) else { return nil }
    if record.pot != nil, record.fired != record.color { fire(&record); save(record) }
    let visit = UUID()
    visits[id] = visit
    let app = MiniApp(code: code, state: state(id), tint: record.tint, me: me(id), allowed: record.allowed, used: record.sources, connectors: connectors, arrangement: record.arrangement ?? .init(), save: { [weak self] state, glance in
      // Something the app was still loading when it closed can finish later, but not over a newer visit's data.
      guard let self, self[id] != nil, visits[id] == visit else { return }
      if let state { try? Data(state.utf8).write(to: folder(id).appending(path: "state.json"), options: .atomic) }
      if let glance, var app = self[id], app.glance != glance { app.glance = glance; save(app) }
    }, allow: { [weak self] permission in
      guard let self, var app = self[id] else { return }
      app.allowed.insert(permission)
      app.used = app.sources
      save(app)
    }, keep: { [weak self] in self?.keep($0, for: id) }, remind: { [weak self] list in
      guard let self, self[id] != nil, visits[id] == visit else { return false }
      note(list, for: id)
      return self[id]?.reminding == nil && !list.isEmpty
    }, reminding: { [weak self] yes in Task { await self?.remind(yes, for: id) } }, neighbor: { [weak self] in $0 == id ? nil : self?.neighbor($0) }, agent: { [weak self] in
      // The page puts its own questions together, so they could have anything in them that the app has read.
      if self?.isPrivate(id) == true { throw Refusal(code: "not_granted", message: "This app has data from a service your agent isn't allowed to see.") }
      return self?.agent()
    })
    running[id] = app
    // It has drawn by now, so there can be more in the library's own record than there was. What they don't get to read
    // before it closes comes back.
    if var now = self[id], let words = now.unsaid { now.unsaid = nil; save(now); words.forEach { app.pass($0.title, $0.message) } }
    gather(id)
    return app
  }

  /// Keeps the list with the app, so the schedule can be put together without running any code.
  private func note(_ list: [Reminder], for id: String) {
    guard var app = self[id], app.reminders ?? [] != list else { return }
    app.reminders = list.isEmpty ? nil : list
    save(app)
    if app.reminding == true { reminders?.sync(apps) }
  }

  /// Turns an app's reminders on or off. iOS has a say as well, once for all of wheel.ai.
  func remind(_ yes: Bool, for id: String) async {
    let allowed = yes ? await reminders?.allow() ?? false : false
    guard var app = self[id] else { return }
    app.reminding = allowed
    save(app)
    reminders?.sync(apps)
    if yes, !allowed { running[id]?.tell("Notifications are off", "Turn them on for wheel.ai in Settings. Then turn on reminders in this app's menu, under Permissions.") }
  }

  func revoke(_ permission: String, from id: String) {
    guard var app = self[id] else { return }
    app.used = app.sources
    app.allowed.remove(permission)
    running[id]?.revoke(permission)
    save(app)
  }

  /// Disconnecting a service also takes back what every app was allowed to do with it.
  func forget(connector: String) {
    for app in apps { for permission in app.allowed where permission == connector || permission.hasPrefix(connector + "/") { revoke(permission, from: app.id) } }
  }

  /// Closing drops the app's temporary `ui`, timers and engine, like quitting any other app. One that's shared through
  /// iCloud stays around, out of sight, until what was last done in it is there.
  func close(_ id: String) {
    rooms.removeValue(forKey: id)?.close()
    if let board = boards.removeValue(forKey: id) {
      closing[id] = board
      board.close { [weak self, weak board] in if self?.closing[id] === board { self?.closing[id] = nil } }
    }
    let app = running.removeValue(forKey: id)
    app?.later = { [weak self] in self?.leaveWord($0, $1, for: id) }
    app?.close()
  }

  /// Works out every app's line again. "3 of 8 glasses" is wrong the next morning, even if nobody has opened the app.
  func refresh() async {
    for app in apps {
      guard let code = code(app.id, app.current), let new = await Self.glance(code, state(app.id), me(app.id)) else { continue }
      guard var now = self[app.id], now.current == app.current else { continue }
      if now.glance != new.line { now.glance = new.line; save(now) }
      if running[app.id] == nil { note(new.reminders, for: app.id) }
    }
    reminders?.sync(apps)
  }

  @concurrent private nonisolated static func glance(_ code: String, _ state: String?, _ me: String) async -> Glance? {
    try? Engine(code: code, host: Host(me: me)).glance(state: state)
  }

  func delete(_ id: String) {
    cancel(id)
    if let page = self[id]?.origin?.page { unwanted.append(page) }
    // An app that has read this one can still hold some of it, and with that whatever this one got from a service.
    let permission = AppRecord.reading(id), reach = reach(id)
    for var app in apps where app.sources.contains(permission) {
      app.used = app.sources.union(reach).subtracting([permission])
      app.allowed.remove(permission)
      running[app.id]?.revoke(permission)
      save(app)
    }
    unshare(id)
    running[id] = nil
    apps.removeAll { $0.id == id }
    reminders?.sync(apps)
    try? FileManager.default.removeItem(at: folder(id))
    let left = apps.flatMap { app in app.versions.compactMap { code(app.id, $0.id) } }.filter { $0.contains("@@") || $0.contains("```assets") }
    Task { await Cellar.sweep(keeping: left) }
  }

  func code(_ id: String, _ version: Int) -> String? { try? String(contentsOf: folder(id).appending(path: "v\(version).js"), encoding: .utf8) }
  func state(_ id: String) -> String? { try? String(contentsOf: folder(id).appending(path: "state.json"), encoding: .utf8) }
  private func folder(_ id: String) -> URL { root.appending(path: id) }
  private func order(_ id: String) -> URL { folder(id).appending(path: "request.json") }

  func save(_ app: AppRecord) {
    if let i = apps.firstIndex(where: { $0.id == app.id }) { apps[i] = app } else { apps.insert(app, at: 0) }
    store(app)
  }

  private func store(_ app: AppRecord) {
    do { try JSONEncoder().encode(app).write(to: folder(app.id).appending(path: "app.json"), options: .atomic) }
    catch { log.error("Saving \(app.id) failed: \(error.localizedDescription)") }
  }
}
