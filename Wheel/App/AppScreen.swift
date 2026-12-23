import SwiftUI

/// One mini app filling the screen, with the host kept to a single button.
struct AppScreen: View {
  let id: String
  @Environment(Library.self) private var library
  @Environment(Connection.self) private var connection
  @Environment(Router.self) private var router
  @Environment(Connectors.self) private var connectors
  @Environment(\.scenePhase) private var phase
  @State private var app: MiniApp?
  @State private var sheet: Sheet?
  @State private var wish = ""
  /// What the agent said it changed, shown for a moment once the change is in.
  @State private var news: String?
  @State private var failed = false

  /// The new app being watched. If the person is busy with it when it's done, it stays until they open it.
  @State private var watched: Library.Job?

  enum Sheet: Identifiable { case change, versions, permissions, place, connect, icon; var id: Self { self } }

  var body: some View {
    let job = library.jobs[id], record = library[id]
    let making = watched.flatMap { record == nil && job != nil || record != nil && $0.touched ? $0 : nil }
    Group {
      if let making {
        Making(job: making, ready: record != nil, open: { withAnimation(.smooth) { watched = nil; app = library.open(id) } }, retry: retry, connect: connect,
               ask: { ask($0) }, leave: { router.showLibrary() })
      } else if let app, let record {
        if let problem = app.problem { broken(app, problem, job) } else if let tree = app.tree { running(app, tree, record) }
      } else if record != nil || job != nil { Color(uiColor: .systemGroupedBackground).ignoresSafeArea() }
      else { ContentUnavailableView("This app was deleted", systemImage: "trash", description: Text("Its Home Screen icon can go too.")).toolbarLibrary(router) }
    }
    .onAppear { app = library.open(id) }
    .onChange(of: job.map(ObjectIdentifier.init), initial: true) { if let job, job.isNew { watched = job } }
    .onDisappear { library.close(id) }
    .onChange(of: phase) { if phase == .active { app?.wake() } }
    .onChange(of: record?.current) { if making == nil { withAnimation(.smooth) { watched = nil; app = library.open(id) } } }
    .onChange(of: record?.versions.last) { old, new in if old != nil, let note = new?.note, !note.isEmpty { withAnimation(.snappy) { news = note } } }
    .overlay(alignment: .bottom) {
      if let news {
        Button { withAnimation(.snappy) { self.news = nil } } label: { Text(news).font(.subheadline).multilineTextAlignment(.leading).padding(.horizontal, 18).padding(.vertical, 13) }
          .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22, style: .continuous))
          .padding(.horizontal, 16).padding(.bottom, 8)
          .transition(.move(edge: .bottom).combined(with: .opacity))
          .task(id: news) { try? await Task.sleep(for: .seconds(8)); withAnimation(.snappy) { self.news = nil } }
      }
    }
    .sensoryFeedback(.success, trigger: record?.current) { old, _ in old != nil || record != nil }
    .sheet(item: $sheet) { sheet in
      switch sheet {
      case .change: ChangeSheet(text: $wish) { change(wish); wish = "" }
      case .versions: if let record { VersionsView(app: record) }
      case .permissions: if let record { PermissionsView(app: record) }
      case .place: if let record { HomeScreenSheet(app: record) }
      case .connect: ConnectView()
      case .icon: IconSheet(id: id)
      }
    }
    .alert(job?.needs.flatMap(connectors.name).map { "This needs \($0)" } ?? "That change didn't work", isPresented: $failed) {
      if let service = job?.needs, let name = connectors.name(service) { Button("Connect \(name)") { connect(service) } } else { Button("Try Again", action: retry) }
      Button("Cancel", role: .cancel) { library.cancel(id) }
    } message: { Text("\(job?.error ?? "") Your app is the way it was.") }
    .onChange(of: job?.isNew == false && job?.error != nil, initial: true) { failed = $1 }
  }

  /// Connects the service the agent asked for, then carries on with the same request.
  private func connect(_ service: String) {
    Task {
      do { try await connectors.connect(service); retry() }
      catch is CancellationError { if library.jobs[id]?.isNew == false { failed = true } }
      catch { if let job = library.jobs[id] { job.error = error.localizedDescription; failed = !job.isNew } }
    }
  }

  private func running(_ app: MiniApp, _ tree: Node, _ record: AppRecord) -> some View {
    VStack(spacing: 0) {
      Group { if tree.kind == "Tabs" { TabsView(node: tree) } else { StackView(root: tree, stack: "root") } }
        .environment(app).tint(app.tint).preferredColorScheme(app.theme.scheme)
        .environment(\.hostButton, app.arranging ? nil : AnyView(hostButton(record, library.jobs[id])))
        .environment(\.hostAction, AnyView(Button("Done") { withAnimation(.smooth) { app.arranging = false } }.fontWeight(.semibold)))
      if app.arranging {
        ArrangePanel(app: app, name: record.name, symbol: record.symbol, color: record.color, original: Arrangement.moved(record.color, from: record.arrangement?.color, to: nil),
                     choice: record.icon, picture: library.picture(of: record), makeIcon: { sheet = .icon }, ask: { ask($0) })
          .background { Color(uiColor: .secondarySystemGroupedBackground).ignoresSafeArea(edges: .bottom) }
          .transition(.move(edge: .bottom))
      }
    }
      // Neither a game's drags nor pulling down to refresh should swipe the app away.
      .interactiveDismissDisabled(app.arranging || tree.contains { ["Canvas", "Page"].contains($0.kind) || $0.handles("refresh") })
      // `initial`, because an app can ask something the moment it opens.
      .onChange(of: app.question?.id, initial: true) { if let question = app.question { Task { await Overlay.ask(question, in: app) } } }
      .onChange(of: app.sharing, initial: true) { if let text = app.sharing { app.sharing = nil; Task { await Overlay.share(text) } } }
  }

  private func broken(_ app: MiniApp, _ problem: Problem, _ job: Library.Job?) -> some View {
    NavigationStack {
      ContentUnavailableView {
        Label(job == nil ? "This app hit a problem" : "Fixing it", systemImage: "exclamationmark.triangle")
      } description: { Text(job?.words ?? problem.localizedDescription) } actions: {
        if job == nil {
          Button("Ask Agent to Fix It") { change("Fix that error.", problem: problem) }.buttonStyle(.borderedProminent)
          Button("Start Again") { app.restart() }
        } else { ProgressView() }
      }
      .toolbar { if let record = library[id] { ToolbarItem(placement: .topBarLeading) { hostButton(record, job) } } }
    }
  }

  private func hostButton(_ record: AppRecord, _ job: Library.Job?) -> some View {
    Menu {
      if let job {
        Section("Changing: \(job.words)") { Button("Stop", systemImage: "stop") { library.cancel(id) } }
      } else {
        Button("Change This App", systemImage: "square.and.pencil") { sheet = connection.agent == nil ? .connect : .change }
      }
      Button("Arrange", systemImage: "rectangle.3.group") { withAnimation(.smooth) { app?.arranging = true } }.disabled(app?.tree == nil || app?.problem != nil)
      Button("App Icon", systemImage: "app.badge.checkmark") { sheet = .icon }
      Button("Versions", systemImage: "clock.arrow.circlepath") { sheet = .versions }
      if !record.allowed.isEmpty { Button("Permissions", systemImage: "hand.raised") { sheet = .permissions } }
      Button("Add to Home Screen", systemImage: "plus.app") { sheet = .place }
      Divider()
      Button("All Apps", systemImage: "square.grid.2x2") { router.showLibrary() }
    } label: {
      if job == nil { WheelMark() } else { ProgressView().controlSize(.small) }
    }.tint(.primary)
  }

  private func change(_ request: String, problem: Problem? = nil) {
    guard let agent = connection.agent else { sheet = .connect; return }
    library.change(id, request, problem: problem, with: agent)
  }

  /// A change to one part, asked for while arranging.
  private func ask(_ request: String) {
    guard let agent = connection.agent else { sheet = .connect; return }
    library.ask(id, request, with: agent)
  }

  private func retry() {
    guard let agent = connection.agent else { sheet = .connect; return }
    if let job = library.jobs[id] { library.retry(job, with: agent) }
  }
}

