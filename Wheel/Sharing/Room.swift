import CryptoKit
import Foundation

/// An app that several phones have open at once.
///
/// The phone that shares it has the data everyone goes by. A guest works on its own data straight away and sends what
/// it did. The host works that into its own and tells everyone how things are now, and each guest works that into
/// what it has done since. Where two people change the same thing at once, the later one to reach the host counts.
@Observable final class Room {
  /// What a phone keeps between visits, so nothing is lost or done twice when a line breaks.
  nonisolated struct Memory: Codable, Equatable, Sendable {
    /// For a guest: the data the host last had, as far as this phone knows.
    var shared: String?
    /// What it sent on top of that and hasn't heard back about, and the number of the last thing it sent.
    var sent: String?, number = 0
    /// The code that those two go with.
    var code: String?
    /// For a host: the number of the last thing it took from each guest. In iCloud: that of each phone, as last seen there.
    var heard: [String: Int] = [:]
    /// The rest is for apps that are shared through iCloud. The versions this phone last saw there, and how far it has read.
    var tags: [Place.Piece: Stamp]?, token: Data?
    /// For the phone that shares it: a mark of the code that's there. For the others too: how many editions of it there were.
    var told: String?, edition: Int?
    /// What it says there about whether it's private.
    var isPrivate: Bool?
    /// What's there is no good, or for older code than the app it's with. So it has to go there again, whatever's in it.
    var isOff: Bool?
  }

  /// What a room needs from the library.
  struct Desk {
    var memory = Memory()
    var keep: (Memory) -> Void = { _ in }
    /// The app as it is on the host's screen.
    var parcel: () -> Parcel? = { nil }
    /// New code from the host.
    var update: (Parcel) -> Void = { _ in }
    /// The host has stopped sharing.
    var over: () -> Void = {}
    /// Whether some of the data is from a service that the agent isn't allowed to look at. That goes for every phone it reaches.
    var isPrivate: () -> Bool = { false }
    var makePrivate: () -> Void = {}
  }

  let seat: Seat
  /// How many phones have it open, this one included.
  private(set) var here = 1
  /// Why nobody can be found, if it's something the person can do something about.
  private(set) var trouble: String?

  @ObservationIgnored private weak var app: MiniApp?
  @ObservationIgnored private let desk: Desk
  @ObservationIgnored private let copy: Copy
  private var memory: Memory { get { copy.memory } set { copy.memory = newValue } }
  @ObservationIgnored private var work: Task<Void, Never>?

  init(_ seat: Seat, app: MiniApp, desk: Desk, guests: @escaping (Seat) -> AsyncStream<Radio.Event> = Radio.guests,
       host: @escaping (Seat, @escaping @Sendable (String?) -> Void) async throws -> any Line = { try await Radio.host(of: $0, trouble: $1) }) {
    (self.seat, self.app, self.desk, copy) = (seat, app, desk, Copy(desk.memory, keep: desk.keep))
    (app.isShared, app.isGuest) = (true, !seat.isHost)
    app.changed = { [weak self] in self?.changed() }
    work = Task { [weak self] in
      if seat.isHost {
        for await event in guests(seat) {
          switch event {
          case .line(let line): self?.welcome(line)
          case .trouble(let words): self?.trouble = words
          }
        }
      } else {
        while !Task.isCancelled {
          let line = try? await host(seat) { words in Task { @MainActor in self?.trouble = words } }
          if let line {
            // It can turn up just as the app is being closed.
            guard !Task.isCancelled, self != nil else { return line.close() }
            self?.begin(line)
            for await note in line.inbox { self?.hear(note) }
            self?.lost()
          }
          try? await Task.sleep(for: .seconds(self?.pause ?? 1))
        }
      }
    }
  }

  /// `over` lets the guests know that it won't be back.
  func close(over: Bool = false) {
    work?.cancel()
    app?.changed = nil
    app?.isShared = false
    app?.isGuest = false
    let lines = guests.values.map(\.line) + [line].compactMap(\.self)
    (guests, line) = ([:], nil)
    guard over, seat.isHost else { return lines.forEach { $0.close() } }
    for line in lines { line.send(.over) }
    // Long enough for that to arrive.
    Task { try? await Task.sleep(for: .seconds(1)); lines.forEach { $0.close() } }
  }

