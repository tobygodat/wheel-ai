import CoreTransferable
import UniformTypeIdentifiers

/// An app on its way to another phone: its code, and how it's dressed. Nothing that was saved in it goes along.
nonisolated struct Parcel: Codable, Equatable, Sendable {
  var format = 1
  var name: String, symbol: String, color: String, code: String
  var arrangement: Arrangement?
  var choice: IconChoice?
  var pot: Pot?
  /// The pictures, fonts and the like of an app that was brought in, by the names its code has for them.
  var assets: [String: Data]?

  /// Apps that were brought in came with 2. Everything else still says 1, so an older wheel.ai can open it.
  static let latest = 2, limit = 60_000_000

  init(name: String, symbol: String, color: String, code: String, arrangement: Arrangement? = nil, choice: IconChoice? = nil, pot: Pot? = nil) {
    (self.name, self.symbol, self.color, self.code, self.arrangement, self.choice, self.pot) = (name, symbol, color, code, arrangement, choice, pot)
  }

  /// Reads one from somewhere else, where anyone could have written it.
  init(_ data: Data) throws {
    guard data.count <= Self.limit else { throw Problem(message: "That app is too big to open.") }
    let format = (try? JSONDecoder().decode(JSON.self, from: data))?["format"]?.number
    if let format, format > Double(Self.latest) { throw Problem(message: "That app comes from a newer wheel.ai. Update yours to open it.") }
    guard let read = try? JSONDecoder().decode(Parcel.self, from: data), read.code.contains("app(") else { throw Problem(message: "There's no app in that file.") }
    self = read.clean
  }

  /// One with everything its code needs from the cellar in it.
  func packed() -> Parcel {
    let source = Source(code)
    guard source.isWeb else { return self }
    var full = self
    full.format = 2
    full.assets = Dictionary(uniqueKeysWithValues: Cellar.names(in: source).compactMap { name in Cellar.data(name).map { (name, $0) } })
    return full
  }

  /// Puts those in this phone's cellar. Each goes under the name for what's really in it, whatever it was sent as.
  func unpack() throws { for data in (assets ?? [:]).values { _ = try Cellar.keep(data) } }

  /// The same with anything that couldn't be drawn left out.
  var clean: Parcel {
    var clean = self
    clean.name = String(name.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(60))
    if pot?.isSound == false { clean.pot = nil }
    if clean.pot == nil, choice == .pot { clean.choice = nil }
    return clean
  }
}

nonisolated extension Pot {
  /// False for numbers no wheel could have made.
  var isSound: Bool {
    let full = Self.last + 1
    return radii.count == full && walls.count == full && (bands.isEmpty || bands.count == full)
      && ([height, open] + radii + walls + bands).allSatisfy { $0.isFinite && (0...1_000).contains($0) } && height > 1 && radii.max()! > 1
  }
}

nonisolated extension UTType { static let wheelApp = UTType(exportedAs: "com.tobygodat.wheel.app", conformingTo: .data) }

/// An app's icon, for the sheet that asks where to send it.
nonisolated struct Portrait: Transferable {
  let id: String

  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(exportedContentType: .png) { portrait in
      guard let app = await Shared.library[portrait.id], let png = await MiniAppEntity.png(app) else { throw Problem(message: "That app is gone.") }
      return png
    }
  }
}

/// A copy of an app as a file. It's only put together once there's somewhere to send it.
nonisolated struct Package: Transferable {
  let id: String, name: String

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(exportedContentType: .wheelApp) { SentTransferredFile(try await $0.file()) }
  }

  func file() async throws -> URL {
    guard let parcel = await Shared.library.parcel(id)?.packed() else { throw Problem(message: "That app is gone.") }
    let data = try JSONEncoder().encode(parcel)
    guard data.count <= Parcel.limit else { throw Problem(message: "\(name) is too big to send.") }
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString), title = name.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined(separator: " ")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appending(path: (title.isEmpty || title.hasPrefix(".") ? "App" : title) + ".wheel")
    try data.write(to: file)
    return file
  }
}