private extension View {
  func toolbarLibrary(_ router: Router) -> some View {
    NavigationStack { self.toolbar { ToolbarItem(placement: .topBarLeading) { Button { router.showLibrary() } label: { WheelMark() } } } }
  }
}

nonisolated extension Node {
  func contains(_ test: (Node) -> Bool) -> Bool { test(self) || kids.contains { $0.contains(test) } }
}

/// Alerts and share sheets for a mini app. UIKit shows these over whatever is in front, including
/// the app's own sheets, which SwiftUI's modifiers can't do from here.
enum Overlay {
  /// The top screen once everything has stopped sliding. UIKit drops anything shown while another screen is moving.
  private static func front() async -> UIViewController? {
    for _ in 0..<60 {
      try? await Task.sleep(for: .milliseconds(50))
      var top = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
      var moving = top == nil
      while let next = top?.presentedViewController { moving = moving || next.isBeingPresented || next.isBeingDismissed; top = next }
      if !moving { return top }
    }
    return nil
  }

  static func ask(_ question: MiniApp.Question, in app: MiniApp) async {
    guard let front = await front(), app.question?.id == question.id else { return }
    let alert = UIAlertController(title: question.title, message: question.message.isEmpty ? nil : question.message, preferredStyle: .alert)
    let asks = question.callback != nil || question.wish != nil
    if asks { alert.addAction(UIAlertAction(title: question.wish == nil ? "Cancel" : question.action == "Allow" ? "Don't Allow" : "Not Now", style: .cancel) { _ in app.answer(question, yes: false) }) }
    alert.addAction(UIAlertAction(title: asks ? question.action : "OK", style: question.destructive ? .destructive : .default) { _ in app.answer(question, yes: true) })
    front.present(alert, animated: true)
  }

  /// Asks over whatever is on screen. If nothing is, because the person has left, that's a no.
  static func confirm(_ title: String, _ message: String, action: String) async -> Bool {
    guard let front = await front() else { return false }
    return await withCheckedContinuation { answer in
      let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
      alert.addAction(UIAlertAction(title: "Don't Allow", style: .cancel) { _ in answer.resume(returning: false) })
      alert.addAction(UIAlertAction(title: action, style: .default) { _ in answer.resume(returning: true) })
      front.present(alert, animated: true)
    }
  }

  static func share(_ text: String) async { await front()?.present(UIActivityViewController(activityItems: [text], applicationActivities: nil), animated: true) }
}