  /// Tells one version of the code from another.
  nonisolated static func mark(_ code: String) -> String { SHA256.hash(data: Data(code.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined() }

  private func changed() {
    if app?.problem == nil {
      // What came while the app had a problem.
      let notes = late, missed = missed
      (late, self.missed) = ([], nil)
      for (note, id) in notes { hear(note, from: id) }
      if let missed { hear(missed) }
    }
    if seat.isHost { soon() } else { push() }
  }

  // MARK: Host

  private struct Told: Equatable { var state: String, code: String, heard: Int, here: Int, isPrivate: Bool }
  private struct Guest {
    var line: any Line
    /// Its own name in this app. Someone who only wants the app to start with doesn't give one.
    var name: String?
    /// The code it has. Nil until it says, or if it has none.
    var code: String?
    var isReady = false
    var told: Told?
  }
  @ObservationIgnored private var guests: [UUID: Guest] = [:]
  @ObservationIgnored private var telling: Task<Void, Never>?
  @ObservationIgnored private var late: [(Note, UUID)] = []

  private func welcome(_ line: any Line) {
    guard guests.count < 15 else { return line.close() }
    let id = UUID()
    guests[id] = Guest(line: line)
    Task { [weak self] in
      for await note in line.inbox { self?.hear(note, from: id) }
      guard let self, guests.removeValue(forKey: id) != nil else { return }
      count()
    }
  }

  private func count() {
    here = guests.values.count { $0.name != nil } + 1
    tell()
  }

  private func hear(_ note: Note, from id: UUID) {
    guard let app, let guest = guests[id] else { return }
    switch note {
    case .hello(let name, let code):
      // The same phone on a new line. If something was still on its way on the old one, it comes again.
      for (other, old) in guests where other != id && name != nil && old.name == name { guests[other] = nil; old.line.close() }
      guests[id] = Guest(line: guest.line, name: name, code: code, isReady: true)
      count()
    case .did(let number, let code, let base, let state, let isPrivate):
      guard let name = guest.name, number > memory.heard[name] ?? 0 else { return }
      guard app.problem == nil else { late.append((note, id)); return }
      if isPrivate { desk.makePrivate() }
      // What this app can't read or show isn't taken. The guest then hears how things are, and is back to that.
      if code == Self.mark(app.code) { _ = app.merge(state, since: base, winning: true) }
      else if let base = app.data(base), let state = app.data(state) { _ = app.merge(state, since: base, winning: true) }
      memory.heard[name] = number
      soon()
    case .now, .over: break
    }
  }

  /// Several changes in the same moment go out together.
  private func soon() {
    guard telling == nil, !guests.isEmpty else { return }
    telling = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(30))
      self?.telling = nil
      self?.tell()
    }
  }

  private func tell() {
    guard let app, app.problem == nil, let state = app.state else { return }
    let code = Self.mark(app.code), isPrivate = desk.isPrivate()
    for (id, guest) in guests where guest.isReady {
      let now = Told(state: state, code: code, heard: guest.name.flatMap { memory.heard[$0] } ?? 0, here: here, isPrivate: isPrivate)
      guard guest.told != now else { continue }
      guest.line.send(.now(app: guest.code == code ? nil : desk.parcel(), state: state, heard: now.heard, here: here, isPrivate: isPrivate))
      guests[id] = Guest(line: guest.line, name: guest.name, code: code, isReady: true, told: now)
    }
  }

  // MARK: Guest

  @ObservationIgnored private var line: (any Line)?
  @ObservationIgnored private var missed: Note?
  /// How long until it looks for the host again.
  @ObservationIgnored private var pause = 1.0

  private func begin(_ line: any Line) {
    guard let app else { return line.close() }
    (self.line, copy.isFirst, missed) = (line, true, nil)
    line.send(.hello(name: app.me, code: Self.mark(app.code)))
  }
  private func lost() { (line, here) = (nil, 1) }

  private func hear(_ note: Note) {
    if case .over = note { return desk.over() }
    guard case .now(var parcel, let state, let heard, let here, let isPrivate) = note, line != nil, let app else { return }
    self.here = max(1, here)
    if isPrivate { desk.makePrivate() }
    if parcel == nil, case .now(let older, _, _, _, _) = missed { parcel = older }
    missed = nil
    switch copy.hear(state, heard: heard, parcel: parcel?.clean, in: app, update: desk.update) {
    case .later: missed = .now(app: parcel, state: state, heard: heard, here: here, isPrivate: isPrivate)
    case .hidden:
      // Sending what it has would undo that for everyone, so it hangs up.
      (trouble, pause) = ("This phone couldn't show the latest change.", 15)
      line?.close()
      lost()
    case .done:
      pause = 1
      push()
    }
  }

  private func push() {
    guard let line, let app, let did = copy.next(in: app) else { return }
    line.send(.did(number: did.number, code: Self.mark(app.code), base: did.base, state: did.state, isPrivate: desk.isPrivate()))
  }
}
