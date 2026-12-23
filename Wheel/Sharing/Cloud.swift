import CloudKit
import UIKit

/// What an app that's shared through iCloud needs from it.
nonisolated protocol Cloud: Sendable {
  /// Throws if this phone can't use iCloud at all, in words for the person.
  func check() async throws
  /// Makes a place that only the people who get invited can see.
  func make(_ place: Place, title: String, picture: Data?) async throws
  /// What changed there since `token`, or everything if that's nil.
  func news(in place: Place, since token: Data?) async throws -> News
  /// Puts all of these there or none, each over the version `tags` has for it. Throws `clash` if there's another by now.
  func put(_ pieces: [Place.Piece: Data], over tags: [Place.Piece: Stamp], in place: Place) async throws -> [Place.Piece: Stamp]
  /// Says yes to an invitation.
  func accept(_ welcome: Welcome) async throws
  /// The phone that shares it takes it all down. Anyone else only leaves. It's no trouble if that has already happened.
  func leave(_ place: Place) async throws
  func people(in place: Place) async throws -> [Person]
  func remove(_ person: Person, from place: Place) async throws
}

/// One version of a piece. The rest of it is only for iCloud.
nonisolated struct Stamp: Codable, Hashable, Sendable {
  var version: String, fields = Data()
  static func == (a: Stamp, b: Stamp) -> Bool { a.version == b.version }
  func hash(into hasher: inout Hasher) { hasher.combine(version) }
}

nonisolated struct News: Sendable {
  struct Found: Sendable { var content: Data, tag: Stamp }
  var found: [Place.Piece: Found] = [:], gone: Set<Place.Piece> = [], token: Data?
}

nonisolated struct Person: Identifiable, Hashable, Sendable {
  var id: String
  /// Nil if iCloud doesn't say.
  var name: String?
  var isMe = false, isHost = false
  /// They haven't said yes yet.
  var isInvited = false
}

/// An invitation to an app that's shared through iCloud.
nonisolated struct Welcome: Identifiable, Sendable {
  var place: Place, title: String
  /// Who shares it, as far as iCloud says.
  var from: String?
  var picture: Data?
  /// What iCloud wants to have back when it's accepted.
  var metadata: CKShare.Metadata?
  var id: String { place.zone }
}

nonisolated enum CloudTrouble: Error {
  /// Somebody else was first.
  case clash
  /// It isn't there any more, or not for this person.
  case gone
  /// It can't be done now. The words are for the person, if there's anything to say.
  case wait(String?, Double)
}

extension CloudTrouble: LocalizedError {
  nonisolated var errorDescription: String? {
    switch self {
    case .clash: "Someone changed it at the same moment. Try again."
    case .gone: "This isn't shared any more."
    case .wait(let words, _): words ?? "iCloud isn't answering. Try again in a moment."
    }
  }
}

