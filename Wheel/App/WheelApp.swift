import SwiftUI

/// The objects everything hangs off. App Intents need them as well as the views.
enum Shared {
  static let connectors = Connectors()
  static let reminders = Reminders()
  static let library = Library(connectors: connectors, reminders: reminders)
  static let connection = Connection()
  static let router = Router()
}

@main struct WheelApp: App {
  // Before anything is on screen, or iOS drops the tap that opened wheel.ai.
  init() { Shared.reminders.listen() }

  var body: some Scene {
    WindowGroup {
      RootView()
        .environment(Shared.library).environment(Shared.connection).environment(Shared.router).environment(Shared.connectors)
    }
  }
}

@Observable final class Router {
  /// An app opened from its own Home Screen icon. It fills the window with nothing behind it.
  private(set) var direct: String?
  /// An app opened from the library, which it grows out of and shrinks back into.
  var opened: Opened?
  struct Opened: Identifiable, Equatable { let id: String }

  func jump(to id: String) {
    // Already on screen either way: leave it exactly as it is.
    guard direct != id, opened?.id != id, Shared.library[id] != nil else { return }
    var now = Transaction(animation: nil)
    now.disablesAnimations = true
    withTransaction(now) { opened = nil; direct = id }
  }

  func showLibrary() {
    if direct != nil { withAnimation(.smooth(duration: 0.3)) { direct = nil } }
    opened = nil
  }
}

struct RootView: View {
  @Environment(Router.self) private var router
  @Environment(Library.self) private var library
  @Environment(Connection.self) private var connection
  @Environment(\.scenePhase) private var phase

  var body: some View {
    Group {
      if let id = router.direct { AppScreen(id: id).id(id).transition(.opacity) } else { LibraryView().transition(.opacity) }
    }
    .task { PageHost.prepare() }
    .onChange(of: phase, initial: true) { if phase == .active { library.resume(with: connection.agent) } }
    // Siri, Spotlight and Shortcuts only learn about new apps when told.
    .onChange(of: library.apps.map { MiniAppEntity.Appearance($0) }, initial: true) { WheelShortcuts.updateAppShortcutParameters() }
  }
}
