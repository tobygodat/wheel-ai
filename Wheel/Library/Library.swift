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
    let isNew: Bool
    /// The error this change is meant to fix, kept so a second try mentions it too.
    let problem: Problem?
    var progress = Maker.Progress()
    var error: String?
    /// A service to connect before trying again.
    var needs: String?
    @ObservationIgnored var task: Task<Void, Never>?
    init(id: String, request: String, isNew: Bool, problem: Problem? = nil) { self.id = id; self.request = request; self.isNew = isNew; self.problem = problem }
  }

  @ObservationIgnored private var running: [String: MiniApp] = [:]
  @ObservationIgnored private var visits: [String: UUID] = [:]
  @ObservationIgnored private let root: URL
  @ObservationIgnored private let connectors: Connectors?
  private let log = Logger(subsystem: "com.tobygodat.wheel", category: "library")

  init(root: URL = URL.applicationSupportDirectory.appending(path: "Apps"), connectors: Connectors? = nil) {
    self.root = root
    self.connectors = connectors
    let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
    apps = folders.compactMap { try? JSONDecoder().decode(AppRecord.self, from: Data(contentsOf: $0.appending(path: "app.json"))) }
      .sorted { $0.created > $1.created }
  }

  subscript(id: String) -> AppRecord? { apps.first { $0.id == id } }

  // MARK: Making and changing

  /// Starts a new app and returns its id straight away, so there is somewhere to watch it take shape.
  func make(_ request: String, with agent: any Agent) -> String {
    let id = UUID().uuidString.prefix(8).lowercased()
    start(Job(id: id, request: request, isNew: true), Maker.Job(request: request), agent)
    return id
  }

  func change(_ id: String, _ request: String, problem: Problem? = nil, with agent: any Agent) {
    guard let app = self[id] else { return }
    let job = Maker.Job(request: request, code: code(id, app.current), state: state(id), problem: problem, earlier: app.lineage.map(\.request).suffix(8))
    start(Job(id: id, request: request, isNew: false, problem: problem), job, agent)
  }

  func retry(_ job: Job, with agent: any Agent) {
    if job.isNew { start(Job(id: job.id, request: job.request, isNew: true), Maker.Job(request: job.request), agent) }
    else { change(job.id, job.request, problem: job.problem, with: agent) }
  }

  func cancel(_ id: String) { jobs.removeValue(forKey: id)?.task?.cancel() }

  private func start(_ job: Job, _ work: Maker.Job, _ agent: any Agent) {
    cancel(job.id)
    jobs[job.id] = job
    // iOS allows about half a minute after the person leaves. It quits the app if this isn't given back in time.
    var time = UIBackgroundTaskIdentifier.invalid
    let giveBack: @MainActor @Sendable () -> Void = { UIApplication.shared.endBackgroundTask(time); time = .invalid }
    time = UIApplication.shared.beginBackgroundTask(expirationHandler: giveBack)
    job.task = Task {
      defer { giveBack() }
      do {
        await connectors?.refresh()
        let maker = Maker(agent: agent, connectors: (connectors?.all ?? []).filter { !$0.signedOut }) { [connectors] service, tool, arguments in
          try await connectors?.look(service, tool, arguments, for: agent.company) ?? ""
        }
        let made = try await maker.make(work) { progress in await MainActor.run { job.progress = progress } }
        guard !Task.isCancelled else { return }
        try add(made, to: job.id, request: job.request)
        jobs[job.id] = nil
      } catch is CancellationError {
      } catch {
        log.error("Making \(job.id) failed: \(error.localizedDescription)")
        job.error = error.localizedDescription
        if case .needs(let service, _) = error as? AgentError { job.needs = service }
      }
    }
  }

  func add(_ made: Maker.Made, to id: String, request: String) throws {
    var app = self[id] ?? AppRecord(id: id, name: "", symbol: "", color: "")
    let version = AppRecord.Version(id: (app.versions.map(\.id).max() ?? 0) + 1, request: request, note: made.note, date: .now, from: app.current)
    app.versions.append(version)
    app.current = version.id
    dress(&app, in: made.checked)
    try FileManager.default.createDirectory(at: folder(id), withIntermediateDirectories: true)
    try Data(made.code.utf8).write(to: folder(id).appending(path: "v\(app.current).js"), options: .atomic)
    save(app)
    running[id]?.replace(code: made.code)
    if running[id] == nil { Task { await refresh() } }
  }

  func use(version: Int, of id: String) async {
    guard var app = self[id], let code = code(id, version) else { return }
    app.current = version
    dress(&app, in: await Checker.check(code: code, state: nil))
    save(app)
    running[id]?.replace(code: code)
  }

  private func dress(_ app: inout AppRecord, in checked: Checked) {
    if !checked.name.isEmpty { app.name = checked.name }
    app.symbol = UIImage(systemName: checked.symbol) == nil ? "app.dashed" : checked.symbol
    app.color = Palette.names[checked.color] == nil ? "gray" : checked.color
  }

  // MARK: Running

  func open(_ id: String) -> MiniApp? {
    if let app = running[id] { return app }
    guard let record = self[id], let code = code(id, record.current) else { return nil }
    let visit = UUID()
    visits[id] = visit
    let app = MiniApp(code: code, state: state(id), tint: record.tint, allowed: record.allowed, connectors: connectors, save: { [weak self] state, glance in
      // Something the app was still loading when it closed can finish later, but not over a newer visit's data.
      guard let self, self[id] != nil, visits[id] == visit else { return }
      if let state { try? Data(state.utf8).write(to: folder(id).appending(path: "state.json"), options: .atomic) }
      if let glance, var app = self[id], app.glance != glance { app.glance = glance; save(app) }
    }, allow: { [weak self] permission in
      guard let self, var app = self[id] else { return }
      app.allowed.insert(permission)
      save(app)
    })
    running[id] = app
    return app
  }

  func revoke(_ permission: String, from id: String) {
    guard var app = self[id] else { return }
    app.allowed.remove(permission)
    running[id]?.revoke(permission)
    save(app)
  }

  /// Disconnecting a service also takes back what every app was allowed to do with it.
  func forget(connector: String) {
    for app in apps { for permission in app.allowed where permission == connector || permission.hasPrefix(connector + "/") { revoke(permission, from: app.id) } }
  }

  /// Closing drops the app's temporary `ui`, timers and engine, like quitting any other app.
  func close(_ id: String) { running.removeValue(forKey: id)?.close() }

  /// Works out every app's line again. "3 of 8 glasses" is wrong the next morning, even if nobody has opened the app.
  func refresh() async {
    for app in apps {
      guard let code = code(app.id, app.current), let line = await Self.glance(code, state(app.id)) else { continue }
      if var now = self[app.id], now.current == app.current, now.glance != line { now.glance = line; save(now) }
    }
  }

  @concurrent private nonisolated static func glance(_ code: String, _ state: String?) async -> String? {
    try? Engine(code: code, host: Host()).glance(state: state)
  }

  func delete(_ id: String) {
    cancel(id)
    running[id] = nil
    apps.removeAll { $0.id == id }
    try? FileManager.default.removeItem(at: folder(id))
  }

  func code(_ id: String, _ version: Int) -> String? { try? String(contentsOf: folder(id).appending(path: "v\(version).js"), encoding: .utf8) }
  func state(_ id: String) -> String? { try? String(contentsOf: folder(id).appending(path: "state.json"), encoding: .utf8) }
  private func folder(_ id: String) -> URL { root.appending(path: id) }

  private func save(_ app: AppRecord) {
    if let i = apps.firstIndex(where: { $0.id == app.id }) { apps[i] = app } else { apps.insert(app, at: 0) }
    do { try JSONEncoder().encode(app).write(to: folder(app.id).appending(path: "app.json"), options: .atomic) }
    catch { log.error("Saving \(app.id) failed: \(error.localizedDescription)") }
  }
}