/// The real one. An app is one zone in the private database of whoever shares it, with one share for all of that zone.
nonisolated struct ICloud: Cloud {
  static let container = CKContainer(identifier: "iCloud.com.tobygodat.wheel")
  /// Both pieces are records of this one type, with everything in one file each. iCloud encrypts files, and never lets go
  /// of a type or a field once it's in use, so anything new goes inside the file.
  private static let type = "Piece", content = "content"

  /// Only people who were invited, and all of them can change things.
  static var options: CKAllowedSharingOptions { .init(allowedParticipantPermissionOptions: .readWrite, allowedParticipantAccessOptions: .specifiedRecipientsOnly) }

  private func zone(_ place: Place) -> CKRecordZone.ID { .init(zoneName: place.zone, ownerName: place.owner ?? CKCurrentUserDefaultName) }
  private func database(_ place: Place) -> CKDatabase { place.owner == nil ? Self.container.privateCloudDatabase : Self.container.sharedCloudDatabase }

  /// Does something with the right database, and puts what goes wrong in our words. `missing` is what it means if something
  /// isn't there, or isn't for this person.
  private func with<T: Sendable>(_ place: Place, missing: CloudTrouble? = nil, _ work: @Sendable (CKDatabase) async throws -> T) async throws -> T {
    do {
      let setup = CKOperation.Configuration()
      (setup.qualityOfService, setup.timeoutIntervalForRequest, setup.timeoutIntervalForResource) = (.userInitiated, 20, 120)
      return try await database(place).configuredWith(configuration: setup) { try await work($0) }
    } catch {
      if let missing, let code = (error as? CKError)?.code, code == .unknownItem || code == .permissionFailure { throw missing }
      throw Self.plain(error)
    }
  }

  func check() async throws {
    let words: String? = switch try? await Self.container.accountStatus() {
    case .available: nil
    case .noAccount: "Sign in to iCloud in Settings first."
    case .restricted: "iCloud isn't allowed on this phone."
    default: "iCloud isn't answering. Try again in a moment."
    }
    if let words { throw CloudTrouble.wait(words, 15) }
  }

  func make(_ place: Place, title: String, picture: Data?) async throws {
    try await with(place) { database in
      _ = try await database.save(CKRecordZone(zoneID: zone(place)))
      let share = CKShare(recordZoneID: zone(place))
      share[CKShare.SystemFieldKey.title] = title
      share[CKShare.SystemFieldKey.thumbnailImageData] = picture
      share[CKShare.SystemFieldKey.shareType] = "com.tobygodat.wheel.app"
      share.publicPermission = .none
      _ = try await database.save(share)
    }
  }

  /// The invitation itself, for the system's own screens.
  func share(_ place: Place) async throws -> CKShare {
    try await with(place, missing: .gone) { database in
      guard let share = try await database.record(for: .init(recordName: CKRecordNameZoneWideShare, zoneID: zone(place))) as? CKShare else { throw CloudTrouble.gone }
      return share
    }
  }

  func news(in place: Place, since token: Data?) async throws -> News {
    let start = token.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0) }
    do {
      return try await with(place, missing: .gone) { database in
        var news = News(), since = start, isMore = true
        while isMore {
          let part = try await database.recordZoneChanges(inZoneWith: zone(place), since: since)
          for (id, result) in part.modificationResultsByID {
            guard let piece = Place.Piece(rawValue: id.recordName) else { continue }
            let record = try result.get().record
            news.found[piece] = .init(content: try Self.read(record), tag: Self.tag(record))
            news.gone.remove(piece)
          }
          for deleted in part.deletions { if let piece = Place.Piece(rawValue: deleted.recordID.recordName) { news.found[piece] = nil; news.gone.insert(piece) } }
          (since, isMore) = (part.changeToken, part.moreComing)
        }
        if start == nil { news.gone = Set([.app, .data]).subtracting(news.found.keys) }
        news.token = try since.map { try NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
        return news
      }
    } catch let error as CKError where error.code == .changeTokenExpired && start != nil { return try await self.news(in: place, since: nil) }
  }

  func put(_ pieces: [Place.Piece: Data], over tags: [Place.Piece: Stamp], in place: Place) async throws -> [Place.Piece: Stamp] {
    // iOS lets this finish if wheel.ai goes away now.
    let hold = await Hold()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder); Task { await hold.end() } }
    var records: [CKRecord] = []
    for (piece, data) in pieces {
      let file = folder.appending(path: piece.rawValue), old = try tags[piece].map { try Self.record($0) }, record = old ?? CKRecord(recordType: Self.type, recordID: .init(recordName: piece.rawValue, zoneID: zone(place)))
      try data.write(to: file, options: .completeFileProtectionUntilFirstUserAuthentication)
      record[Self.content] = CKAsset(fileURL: file)
      records.append(record)
    }
    let all = records
    return try await with(place) { database in
      let results = try await database.modifyRecords(saving: all, deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: true).saveResults
      // If one is refused, the others only say that something else went wrong.
      let errors = results.values.compactMap { if case .failure(let error) = $0 { error } else { nil } }
      if let error = errors.first(where: { ($0 as? CKError)?.code != .batchRequestFailed }) ?? errors.first { throw error }
      return try results.reduce(into: [:]) { tags, one in if let piece = Place.Piece(rawValue: one.key.recordName) { tags[piece] = Self.tag(try one.value.get()) } }
    }
  }

  func accept(_ welcome: Welcome) async throws {
    guard let metadata = welcome.metadata, metadata.participantRole != .owner, metadata.participantStatus != .accepted else { return }
    do { _ = try await Self.container.accept(metadata) } catch { throw Self.plain(error) }
  }

  func leave(_ place: Place) async throws {
    do {
      try await with(place, missing: .gone) { database in
        if place.isHost { _ = try await database.deleteRecordZone(withID: zone(place)) }
        else if place.owner != nil { _ = try await database.deleteRecord(withID: .init(recordName: CKRecordNameZoneWideShare, zoneID: zone(place))) }
      }
    } catch CloudTrouble.gone {}
  }

  func people(in place: Place) async throws -> [Person] {
    let share = try await share(place), me = share.currentUserParticipant
    return share.participants.filter { $0.acceptanceStatus != .removed }.map { one in
      Person(id: one.participantID, name: Self.name(one.userIdentity), isMe: one == me, isHost: one.role == .owner, isInvited: one.acceptanceStatus == .pending)
    }
  }

  func remove(_ person: Person, from place: Place) async throws {
    let share = try await share(place)
    guard let one = share.participants.first(where: { $0.participantID == person.id && $0.role != .owner }) else { return }
    share.removeParticipant(one)
    try await with(place) { _ = try await $0.save(share) }
  }

  static func name(_ identity: CKUserIdentity) -> String? {
    let name = identity.nameComponents.map { PersonNameComponentsFormatter.localizedString(from: $0, style: .default) } ?? ""
    return name.isEmpty ? identity.lookupInfo?.emailAddress ?? identity.lookupInfo?.phoneNumber : name
  }

  /// An invitation someone tapped. Nil if it's for something else.
  static func welcome(_ metadata: CKShare.Metadata) -> Welcome? {
    let zone = metadata.share.recordID.zoneID
    guard metadata.containerIdentifier == container.containerIdentifier, zone.zoneName.wholeMatch(of: /[0-9a-f]{64}/) != nil else { return nil }
    let title = (metadata.share[CKShare.SystemFieldKey.title] as? String ?? "").split(whereSeparator: \.isNewline).joined(separator: " ").prefix(60)
    return Welcome(place: Place(zone: zone.zoneName, owner: zone.ownerName == CKCurrentUserDefaultName ? nil : zone.ownerName), title: String(title), from: name(metadata.ownerIdentity),
                   picture: metadata.share[CKShare.SystemFieldKey.thumbnailImageData] as? Data, metadata: metadata)
  }

  // MARK: Records

  private static func read(_ record: CKRecord) throws -> Data {
    guard let file = (record[content] as? CKAsset)?.fileURL else { throw CloudTrouble.wait(nil, 5) }
    // Anyone who was invited could have put it there.
    let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    guard size <= Parcel.limit else { throw Problem(message: "What's in this app is too big for this phone.") }
    return try Data(contentsOf: file)
  }

  private static func tag(_ record: CKRecord) -> Stamp {
    let coder = NSKeyedArchiver(requiringSecureCoding: true)
    record.encodeSystemFields(with: coder)
    return Stamp(version: record.recordChangeTag ?? "", fields: coder.encodedData)
  }

  private static func record(_ tag: Stamp) throws -> CKRecord {
    guard let record = CKRecord(coder: try NSKeyedUnarchiver(forReadingFrom: tag.fields)) else { throw CloudTrouble.clash }
    return record
  }

  private static func plain(_ error: any Error) -> any Error {
    guard let error = error as? CKError else { return error }
    let later = error.retryAfterSeconds
    switch error.code {
    case .partialFailure:
      let parts = (error.partialErrorsByItemID ?? [:]).values
      return parts.first { ($0 as? CKError)?.code != .batchRequestFailed }.map(plain) ?? CloudTrouble.wait(nil, 5)
    case .operationCancelled: return CancellationError()
    case .changeTokenExpired: return error
    case .serverRecordChanged, .unknownItem: return CloudTrouble.clash
    case .zoneNotFound, .userDeletedZone: return CloudTrouble.gone
    case .networkUnavailable, .networkFailure: return CloudTrouble.wait("There's no connection. What you do here goes through later.", later ?? 5)
    case .notAuthenticated, .accountTemporarilyUnavailable: return CloudTrouble.wait("Sign in to iCloud in Settings first.", 15)
    case .managedAccountRestricted: return CloudTrouble.wait("iCloud isn't allowed on this phone.", 60)
    case .permissionFailure: return CloudTrouble.wait("You can't change this one. Ask whoever shares it.", 30)
    case .participantMayNeedVerification: return CloudTrouble.wait("This invitation went to another address than the one you use for iCloud.", 30)
    case .quotaExceeded: return CloudTrouble.wait("The iCloud storage of whoever shares this is full.", 60)
    case .tooManyParticipants: return CloudTrouble.wait("There are too many people in this one already.", 60)
    default: return CloudTrouble.wait("iCloud isn't answering. What you do here goes through later.", later ?? 10)
    }
  }
}

/// Asks iOS for time to finish something after wheel.ai goes away.
private final class Hold {
  private var id = UIBackgroundTaskIdentifier.invalid
  init() { id = UIApplication.shared.beginBackgroundTask { [weak self] in self?.end() } }
  func end() { if id != .invalid { UIApplication.shared.endBackgroundTask(id); id = .invalid } }
}
