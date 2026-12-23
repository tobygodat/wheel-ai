import SwiftUI

/// One mini app filling the screen. What wheel.ai adds waits behind a handle at the edge.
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
  /// The screen as it was when they asked for a change, for pointing at.
  @State private var shot: UIImage?
  /// What the agent said it changed, shown for a moment once the change is in.
  @State private var news: String?
  @State private var failed = false

  /// The new app being watched. If the person is busy with it when it's done, it stays until they open it.
  @State private var watched: Library.Job?
  @State private var front = Opening.Front()
  @State private var opening: Opening.Still?

  enum Sheet: Identifiable { case change, versions, permissions, place, connect, icon, share; var id: Self { self } }

  var body: some View {
    let job = library.jobs[id], record = library[id]
    let making = watched.flatMap { record == nil && job != nil || record != nil && ($0.touched || app == nil) ? $0 : nil }
    Group {
      if let making {
        Making(job: making, ready: record != nil, front: front, open: { library.take(id); reveal() }, retry: retry, connect: connect,
               ask: { ask($0) }, leave: { router.showLibrary() })
      } else if let app, let record {
        Group { if let problem = app.problem { broken(app, problem, job?.isExtra == true ? nil : job) } else if let tree = app.tree { running(app, tree, record) } }
          .modifier(EdgeMenu(items: menu(record, job), busy: job.map { $0.isExtra ? "Looking it over" : $0.words }, tint: app.tint, hidden: app.arranging, news: $news, show: app.offered ? { app.accept() } : nil))
          .ignoresSafeArea(.keyboard, edges: shot == nil ? [] : .bottom).accessibilityHidden(shot != nil)
          .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in app.isTyping = true }
          .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in app.isTyping = false }
      } else if record != nil || job != nil { Color(uiColor: .systemGroupedBackground).ignoresSafeArea() }
      else { ContentUnavailableView("This app was deleted", systemImage: "trash", description: Text("Its Home Screen icon can go too.")).toolbarLibrary(router) }
    }
    .onAppear { app = library.open(id) }
    .onChange(of: job.map(ObjectIdentifier.init), initial: true) { if let job, job.isNew { watched = job } }
    .onDisappear { library.close(id) }
    .onChange(of: phase) { if phase == .active { app?.wake() } }
    .onChange(of: record?.current) { if watched == nil { withAnimation(.smooth) { app = library.open(id) } } else if watched?.touched == false { reveal() } }
    .onChange(of: record?.versions.last) { old, new in
      guard old != nil, let new else { return }
      let note = new.note.isEmpty && app?.offered == true ? "It looks a little better now." : new.note
      if !note.isEmpty { withAnimation(.smooth) { news = note } }
    }
    .onChange(of: library.rooms[id]?.here) { old, new in
      guard let old, let new, let seat = record?.seat, new > old || new == 1 && !seat.isHost else { return }
      withAnimation(.smooth) { news = new == 1 ? "The others aren't around now. What you do goes through when they are." : "\(new) phones have this open now." }
    }
    .overlay { if let opening { Opening(still: opening) { app?.isDrawn != false } done: { self.opening = nil }.id(opening.id) } }
    .overlay {
      if let shot {
        Pointing(shot: shot, text: $wish) { change(wish, view: Picture(title: "What they had in front of them", image: $0)); wish = ""; self.shot = nil } close: { self.shot = nil }
          .interactiveDismissDisabled()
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
      case .share: if let record { ShareSheet(app: record) }
      }
    }
    .alert(job?.needs.flatMap(connectors.name).map { "This needs \($0)" } ?? "That change didn't work", isPresented: $failed) {
      if let service = job?.needs, let name = connectors.name(service) { Button("Connect \(name)") { connect(service) } } else { Button("Try Again", action: retry) }
      Button("Cancel", role: .cancel) { library.cancel(id) }
    } message: { Text("\(job?.error ?? "") Your app is the way it was.") }
    .onChange(of: job?.isNew == false && job?.error != nil, initial: true) { failed = $1 }
  }

  /// Opens the new app, out of its own picture if there's one in front.
  private func reveal() {
    let pictures = watched?.progress.pictures ?? [], card = front.place.flatMap { pictures.indices.contains($0) ? UIImage(data: pictures[$0].jpeg) : nil }
    if let screen = Camera.still() { opening = .init(screen: screen, card: card, frame: front.frame) }
    watched = nil
    app = library.open(id)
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
      .onChange(of: app.fixing) {
        guard let problem = app.fixing else { return }
        app.fixing = nil
        // Asking for this now would throw away the change they're waiting for.
        if let job = library.jobs[id], !job.isExtra { app.tell("It's already being changed", "If this still happens afterwards, ask for it to be fixed.") }
        else { change("Fix that error.", problem: problem) }
      }
      .onChange(of: app.sharing, initial: true) { if let text = app.sharing { app.sharing = nil; Task { await Overlay.share([text]) } } }
  }

  private func broken(_ app: MiniApp, _ problem: Problem, _ job: Library.Job?) -> some View {
    NavigationStack {
      ContentUnavailableView {
        Label(job == nil ? "This app hit a problem" : "Fixing it", systemImage: "exclamationmark.triangle")
      } description: { Text(job?.words ?? problem.localizedDescription) } actions: {
        if job == nil {
          if library[id]?.isGuest != true { Button("Ask Agent to Fix It") { change("Fix that error.", problem: problem) }.buttonStyle(.borderedProminent) }
          Button("Start Again") { app.restart() }
        } else { ProgressView() }
      }
    }
  }

  private func menu(_ record: AppRecord, _ job: Library.Job?) -> [EdgeMenu.Item] {
    // The next change doesn't wait for touch-ups to the last one.
    var items = app?.offered == true ? [EdgeMenu.Item(title: "Show touch-ups", symbol: "paintbrush") { app?.accept() }] : []
    // Its code comes from the phone that shares it.
    let isMine = !record.isGuest
    if isMine { items += [job?.isExtra != false ? EdgeMenu.Item(title: "Change this app", symbol: "square.and.pencil", atOnce: true, action: wonder)
              : .init(title: "Stop changing it", symbol: "stop") { library.cancel(id) }] }
    // A page made for the web has no parts of wheel.ai's to move.
    if app?.problem == nil, app?.isWeb == false { items.append(.init(title: "Arrange", symbol: "rectangle.3.group") { withAnimation(.smooth) { app?.arranging = true } }) }
    items.append(.init(title: "App icon", symbol: "app.badge.checkmark") { sheet = .icon })
    if isMine { items.append(.init(title: "Versions", symbol: "clock.arrow.circlepath") { sheet = .versions }) }
    if !record.allowed.isEmpty || record.reminding != nil { items.append(.init(title: "Permissions", symbol: "hand.raised") { sheet = .permissions }) }
    items += [!record.isTogether ? .init(title: "Share", symbol: "square.and.arrow.up") { sheet = .share } : .init(title: "Used together", symbol: "person.2") { sheet = .share },
              .init(title: "Add to Home Screen", symbol: "plus.app") { sheet = .place }, .init(title: "All apps", symbol: "square.grid.2x2", away: true) { router.showLibrary() }]
    return items
  }

  /// Asks what to change, with a picture of the screen to point at if the agent can see it.
  private func wonder() {
    guard let agent = connection.agent else { sheet = .connect; return }
    guard agent.sees, !library.isPrivate(id), app?.problem == nil, let picture = Camera.snap(app?.theme.scheme) else { sheet = .change; return }
    shot = picture
  }

  private func change(_ request: String, problem: Problem? = nil, view: Picture? = nil) {
    guard let agent = connection.agent else { sheet = .connect; return }
    library.change(id, request, problem: problem, view: view, with: agent)
  }

  /// A change to one part, asked for while arranging.
  private func ask(_ request: String) {
    if library[id]?.isGuest == true { app?.tell("Only the phone that shares it can change it", "You can still move things around here."); return }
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
    let asks = question.callback != nil || question.wish != nil || question.decide != nil
    if asks { alert.addAction(UIAlertAction(title: question.wish == nil && question.decide == nil ? "Cancel" : question.action == "Allow" ? "Don't Allow" : "Not Now", style: .cancel) { _ in app.answer(question, yes: false) }) }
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

  /// True if they sent or saved it somewhere.
  @discardableResult static func share(_ items: [Any]) async -> Bool {
    guard let front = await front() else { return false }
    return await withCheckedContinuation { answer in
      let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
      var waiting: CheckedContinuation<Bool, Never>? = answer
      sheet.completionWithItemsHandler = { activity, done, _, _ in
        // Backing out of one choice leaves the sheet up for another.
        guard done || activity == nil else { return }
        waiting?.resume(returning: done)
        waiting = nil
      }
      front.present(sheet, animated: true)
    }
  }

  /// What a web page says with `alert`, `confirm` or `prompt`. Nil for Cancel.
  static func dialog(_ message: String, kind: PageDialog, start: String?) async -> String? {
    guard let front = await front() else { return nil }
    return await withCheckedContinuation { answer in
      let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
      if kind == .prompt { alert.addTextField { $0.text = start } }
      if kind != .alert { alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in answer.resume(returning: nil) }) }
      alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak alert] _ in answer.resume(returning: alert?.textFields?.first?.text ?? "") })
      front.present(alert, animated: true)
    }
  }
}
