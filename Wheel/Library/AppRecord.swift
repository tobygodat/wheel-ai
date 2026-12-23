import SwiftUI

/// What the library knows about one mini app. Its code and data live beside this in their own files.
nonisolated struct AppRecord: Codable, Identifiable, Hashable, Sendable {
  struct Version: Codable, Hashable, Identifiable, Sendable {
    var id: Int
    var request: String
    var note: String
    var date: Date
    /// The version this one was made from. Missing means the one before it.
    var from: Int?
  }

  var id: String
  var name: String
  var symbol: String
  var color: String
  var glance = ""
  var created = Date.now
  var current = 0
  var versions: [Version] = []
  /// What the person has let it use: "api.example.com" to load from a site, "linear" to read from a connector,
  /// "linear/create_issue" to make that kind of change, "app:b93440ba" to read what another app has saved. The ones with
  /// a space in them are for pages that were brought in: "your agent" to ask it things, "open example.com" for links.
  var allowed: Set<String> = []
  /// The services and apps it has ever been let into. What it saved from them stays after the permission goes.
  var used: Set<String>?
  var sources: Set<String> { (used ?? []).union(allowed.compactMap(Self.source)) }

  /// Stands for a service that another phone got some of its data from, and that the agent there isn't allowed to look at.
  static let elsewhere = "elsewhere"

  /// The service or app a permission is for. A site's name always has a dot in it, and the others never do. None has a space.
  static func source(_ permission: String) -> String? {
    let id = String(permission.prefix { $0 != "/" })
    return id.contains(".") || id.contains(" ") ? nil : id
  }
  static let agent = "your agent"
  /// What it's called to open links to a site, or to another kind of app.
  static func opening(_ place: String) -> String { "open " + place }
  /// The place a permission lets it open.
  static func opened(_ permission: String) -> String? { permission.hasPrefix("open ") ? String(permission.dropFirst(5)) : nil }
  /// The site a permission lets it send something to.
  static func site(_ permission: String) -> String? { let place = opened(permission) ?? permission; return place.contains(".") && !place.contains { "/:".contains($0) } ? place : nil }
  /// What it's called to read this app.
  static func reading(_ id: String) -> String { "app:" + id }
  /// The app a permission lets it read, if that's what it's for.
  static func app(_ permission: String) -> String? { permission.hasPrefix("app:") ? String(permission.dropFirst(4)) : nil }

  /// What it wants to remind the person of, and whether they said yes. Nil until it asks.
  var reminders: [Reminder]?
  var reminding: Bool?

  /// What was already wrong with an app when it was brought in, so the agent isn't sent after it by every small change.
  var flaws: [String]?
  /// Set if one of the person's agents made it somewhere else and sent it here.
  var origin: Origin?
  /// Set while it's used together with other phones nearby.
  var seat: Seat?
  /// Set while it's shared through iCloud. It's never both.
  var place: Place?
  var isTogether: Bool { seat != nil || place != nil }
  /// What there was to say about it while nobody was looking. It's said when it's next opened.
  var unsaid: [Word]?
  struct Word: Codable, Hashable { var title: String, message: String }
  /// True for an app that another phone shares. Only that phone changes its code.
  var isGuest: Bool { seat?.isHost == false || place?.isHost == false }

  /// What the person set by hand. `name` and `color` above already include it.
  var arrangement: Arrangement?
  /// The pot thrown for its icon, and the color that picture was fired in.
  var pot: Pot?
  var fired: String?

  /// Older records only stored the pot. Keep it available when another design is selected.
  var chosenIcon: IconChoice?
  var icon: IconChoice { chosenIcon ?? (pot == nil ? .original : .pot) }

  // Everything added since build 1 is optional, because the apps already on a phone don't have it.
  enum CodingKeys: String, CodingKey { case id, name, symbol, color, glance, created, current, versions, arrangement, pot, fired, chosenIcon, reminders, reminding, used, flaws, seat, origin, place, unsaid, allowed = "allowedSites" }

  /// How the version in use came about, oldest first. Versions made and then abandoned aren't part of it.
  var lineage: [Version] {
    var line: [Version] = [], next = current
    while let version = versions.first(where: { $0.id == next }) { line.insert(version, at: 0); next = version.from ?? version.id - 1 }
    return line
  }

  var tint: Color { Palette.tint(color) ?? .gray }
}
