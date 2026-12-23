import Foundation

/// An app that's shared through iCloud.
///
/// What everyone goes by is in iCloud, so nobody has to have the app open for the others. A phone works on its own copy
/// straight away. It gets what's new there, works that into its copy and puts the result back, which iCloud only takes if
/// nobody else was first. Then it starts over with what they put there. Where two people change the same thing at once,
/// the later one to get there counts.
@Observable final class Board {
  let place: Place
  /// Why it isn't getting through, in words.
  private(set) var trouble: String?
  /// False while something that was done here isn't in iCloud yet.
  private(set) var isCurrent = false
  /// True once there's something there for others to join.
  private(set) var isReady: Bool

  @ObservationIgnored private weak var app: MiniApp?
  @ObservationIgnored private let desk: Room.Desk
  @ObservationIgnored private let cloud: any Cloud
  @ObservationIgnored private let pace: Double
  @ObservationIgnored private let copy: Copy
  private var memory: Room.Memory { get { copy.memory } set { copy.memory = newValue } }
  @ObservationIgnored private var work: Task<Void, Never>?
  /// Something on its way to iCloud. It isn't cut off when the app closes.
  @ObservationIgnored private var putting: Task<Void, any Error>?
  @ObservationIgnored private var isDropped = false

  /// `pace` stretches or shrinks every wait, for tests.
  init(_ place: Place, app: MiniApp, desk: Room.Desk, cloud: any Cloud, pace: Double = 1) {
    (self.place, self.app, self.desk, self.cloud, self.pace) = (place, app, desk, cloud, pace)
    isReady = desk.memory.tags?[.data] != nil
    let dropped = Flag()
    copy = Copy(desk.memory) { if !dropped.isUp { desk.keep($0) } }
    self.dropped = dropped
    (app.isShared, app.isGuest) = (true, !place.isHost)
    app.changed = { [weak self] in self?.wake(soon: true) }
    work = Task { [weak self] in await self?.run() }
  }
  private final class Flag { var isUp = false }
  @ObservationIgnored private let dropped: Flag

  // MARK: Going round

  @ObservationIgnored private var nap: Task<Void, Never>?
  @ObservationIgnored private var isWoken = false
  @ObservationIgnored private var lastMove = Date.now

  /// Looks at once instead of when it's next due. `soon` leaves a moment for more of the same.
  func wake(soon: Bool = false) {
    isCurrent = isCurrent && app?.state == memory.shared
    // While it isn't getting through, trying more often is no help.
    guard !soon || trouble == nil else { return }
    isWoken = true
    nap?.cancel()
  }

  private func rest(_ seconds: Double) async {
    if !isWoken {
      nap = Task { try? await Task.sleep(for: .seconds(seconds)) }
      await nap?.value
      nap = nil
    }
    guard isWoken, !Task.isCancelled else { return }
    // Several changes in the same moment go together.
    isWoken = false
    try? await Task.sleep(for: .seconds(0.4 * pace))
  }

  private func run() async {
    var clashes = 0, missing = 0
    while !Task.isCancelled {
      var pause: Double
      do {
        if try await round() { lastMove = .now }
        guard !Task.isCancelled, app != nil else { return }
        (trouble, clashes, missing) = (nil, 0, 0)
        isCurrent = memory.sent == nil && app?.state == memory.shared
        let quiet = Date.now.timeIntervalSince(lastMove)
        pause = quiet < 60 ? 2.5 : quiet < 300 ? 6 : 15
      } catch CloudTrouble.clash {
        clashes += 1
        // It missed something. Read all of it again.
        if clashes > 3 { memory.token = nil }
        // Everyone who was too late tries again. Not all in the same moment.
        pause = clashes < 4 ? .random(in: 0...0.4) : .random(in: 0.5...min(20, pow(2, Double(clashes - 3))))
      } catch CloudTrouble.gone {
        // Once can be a slip. It isn't asked for lightly, because this is the end of it.
        missing += 1
        if missing > 2 { return desk.over() }
        pause = 2
      } catch CloudTrouble.wait(let words, let seconds) {
        (trouble, pause) = (words, seconds)
      } catch is CancellationError { return } catch {
        (trouble, pause) = (error.localizedDescription, 15)
      }
      isCurrent = isCurrent && trouble == nil
      await rest(pause * pace)
    }
  }

  /// Gets what's new, works it in, and puts back what's new here. True if there was anything either way.
  private func round() async throws -> Bool {
    let news = try await cloud.news(in: place, since: memory.token)
    guard !Task.isCancelled, app != nil else { return false }
    let heard = try hear(news), pieces = try outgoing()
    guard let pieces else { return heard }
    try await put(pieces)
    return true
  }

  // MARK: Getting

