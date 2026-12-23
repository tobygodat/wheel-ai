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

  /// True on the phone that shares the app, the only one that changes its code.
  var isHost: Bool { key != nil }

  static func new() -> Place {
    let key = Curve25519.Signing.PrivateKey()
    return Place(zone: key.publicKey.rawRepresentation.map { String(format: "%02x", $0) }.joined(), key: key.rawRepresentation)
  }

  /// The two things that are kept there. These names are what iCloud knows them by.
  enum Piece: String, Codable, CodingKeyRepresentable, Sendable { case app, data }

  // MARK: The app

  /// The app as it's kept there. `edition` goes up with each one, so an old one can't be put back.
  private struct Sealed: Codable { var edition: Int, parcel: Data, signature: Data }
  private static func words(_ edition: Int, _ parcel: Data) -> Data { Data("wheel.ai app \(edition)\n".utf8) + parcel }

  func seal(_ parcel: Parcel, edition: Int) throws -> Data {
    guard let key else { throw Problem(message: "Only the phone that shares an app can change it.") }
    let parcel = try JSONEncoder().encode(parcel)
    return try JSONEncoder().encode(Sealed(edition: edition, parcel: parcel, signature: Curve25519.Signing.PrivateKey(rawRepresentation: key).signature(for: Self.words(edition, parcel))))
  }

  /// Reads an app that was kept there. Throws unless it comes from the phone that shares it.
  func open(_ data: Data) throws -> (parcel: Parcel, edition: Int) {
    guard let sealed = try? JSONDecoder().decode(Sealed.self, from: data), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: bytes),
          key.isValidSignature(sealed.signature, for: Self.words(sealed.edition, sealed.parcel)) else {
      throw Problem(message: "This app was changed by someone who doesn't share it. Ask whoever does to open it, and try again.")
    }
    return (try Parcel(sealed.parcel), sealed.edition)
  }

  private var bytes: Data {
    let digits = Array(zone)
    return Data(stride(from: 0, to: digits.count - 1, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) })
  }
}

/// What's in an app that's shared through iCloud, as it's kept there. Everyone who's invited writes this.
nonisolated struct Contents: Codable, Equatable, Sendable {
  var format = 1
  var state: String
  /// A mark of the code it goes with.
  var code: String
  /// The number of the last thing from each phone that's in it, by the phone's own name in the app.
  var heard: [String: Int] = [:]
  /// True if some of it came from a service that somebody's agent isn't allowed to look at.
  var isPrivate = false

  static let limit = 20_000_000

  init(state: String, code: String, heard: [String: Int] = [:], isPrivate: Bool = false) { (self.state, self.code, self.heard, self.isPrivate) = (state, code, heard, isPrivate) }

  init(_ data: Data) throws {
    let read = JSONDecoder(), format = (try? read.decode(JSON.self, from: data))?["format"]?.number
    if let format, format > 1 { throw Problem(message: "Someone here has a newer wheel.ai. Update yours to go on together.") }
    guard data.count <= Self.limit, let contents = try? read.decode(Contents.self, from: data) else { throw Problem(message: "What's in this app can't be read.") }
    self = contents
  }

  func packed() throws -> Data {
    let data = try JSONEncoder().encode(self)
    guard data.count <= Self.limit else { throw Problem(message: "There's too much in this app to share it through iCloud.") }
    return data
  }
}
