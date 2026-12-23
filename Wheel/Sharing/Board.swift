import UIKit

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
  /// True while something that was done here isn't in iCloud yet.
  private(set) var isBehind = false
  /// True once this phone has what's in iCloud, and the other way round.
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

  /// `pace` stretches or shrinks every wait, for tests.
  init(_ place: Place, app: MiniApp, desk: Room.Desk, cloud: any Cloud, pace: Double = 1) {
    (self.place, self.app, self.desk, self.cloud, self.pace) = (place, app, desk, cloud, pace)
    isReady = desk.memory.tags?[.data] != nil
    let dropped = Flag()
    copy = Copy(desk.memory) { if !dropped.isUp { desk.keep($0) } }
    self.dropped = dropped
    (app.isShared, app.isGuest) = (true, !place.isHost)
    app.changed = { [weak self] in self?.changed() }
    work = Task { [weak self] in await self?.run() }
  }
  private final class Flag { var isUp = false }
  @ObservationIgnored private let dropped: Flag

  /// True if iCloud should have something from this phone that it doesn't, going by what the phone remembers.
  static func isBehind(_ memory: Room.Memory, state: String?, code: String, isHost: Bool, isPrivate: Bool) -> Bool {
    memory.sent != nil || memory.isOff == true || state != nil && state != memory.shared || isHost && memory.told != code || memory.tags?[.data] == nil || isPrivate && memory.isPrivate != true
  }

  // MARK: Going round

  @ObservationIgnored private var nap: Task<Void, Never>?
  @ObservationIgnored private var isWoken = false
  @ObservationIgnored private var lastMove = Date.now
  /// How many times in a row it was woken before it was due.
  @ObservationIgnored private var hurry = 0
  /// How many times in a row something else had to happen first.
  @ObservationIgnored private var waits = 0
  /// Has iOS let it finish if wheel.ai goes away while there's something to send.
  @ObservationIgnored private var hold: Hold?

  /// The app has drawn. A clock in it does that all the time, with nothing new to send.
  private func changed() {
    guard let app, app.state != memory.shared || Room.mark(app.code) != memory.code else { return }
    wake(soon: true)
  }

  /// Looks at once instead of when it's next due. `soon` leaves a moment for more of the same.
  func wake(soon: Bool = false) {
    look()
    // While it isn't getting through, trying more often is no help.
    guard !soon || trouble == nil else { return }
    if isBehind, hold == nil { hold = Hold() }
    isWoken = true
    nap?.cancel()
  }

  private func look() {
    guard let app else { return }
    isBehind = Self.isBehind(memory, state: app.state, code: Room.mark(app.code), isHost: place.isHost, isPrivate: desk.isPrivate())
    isCurrent = isCurrent && !isBehind
  }

  private func rest(_ seconds: Double) async {
    if !isWoken {
      nap = Task { try? await Task.sleep(for: .seconds(seconds)) }
      await nap?.value
      nap = nil
    }
    guard isWoken, !Task.isCancelled else { return hurry = 0 }
    isWoken = false
    hurry += 1
    // Several changes in the same moment go together. An app that changes something all the time has to wait longer.
    if closing == nil { try? await Task.sleep(for: .seconds((hurry < 20 ? 0.4 : 3) * pace)) }
  }

  private func run() async {
    var clashes = 0, missing = 0
    while !Task.isCancelled {
      if let closing { look(); if !isBehind || closing.isOver { return finish() } }
      var pause: Double
      do {
        let moved = try await round()
        if moved { lastMove = .now }
        guard !Task.isCancelled, app != nil else { return }
        (trouble, clashes, missing, waits) = (nil, 0, 0, 0)
        isCurrent = true
        let quiet = Date.now.timeIntervalSince(lastMove)
        pause = quiet < 60 ? 2.5 : quiet < 300 ? 6 : 15
        // Nothing came and nothing went, so there's nothing left that can be done.
        if let closing { pause = 0; closing.isOver = !moved }
      } catch {
        guard !Task.isCancelled else { return }
        switch error {
        case CloudTrouble.clash:
          clashes += 1
          // It missed something. Read all of it again.
          if clashes > 3 { memory.token = nil }
          // Everyone who was too late tries again. Not all in the same moment.
          pause = clashes < 4 ? .random(in: 0...0.4) : .random(in: 0.5...min(20, pow(2, Double(clashes - 3))))
        case CloudTrouble.gone:
          // Once can be a slip. It isn't asked for lightly, because this is the end of it.
          missing += 1
          if missing > 2 { return desk.over() }
          pause = 2
        case CloudTrouble.away(let words, let seconds): (trouble, pause) = (words + " What you do here goes through later.", seconds)
        // It gets the same again each time, so it asks less often.
        case CloudTrouble.wait(let words, let seconds): waits += 1; (trouble, pause) = (words, seconds < 15 ? seconds : max(seconds, min(45, seconds * Double(waits))))
        // Something iOS cut short.
        case is CancellationError: pause = 2
        default: (trouble, pause) = (error.localizedDescription, 15)
        }
        if pause >= 5 { closing?.isOver = true }
        isCurrent = false
      }
      look()
      if !isBehind || trouble != nil { hold?.end(); hold = nil }
      if closing?.isOver != true { await rest(pause * pace) }
    }
  }

  /// Gets what's new, works it in, and puts back what's new here. True if there was anything either way.
  private func round() async throws -> Bool {
    let news = try await cloud.news(in: place, since: memory.token)
    guard !Task.isCancelled, app != nil else { return false }
    let heard = try hear(news)
    guard let out = try outgoing() else { return heard }
    try await put(out)
    return true
  }

  // MARK: Getting

  private func hear(_ news: News) throws -> Bool {
    guard let app else { return false }
    var tags = memory.tags ?? [:], told = memory.told, edition = memory.edition ?? 0, parcel: Parcel?
    if news.gone.contains(.app) { tags[.app] = nil; told = nil }
    if let found = news.found[.app], found.tag != tags[.app] {
      var read: (parcel: Parcel, edition: Int)?
      // If it's newer, the phone that shares it is an old one too, and mustn't put its own over that.
      do { read = try place.open(found.content) } catch { if error as? Problem == Place.newer { throw error } }
      if place.isHost { told = read.map { Room.mark($0.parcel.code) } }
      if let read, read.edition > edition, !Source(read.parcel.code).isWeb { (parcel, edition) = read }
      // The phone that shares it goes by its own code. If anything else is there, it puts that right. Only not if it's newer
      // and signed: then this is an old phone, and the app has moved to a new one with everything else that was on it.
      if place.isHost, let new = parcel { parcel = nil; if new.code != app.code { desk.update(new) } }
      tags[.app] = found.tag
    }
    if news.gone.contains(.data) {
      tags[.data] = nil
      // Whatever was on its way isn't there either.
      memory.sent = nil
    }
    var isNew = false
    if let found = news.found[.data], found.tag != tags[.data] {
      try hear(found, parcel: parcel, in: app)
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

  /// Works in the data that's there. Anyone who was invited could have put anything there, so whatever the phone that
  /// shares the app can't read or show, it puts its own over. The others wait for that.
  private func hear(_ found: News.Found, parcel: Parcel?, in app: MiniApp) throws {
    // It's the same one as before.
    if found.tag == unfit { throw Self.hidden }
    if let slow, slow.tag == found.tag, slow.at > .now - 21 { throw CloudTrouble.wait(Self.words, 5) }
    var contents: Contents?
    do { contents = try Contents(found.content) } catch { guard place.isHost else { throw error } }
    let code = Room.mark(app.code), heard = contents?.heard[app.me] ?? 0, falls = app.falls
    var state = contents?.state
    if let parcel { guard contents?.code == Room.mark(parcel.code) else { throw Self.waiting } }
    else if let theirs = contents, theirs.code != code {
      // Someone who hasn't heard of the new code yet.
      guard place.isHost else { throw Self.waiting }
      // Whether theirs fits can't be told by code that doesn't work here either.
      guard app.problem == nil else { throw CloudTrouble.wait(nil, 15) }
      state = app.data(theirs.state)
    }
    if contents?.isPrivate == true { desk.makePrivate() }
    copy.isFirst = true
    if let new = state {
      switch copy.hear(new, heard: heard, parcel: parcel, in: app, update: desk.update) {
      case .later: throw CloudTrouble.wait(nil, 15)
      case .hidden: state = nil
      case .done: break
      }
    }
    if state == nil, contents != nil {
      // It took too long. That can be the phone, so it gets a second try. The app needs a moment before that.
      if app.falls != falls, slow?.tag != found.tag { slow = (found.tag, .now); throw CloudTrouble.wait(Self.words, 25) }
      guard place.isHost else { unfit = found.tag; throw Self.hidden }
      if !hasTold { app.tell("Someone's change didn't fit", "This app couldn't show it. Everyone is back to how it is on this phone.") }
      hasTold = true
    }
    memory.isOff = state == nil || parcel == nil && contents?.code != code ? true : nil
    if state == nil, memory.sent != nil { (memory.shared, memory.sent) = (heard >= memory.number ? memory.sent : memory.shared, nil) }
    if let contents { memory.heard = contents.heard }
    memory.isPrivate = contents?.isPrivate
  }
  /// Data that took too long to show, and data that can't be shown.
  @ObservationIgnored private var slow: (tag: Stamp, at: Date)?
  @ObservationIgnored private var unfit: Stamp?
  @ObservationIgnored private var hasTold = false
  private static let words = "This phone couldn't show the latest change.", hidden = CloudTrouble.wait(words, 15)
  private static let waiting = CloudTrouble.wait("Waiting for the phone that shares this app.", 15)

  // MARK: Putting

  private struct Outgoing { var pieces: [Place.Piece: Data], told: String?, isPrivate: Bool }

  /// What iCloud should have and doesn't. The same goes again if it isn't known whether it arrived.
  private func outgoing() throws -> Outgoing? {
    guard let app, app.problem == nil, let state = app.state else { return nil }
    let code = Room.mark(app.code), isPrivate = desk.isPrivate()
    if memory.code != code {
      guard place.isHost || memory.code == nil else { return nil }
      var next = memory
      (next.shared, next.sent, next.code) = (next.shared.flatMap(app.data), next.sent.flatMap(app.data), code)
      memory = next
    }
    guard Self.isBehind(memory, state: state, code: code, isHost: place.isHost, isPrivate: isPrivate) else { return nil }
    // Nobody has that many phones in one, so somebody made those names up.
    let others = memory.heard.count < Contents.names ? memory.heard : [:]
    let pack = { (state: String, number: Int) in try Contents(state: state, code: code, heard: others.merging([app.me: number]) { $1 }, isPrivate: isPrivate).packed() }
    var new = (state: memory.sent ?? state, number: memory.sent == nil ? memory.number + 1 : memory.number), data = try? pack(new.state, new.number)
    // There's too much in what's on its way. By now there may be less.
    if data == nil, memory.sent != nil { new = (state, memory.number + 1) }
    let content = try data ?? pack(new.state, new.number)
    var out = Outgoing(pieces: [.data: content], told: memory.told, isPrivate: isPrivate)
    if place.isHost, memory.told != code {
      guard let parcel = desk.parcel() else { return nil }
      let edition = (memory.edition ?? 0) + 1
      out.told = code
      out.pieces[.app] = try place.seal(parcel, edition: edition)
      // It may get there without this phone ever hearing so. Then the next one can't have the same number.
      memory.edition = edition
    }
    (memory.sent, memory.number) = new
    return out
  }

  private func put(_ out: Outgoing) async throws {
    let me = app?.me, tags = try await cloud.put(out.pieces, over: memory.tags ?? [:], in: place)
    var next = memory
    (next.shared, next.sent, next.told, next.isPrivate, next.isOff) = (next.sent, nil, out.told, out.isPrivate, nil)
    if let me { next.heard[me] = next.number }
    next.tags = (next.tags ?? [:]).merging(tags) { $1 }
    memory = next
    isReady = true
  }

  // MARK: The end

  /// An app that isn't on screen any more, and stays around until what was last done in it is in iCloud.
  private final class Closing {
    let app: MiniApp?, done: () -> Void
    /// True once there's no point in trying any longer. The rest goes when wheel.ai is next in front.
    var isOver = false
    init(_ app: MiniApp?, _ done: @escaping () -> Void) { (self.app, self.done) = (app, done) }
  }
  @ObservationIgnored private var closing: Closing?

  /// Lets go of the app once what was last done in it has gone out, or can't. Then `done` is called.
  func close(done: @escaping () -> Void = {}) {
    closing = Closing(app, done)
    app?.changed = nil
    if hold == nil { hold = Hold() }
    isWoken = true
    nap?.cancel()
    Task { [weak self] in try? await Task.sleep(for: .seconds(30)); self?.closing?.isOver = true }
  }

  private func finish() {
    let done = closing?.done
    release()
    done?()
  }

  /// Forgets about it at once. Whatever is on its way may still arrive.
  func drop() {
    dropped.isUp = true
    release()
    work?.cancel()
    nap?.cancel()
  }

  private func release() {
    if let app { (app.changed, app.isShared, app.isGuest) = (nil, false, false) }
    (app, closing) = (nil, nil)
    hold?.end()
    hold = nil
  }
}

/// Asks iOS for time to finish something after wheel.ai goes away.
private final class Hold {
  private var id = UIBackgroundTaskIdentifier.invalid
  init() { id = UIApplication.shared.beginBackgroundTask { [weak self] in self?.end() } }
  func end() { if id != .invalid { UIApplication.shared.endBackgroundTask(id); id = .invalid } }
}