  private func hear(_ news: News) throws -> Bool {
    guard let app else { return false }
    var tags = memory.tags ?? [:], told = memory.told, edition = memory.edition ?? 0, parcel: Parcel?
    if news.gone.contains(.app) { tags[.app] = nil; told = nil }
    if let found = news.found[.app], found.tag != tags[.app] {
      let read = try? place.open(found.content)
      // The phone that shares it goes by its own code. If anything else is there, it puts that right.
      if place.isHost { told = read.map { Room.mark($0.parcel.code) }; edition = max(edition, read?.edition ?? 0) }
      else if let read, read.edition > edition, !Source(read.parcel.code).isWeb { (parcel, edition) = (read.parcel, read.edition) }
      tags[.app] = found.tag
    }
    if news.gone.contains(.data) {
      tags[.data] = nil
      // Whatever was on its way isn't there either.
      memory.sent = nil
    }
    var isNew = false
    if let found = news.found[.data], found.tag != tags[.data] {
      let contents = try Contents(found.content), code = Room.mark(app.code)
      var state: String? = contents.state
      if let parcel { guard contents.code == Room.mark(parcel.code) else { throw Self.waiting } }
      else if contents.code != code {
        // Someone who hasn't heard of the new code yet. What this can't read isn't taken.
        guard place.isHost else { throw Self.waiting }
        state = app.data(contents.state)
      }
      isOff = contents.code != code && parcel == nil
      if contents.isPrivate { desk.makePrivate() }
      copy.isFirst = true
      if let state {
        switch copy.hear(state, heard: contents.heard[app.me] ?? 0, parcel: parcel, in: app, update: desk.update) {
        case .later: throw CloudTrouble.wait(nil, 15)
        case .hidden: throw CloudTrouble.wait("This phone couldn't show the latest change.", 15)
        case .done: break
        }
      } else if memory.sent != nil { (memory.shared, memory.sent) = ((contents.heard[app.me] ?? 0) >= memory.number ? memory.sent : memory.shared, nil) }
      memory.heard = contents.heard
      tags[.data] = found.tag
      isNew = true
    } else if parcel != nil {
      // The two always come together, unless somebody has been at them.
      throw Self.waiting
    }
    (memory.tags, memory.told, memory.edition, memory.token) = (tags, told, edition, news.token)
    if tags[.data] != nil { isReady = true }
    return isNew
  }
  /// What's there is for older code than the app it's with, so it has to go there again whatever's in it.
  @ObservationIgnored private var isOff = false
  private static let waiting = CloudTrouble.wait("Waiting for the phone that shares this app.", 15)

  // MARK: Putting

  private struct Outgoing { var pieces: [Place.Piece: Data], told: String?, edition: Int }

  /// What iCloud should have and doesn't. The same goes again if it isn't known whether it arrived.
  private func outgoing() throws -> Outgoing? {
    guard let app, app.problem == nil, let state = app.state else { return nil }
    let code = Room.mark(app.code)
    if memory.code != code {
      guard place.isHost || memory.code == nil else { return nil }
      var next = memory
      (next.shared, next.sent, next.code) = (next.shared.flatMap(app.data), next.sent.flatMap(app.data), code)
      memory = next
    }
    return try outgoing(state, code: code, parcel: place.isHost && memory.told != code ? desk.parcel() : nil)
  }

  private func outgoing(_ state: String, code: String, parcel: Parcel?) throws -> Outgoing? {
    guard memory.sent != nil || state != memory.shared || parcel != nil || isOff || memory.tags?[.data] == nil else { return nil }
    if memory.sent == nil { (memory.sent, memory.number) = (state, memory.number + 1) }
    var heard = memory.heard
    if let me { heard[me] = memory.number }
    var out = Outgoing(pieces: [.data: try Contents(state: memory.sent ?? state, code: code, heard: heard, isPrivate: desk.isPrivate()).packed()], told: memory.told, edition: memory.edition ?? 0)
    if let parcel {
      (out.told, out.edition) = (code, out.edition + 1)
      out.pieces[.app] = try place.seal(parcel, edition: out.edition)
    }
    return out
  }
  @ObservationIgnored private lazy var me = app?.me

  private func put(_ out: Outgoing) async throws {
    let putting = Task {
      let tags = try await cloud.put(out.pieces, over: memory.tags ?? [:], in: place)
      var next = memory
      (next.shared, next.sent, next.told, next.edition) = (next.sent, nil, out.told, out.edition)
      if let me { next.heard[me] = next.number }
      next.tags = (next.tags ?? [:]).merging(tags) { $1 }
      memory = next
      (isReady, isOff) = (true, false)
    }
    self.putting = putting
    defer { if self.putting == putting { self.putting = nil } }
    try await putting.value
  }

  // MARK: The end

  /// Lets go of the app. What was last done in it still goes out, and then `done` is called.
  func close(done: @escaping () -> Void = {}) {
    _ = me
    let app = app, last = app?.problem == nil ? app?.state : nil
    // Anything that needs the app's code has to happen before it's gone.
    let code = app.map { Room.mark($0.code) }, isSame = memory.code == code || (try? outgoing()) != nil
    let parcel = place.isHost && memory.told != code ? desk.parcel() : nil
    release()
    work?.cancel()
    nap?.cancel()
    Task {
      defer { done() }
      _ = try? await putting?.value
      guard !isDropped, isSame, let last, let code, trouble == nil, let out = try? outgoing(last, code: code, parcel: memory.told != code ? parcel : nil) else { return }
      try? await put(out)
    }
  }

  /// Forgets about it at once. Whatever is on its way may still arrive.
  func drop() {
    (isDropped, dropped.isUp) = (true, true)
    release()
    work?.cancel()
    nap?.cancel()
  }

  private func release() {
    if let app { (app.changed, app.isShared, app.isGuest) = (nil, false, false) }
    app = nil
  }
}
