import CryptoKit
import Foundation

/// Where an app that's shared through iCloud is kept: a zone of its own, in the iCloud of whoever shares it.
nonisolated struct Place: Codable, Hashable, Sendable {
  /// The zone's name. It's also the public half of the key that the app's code is signed with. Everyone who's invited can
  /// write to the zone, but nobody else can pass their code off as the app.
  var zone: String
  /// Whose iCloud it's in. Nil for this phone's own.
  var owner: String?
  /// The other half of the key. Only the phone that shares the app has it.
  var key: Data?
  /// Who was signed in to iCloud when this phone got it, by iCloud's own name for them. It's nowhere to be found for anyone
  /// else, and that doesn't mean it's gone.
  var account: String?

  /// True on the phone that shares the app, the only one that changes its code.
  var isHost: Bool { key != nil }

  static func new() -> Place {
    let key = Curve25519.Signing.PrivateKey()
    return Place(zone: key.publicKey.rawRepresentation.map { String(format: "%02x", $0) }.joined(), key: key.rawRepresentation)
  }

  /// The two things that are kept there. These names are what iCloud knows them by.
  enum Piece: String, Codable, CodingKeyRepresentable, Sendable {
    case app, data
    /// How big it can be. That's looked at before anything else is, because everyone who's invited can put things there.
    /// Every phone works through all of the data with each change, so there can't be as much of that.
    var limit: Int { self == .app ? 5_000_000 : 1_000_000 }
  }

  // MARK: The app

  /// What this wheel.ai writes and can read. The phone that shares an app decides on it for everyone: the others have to
  /// write what they read in `Sealed`, or say that they're too old. Anything in `Contents` that a phone doesn't know is lost
  /// when it writes, so a new field there needs a new format too.
  static let format = 1.0
  static let newer = Problem(message: "This app comes from a newer wheel.ai. Update yours to go on together.")

  /// The app as it's kept there. `edition` goes up with each one, so an old one can't be put back. What's signed starts with
  /// the format that's in it, which isn't always the latest one. A later format can add to this, but these four, what's
  /// signed and how big it can be have to stay as they are: that's how an older wheel.ai knows that something newer really
  /// is the app.
  private struct Sealed: Codable { var format = Place.format, edition: Int, parcel: Data, signature: Data }
  private static func words(_ format: Double, _ edition: Int, _ parcel: Data) -> Data { Data("wheel.ai app \(format) \(edition)\n".utf8) + parcel }

  func seal(_ parcel: Parcel, edition: Int) throws -> Data {
    guard let key else { throw Problem(message: "Only the phone that shares an app can change it.") }
    let parcel = try JSONEncoder().encode(parcel)
    guard parcel.count <= Piece.app.limit / 2 else { throw Problem(message: "This app is too big to share through iCloud.") }
    return try JSONEncoder().encode(Sealed(edition: edition, parcel: parcel, signature: Curve25519.Signing.PrivateKey(rawRepresentation: key).signature(for: Self.words(Self.format, edition, parcel))))
  }

  /// Reads an app that was kept there. Throws unless it comes from the phone that shares it, and only says it's newer if it does.
  func open(_ data: Data) throws -> (parcel: Parcel, edition: Int) {
    guard data.count <= Piece.app.limit, let sealed = try? JSONDecoder().decode(Sealed.self, from: data), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: bytes),
          key.isValidSignature(sealed.signature, for: Self.words(sealed.format, sealed.edition, sealed.parcel)) else {
      throw Problem(message: "This app was changed by someone who doesn't share it. Ask whoever does to open it, and try again.")
    }
    if sealed.format > Self.format { throw Self.newer }
    if let format = Format(sealed.parcel), format.format > Double(Parcel.latest) { throw Self.newer }
    return (try Parcel(sealed.parcel), sealed.edition)
  }

  private var bytes: Data {
    let digits = Array(zone)
    return Data(stride(from: 0, to: digits.count - 1, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) })
  }
}

/// Only the format of something that came from elsewhere. That way nothing else in it is looked at before it's known to be
/// something this wheel.ai can read.
nonisolated struct Format: Decodable {
  var format: Double
  init?(_ data: Data) { do { self = try JSONDecoder().decode(Format.self, from: data) } catch { return nil } }
}

/// What's in an app that's shared through iCloud, as it's kept there. Everyone who's invited writes this.
nonisolated struct Contents: Codable, Equatable, Sendable {
  var format = Place.format
  var state: String
  /// A mark of the code it goes with.
  var code: String
  /// The number of the last thing from each phone that's in it, by the phone's own name in the app.
  var heard: [String: Int] = [:]
  /// True if some of it came from a service that somebody's agent isn't allowed to look at.
  var isPrivate = false

  init(state: String, code: String, heard: [String: Int] = [:], isPrivate: Bool = false) { (self.state, self.code, self.heard, self.isPrivate) = (state, code, heard, isPrivate) }

  /// How many phones can be in `heard`. iCloud lets 100 people into one.
  static let names = 1_000

  init(_ data: Data) throws {
    let names = Self.names, limit = Place.Piece.data.limit
    if data.count <= limit, let format = Format(data), format.format > Place.format { throw Place.newer }
    // A phone's name has 8 letters.
    guard data.count <= limit, let contents = try? JSONDecoder().decode(Contents.self, from: data), contents.heard.count <= names, contents.heard.keys.allSatisfy({ $0.utf8.count <= 16 }) else { throw Problem(message: "What's in this app can't be read. The phone that shares it can put that right.") }
    self = contents
  }

  func packed() throws -> Data {
    let data = try JSONEncoder().encode(self)
    guard data.count <= Place.Piece.data.limit else { throw Problem(message: "There's too much in this app to share it through iCloud.") }
    return data
  }
}
