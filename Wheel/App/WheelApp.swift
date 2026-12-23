import CloudKit
import SwiftUI

/// The objects everything hangs off. App Intents need them as well as the views.
enum Shared {
  static let connectors = Connectors()
  static let reminders = Reminders()
  static let library = Library(connectors: connectors, reminders: reminders, agent: { connection.agent })
  static let connection = Connection()
  static let router = Router()
  static let mailbox = Mailbox()
}

/// iOS gives invitations from iCloud to a scene's delegate and to nobody else.
private final class Doorman: NSObject, UIWindowSceneDelegate {
  func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) { if let metadata = options.cloudKitShareMetadata { Shared.router.receive(metadata) } }
  func windowScene(_ scene: UIWindowScene, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) { Shared.router.receive(metadata) }
}

private final class Doors: NSObject, UIApplicationDelegate {
  func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
    let setup = UISceneConfiguration(name: nil, sessionRole: session.role)
    setup.delegateClass = Doorman.self
    return setup
  }
}

@main struct WheelApp: App {
  @UIApplicationDelegateAdaptor private var doors: Doors

  // Before anything is on screen, or iOS drops the tap that opened wheel.ai.
  init() { Shared.reminders.listen() }

  var body: some Scene {
    WindowGroup {
      RootView()
        .environment(Shared.library).environment(Shared.connection).environment(Shared.router).environment(Shared.connectors).environment(Shared.mailbox)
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

  /// Something that came from another phone.
  var arrival: Arrival?
  enum Arrival: Identifiable {
    case parcel(Parcel), invite(Invite), welcome(Welcome), problem(String)
    var id: String { switch self { case .parcel(let parcel): "parcel" + parcel.code; case .invite(let invite): invite.seat.room; case .welcome(let welcome): welcome.id; case .problem(let words): words } }
  }

  /// Opens an invite, or a file someone sent. That's either where they keep it, or a copy iOS puts in wheel.ai's inbox, which
  /// nothing else empties.
  func receive(_ url: URL) {
    guard url.isFileURL else {
      guard let invite = Invite(url) else { return }
      return receive(.invite(invite)) { $0.seat?.room == invite.seat.room }
    }
    // Anything but one of wheel.ai's own files was made somewhere else.
    guard url.pathExtension.lowercased() == "wheel" else { return bring(url) }
    let isTheirs = url.startAccessingSecurityScopedResource()
    defer { if isTheirs { url.stopAccessingSecurityScopedResource() } }
    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    do { show(.parcel(try Parcel(size > Parcel.limit ? Data(count: size) : Data(contentsOf: url)))) } catch { show(.problem((error as? Problem)?.message ?? "That file can't be opened.")) }
    if url.path.contains("/Documents/Inbox/") { try? FileManager.default.removeItem(at: url) }
  }

  /// Opens an invitation that came through iCloud.
  func receive(_ metadata: CKShare.Metadata) {
    guard let welcome = ICloud.welcome(metadata) else { return show(.problem("That invitation can't be opened.")) }
    guard Shared.library.apps.contains(where: { $0.place?.zone == welcome.place.zone }) else { Shared.library.expect(welcome); return show(.welcome(welcome)) }
    // They may be let in again, with the app still here from the last time.
    Task { do { present(try await Shared.library.join(welcome)) } catch { show(.problem(error.localizedDescription)) } }
  }

  /// Shows an invitation, or the app it's for if they have that already, open or not.
  private func receive(_ new: Arrival, unless isTheirs: (AppRecord) -> Bool) {
    if let app = Shared.library.apps.first(where: isTheirs) { present(app.id) } else { show(new) }
  }

  private func present(_ id: String) { if direct != id, opened?.id != id { showLibrary(); opened = .init(id: id) } }

  /// Something being brought in. The library shows it.
  var delivery: Delivery?

  private func bring(_ file: URL) {
    let isBusy = opened != nil || direct != nil || delivery != nil
    delivery = nil
    showLibrary()
    // Whatever was in front has to be gone before a sheet can come up.
    Task { if isBusy { try? await Task.sleep(for: .seconds(0.7)) }; delivery = .init(kind: .files([file])) }
  }

  private func show(_ new: Arrival) {
    let isOpen = direct != nil || opened != nil
    showLibrary()
    // An app that's still on its way out would lend the sheet its own light or dark look.
    Task { if isOpen { try? await Task.sleep(for: .seconds(0.7)) }; arrival = new }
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
    .onOpenURL { router.receive($0) }
    .onChange(of: phase, initial: true) { if phase == .active { library.resume(with: connection.agent); library.wake() } }
    // Siri, Spotlight and Shortcuts only learn about new apps when told.
    .onChange(of: library.apps.map { MiniAppEntity.Appearance($0) }, initial: true) { WheelShortcuts.updateAppShortcutParameters() }
  }
}
