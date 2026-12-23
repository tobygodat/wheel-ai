import AppIntents
import SwiftUI

/// Makes every mini app something the Home Screen, Siri, Spotlight and the Action button can open.
///
/// iOS has no way for an app to add its own icons, but Shortcuts can add one for any `OpenIntent`.
/// It takes the name and picture from here, so the icon arrives finished.
struct MiniAppEntity: AppEntity {
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "App"
  static let defaultQuery = Query()
  struct Appearance: Equatable {
    let id, name, symbol, color: String
    let choice: IconChoice
    let pot: Pot?
    init(_ app: AppRecord) {
      (id, name, symbol, color, choice, pot) = (app.id, app.name, app.symbol, app.color, app.icon, app.pot)
    }
  }

  let id: String
  let name: String
  let icon: Data?
  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(title: "\(name)", image: icon.map { .init(data: $0, isTemplate: false) } ?? .init(systemName: "app"))
  }

  @MainActor init(_ app: AppRecord) { id = app.id; name = app.name; icon = Self.png(app) }

  @MainActor static func png(_ app: AppRecord) -> Data? {
    // Read from disk, because this can run while wheel.ai is in the background, where nothing may be drawn in 3D.
    if let picture = Shared.library.picture(of: app) { return picture.pngData() }
    let renderer = ImageRenderer(content: IconArt(symbol: app.symbol, tint: app.tint, choice: app.icon).frame(width: 180, height: 180))
    renderer.scale = 2
    return renderer.uiImage?.pngData()
  }

  struct Query: EntityQuery {
    @MainActor func entities(for ids: [String]) async -> [MiniAppEntity] { ids.compactMap { Shared.library[$0] }.map(MiniAppEntity.init) }
    @MainActor func suggestedEntities() async -> [MiniAppEntity] { Shared.library.apps.map(MiniAppEntity.init) }
  }
}

struct OpenMiniApp: OpenIntent {
  static let title: LocalizedStringResource = "Open App"
  static let description = IntentDescription("Opens something you made in wheel.ai.")
  // Come forward straight away. Waiting for perform() first (.deferred) opened about half a second slower.
  static let supportedModes: IntentModes = .foreground(.immediate)
  @Parameter(title: "App") var target: MiniAppEntity
  @MainActor func perform() async throws -> some IntentResult { Shared.router.jump(to: target.id); return .result() }
}

struct WheelShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(intent: OpenMiniApp(), phrases: ["Open \(\.$target) in \(.applicationName)"], shortTitle: "Open App", systemImageName: "circle.circle")
  }
}
