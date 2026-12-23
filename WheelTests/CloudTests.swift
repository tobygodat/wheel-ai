import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import Wheel

/// Stands in for iCloud. It keeps what it's given, takes a new version only over the one that's there, and can be slow,
/// lose its answers, and do things long after someone has given up on them.
private nonisolated final class Sky: Cloud {
  struct Zone { var pieces: [Place.Piece: (data: Data, version: Int)] = [:], log: [(Place.Piece, Int)] = [], count = 0 }
  struct Weather {
    var isOff = false, late = 0.0, lost = 0.0, wait = 0.0
    /// The connection goes as soon as something has got there, and before anyone hears that it did.
    var isCut = false
    /// iOS stops every request.
    var isStopped = false
    /// Somebody else is signed in on this phone now.
    var isOther = false
    /// Something is in the way that there are no words for.
    var isOdd = false
    /// Things can be read, and nothing can be put there.
    var isFull = false
    /// How many more times somebody else is first.
    var clashes = 0
  }
  struct World { var zones: [String: Zone] = [:], weather = Weather(), puts = 0, looks = 0, accepted = 0, left: [String] = [] }
  let world = Mutex(World())
  var weather: Weather { get { world.withLock { $0.weather } } set { world.withLock { $0.weather = newValue } } }

  private func travel() async throws {
    let weather = weather
    if weather.wait > 0 { try await Task.sleep(for: .seconds(.random(in: 0...weather.wait))) }
    if self.weather.isOff { throw CloudTrouble.away("off", 5) }
    if self.weather.isOdd { throw CloudTrouble.wait(nil, 5) }
    if self.weather.isStopped { throw CancellationError() }
    if self.weather.isOther { throw CloudTrouble.wait("somebody else", 5) }
  }

  func account() async throws -> String { if weather.isOff { throw CloudTrouble.away("off", 5) }; return "someone" }
  func make(_ place: Place, title: String, picture: Data?) async throws { try await travel(); world.withLock { $0.zones[place.zone] = Zone() } }

  func news(in place: Place, since token: Data?) async throws -> News {
    world.withLock { $0.looks += 1 }
    try await travel()
    return try world.withLock { world in
      guard let zone = world.zones[place.zone] else { throw CloudTrouble.gone }
      let since = token.flatMap { Int(String(decoding: $0, as: UTF8.self)) } ?? 0
      var news = News(token: Data(String(zone.count).utf8))
      for piece in Set(zone.log.filter { $0.1 > since }.map(\.0)) {
        if let there = zone.pieces[piece] { news.found[piece] = .init(content: there.data, tag: Stamp(version: String(there.version))) } else { news.gone.insert(piece) }
      }
      if token == nil { news.gone = Set([.app, .data]).subtracting(news.found.keys) }
      return news
    }
  }

  func put(_ pieces: [Place.Piece: Data], over tags: [Place.Piece: Stamp], in place: Place) async throws -> [Place.Piece: Stamp] {
    let weather = weather
    if weather.isFull { throw CloudTrouble.wait("full", 60) }
    if weather.clashes > 0 { self.weather.clashes -= 1; throw CloudTrouble.clash }
    if Double.random(in: 0..<1) < weather.late {
      // It gets there, only much later than anyone waits for.
      Task.detached { try? await Task.sleep(for: .milliseconds(.random(in: 20...250))); _ = try? self.take(pieces, over: tags, in: place) }
      throw CloudTrouble.wait("late", 0.1)
    }
    try await travel()
    let taken = try take(pieces, over: tags, in: place)
    if weather.isCut { self.weather = .init(isOff: true); throw CloudTrouble.wait("cut", 0.1) }
    if Double.random(in: 0..<1) < weather.lost { throw CloudTrouble.wait("lost", 0.1) }
    return taken
  }

  @discardableResult func take(_ pieces: [Place.Piece: Data], over tags: [Place.Piece: Stamp], in place: Place) throws -> [Place.Piece: Stamp] {
    try world.withLock { world in
      guard var zone = world.zones[place.zone] else { throw CloudTrouble.gone }
      guard pieces.keys.allSatisfy({ zone.pieces[$0]?.version == tags[$0].flatMap { Int($0.version) } }) else { throw CloudTrouble.clash }
      for (piece, data) in pieces { zone.count += 1; zone.pieces[piece] = (data, zone.count); zone.log.append((piece, zone.count)) }
      world.zones[place.zone] = zone
      world.puts += 1
      return pieces.keys.reduce(into: [:]) { $0[$1] = Stamp(version: String(zone.pieces[$1]!.version)) }
    }
  }
  /// What anyone who was invited could do with an app of their own.
  func force(_ piece: Place.Piece, _ data: Data?, in place: Place) {
    world.withLock { world in
      world.zones[place.zone]!.count += 1
      let count = world.zones[place.zone]!.count
      world.zones[place.zone]!.pieces[piece] = data.map { ($0, count) }
      world.zones[place.zone]!.log.append((piece, count))
    }
  }
  func contents(_ place: Place) -> Contents? { world.withLock { $0.zones[place.zone]?.pieces[.data]?.data }.flatMap { try? Contents($0) } }
  func parcel(_ place: Place) -> Parcel? { world.withLock { $0.zones[place.zone]?.pieces[.app]?.data }.flatMap { try? place.open($0).parcel } }
  var puts: Int { world.withLock { $0.puts } }

  func accept(_ welcome: Welcome) async throws { try await travel(); world.withLock { $0.accepted += 1 } }
  func leave(_ place: Place) async throws {
    try await travel()
    world.withLock { if place.isHost { $0.zones[place.zone] = nil }; $0.left.append(place.zone) }
  }
  func people(in place: Place) async throws -> [Person] { [] }
  func remove(_ person: Person, from place: Place) async throws {}
}

private let list = """
  const one = () => me() + String(Math.random()).slice(2);
  app({ name: "List", icon: { symbol: "plus" }, state: { items: [], count: 0, votes: {}, title: "" }, view: (s) => Screen("List",
    Text(s.items.map((i) => i.name + (i.done ? "!" : "")).join(",")), Text(String(s.count)), Text(Object.values(s.votes).join("")),
    Button("Add", () => { s.items.push({ id: uid(), name: "i" + one(), done: false }); }), Button("First", () => { s.items.unshift({ id: uid(), name: "f" + one(), done: false }); }),
    Button("Tick", () => { const i = s.items[Math.floor(Math.random() * s.items.length)]; if (i) i.done = !i.done; }),
    Button("Drop", () => { s.items.splice(Math.floor(Math.random() * s.items.length), 1); }), Button("Turn", () => { s.items.reverse(); }),
    Button("Count", () => { s.count++; }), Button("Vote", () => { s.votes[me()] = "y"; }), Button("Name", () => { s.title = one(); }),
    ...s.items.map((i) => { if (typeof i.name !== "string") throw new Error("bad item"); return Row(i.name, { id: i.id }); })) })
  """

private nonisolated let bill = """
  app({ name: "Bill", icon: { symbol: "plus" }, state: { people: ["Ann", "Ben"], items: [] }, view: (s) => Screen("Bill",
    Button("Soup for Ben", () => { s.items.push({ id: uid(), what: "soup", who: "Ben" }); }),
    Button("Drop Ben", () => { s.people = s.people.filter((p) => p !== "Ben"); s.items = s.items.filter((i) => i.who !== "Ben"); }),
    ...s.items.map((i) => { if (!s.people.includes(i.who)) throw new Error("who?"); return Text(i.what + i.who); })) })
  """
private let old = "app({ name: \"A\", icon: { symbol: \"plus\" }, state: { n: 1 }, view: (s) => Screen(\"A\", Text(s.n), Button(\"Add\", () => { s.n++; })) })"
private let new = "app({ name: \"A\", icon: { symbol: \"plus\" }, state: { all: [] }, migrate: (s) => { if (s.n) { s.all = Array(s.n).fill(0); delete s.n; } return s; }, view: (s) => Screen(\"A\", Text(s.all.length), Button(\"Add\", () => { s.all.push(me()); })) })"

private extension MiniApp {
  func press(_ name: String) { if let button = tree?.first({ $0.kind == "Button" && $0.string("text") == name }) { send(button, "tap", animated: false) } }
  var contents: JSON { (try? JSONDecoder().decode(JSON.self, from: Data((state ?? "").utf8))) ?? .null }
  var names: [String] { (contents["items"]?.array ?? []).compactMap { $0["name"]?.string } }
}

/// One person's phone, with the app open on it.
@MainActor private final class Phone {
  let me: String, place: Place, sky: Sky
  private(set) var app: MiniApp!, board: Board!
  var memory: Room.Memory, saved: String?, isPrivate = false, isOver = false, updates: [String] = []
  private var code: String, closing: Board?, pace: Double

  init(_ me: String, _ place: Place, _ sky: Sky, code: String = list, state: String? = nil, memory: Room.Memory = .init(), pace: Double = 0.02) {
    self.pace = pace
    (self.me, self.place, self.sky, self.code, saved, self.memory) = (me, place, sky, code, state, memory)
    open()
  }

  func open() {
    // As the library does it. What was still on its way is in the memory.
    closing?.drop(); closing = nil
    app = MiniApp(code: code, state: saved, tint: .blue, me: me, save: { [weak self] state, _ in if let state { self?.saved = state } })
    board = Board(place, app: app, desk: .init(memory: memory, keep: { [weak self] in self?.memory = $0 }, parcel: { [weak self] in self.map { Parcel(name: "List", symbol: "plus", color: "blue", code: $0.app.code) } },
      update: { [weak self] in self?.updates.append($0.code); self?.change($0.code) }, over: { [weak self] in self?.isOver = true },
      isPrivate: { [weak self] in self?.isPrivate == true }, makePrivate: { [weak self] in self?.isPrivate = true }), cloud: sky, pace: pace)
  }
  func change(_ code: String) { self.code = code; app.replace(code: code, now: true) }
  func close() { isClosed = false; board.close { [weak self] in self?.isClosed = true }; closing = board; app.close() }
  private(set) var isClosed = false
  /// As if iOS had ended wheel.ai there and then.
  func kill() { board.drop(); app.close() }
}

@MainActor private func gathering(_ names: [String], code: String = list, sky: Sky = Sky()) async throws -> (Sky, Phone, [Phone]) {
  let place = Place.new()
  try await sky.make(place, title: "", picture: nil)
  let host = Phone("host", place, sky, code: code)
  try await until { host.board.isReady }
  var guests: [Phone] = []
  for name in names { guests.append(try await join(name, place, sky)) }
  return (sky, host, guests)
}

@MainActor private func join(_ name: String, _ place: Place, _ sky: Sky) async throws -> Phone {
  var theirs = place
  (theirs.key, theirs.owner) = (nil, "_someone")
  let news = try await sky.news(in: theirs, since: nil), (parcel, edition) = try theirs.open(news.found[.app]!.content), contents = try Contents(news.found[.data]!.content)
  return Phone(name, theirs, sky, code: parcel.code, state: contents.state, memory: .init(shared: contents.state, code: Room.mark(parcel.code), heard: contents.heard, tags: news.found.mapValues(\.tag), token: news.token, edition: edition))
}

struct CloudTests {
  @Test func whatOnePersonDoesTheOthersGet() async throws {
    let (sky, host, guests) = try await gathering(["a", "b"]), a = guests[0], b = guests[1]
    a.app.press("Add"); a.app.press("Vote"); b.app.press("First"); b.app.press("Vote"); host.app.press("Count"); host.app.press("Vote")
    // It doesn't wait for anyone on the phone it was done on.
    #expect(a.app.names.count == 1)
    try await until { host.app.names.count == 2 && host.app.state == a.app.state && a.app.state == b.app.state && [host, a, b].allSatisfy { $0.board.isCurrent } }
    #expect(host.app.contents["count"]?.number == 1 && ["a", "b", "host"].allSatisfy { host.app.contents["votes"]?[$0]?.string == "y" })
    #expect(sky.contents(host.place)?.state == host.app.state)

    // Nothing goes back and forth once everyone has the same.
    try await Task.sleep(for: .milliseconds(300))
    let puts = sky.puts
    try await Task.sleep(for: .milliseconds(300))
    #expect(sky.puts == puts)
    [host, a, b].forEach { $0.close() }
  }

  /// Nobody else has to have it open.
  @Test func whatWasDoneIsThereForWhoeverComesLater() async throws {
    let (_, host, guests) = try await gathering(["a", "b"]), a = guests[0], b = guests[1]
    host.close(); b.close()
    a.app.press("Add"); a.app.press("Count")
    // Closing it at once doesn't lose that.
    a.close()
    try await Task.sleep(for: .milliseconds(200))
    b.open()
    try await until { b.app.names.count == 1 && b.app.contents["count"]?.number == 1 }
    b.app.press("Count"); b.close()
    try await Task.sleep(for: .milliseconds(200))
    host.open(); a.open()
    try await until { host.app.contents["count"]?.number == 2 && a.app.state == host.app.state }
    #expect(host.app.names.count == 1)
    host.close(); a.close()
  }

  /// Everyone does things at once, while iCloud is slow, loses its answers and does some of it long after, and phones are
  /// closed, ended and cut off. In the end all of them have the same, and everything was done exactly once.
  @Test(arguments: 0..<8) func everyoneEndsUpWithTheSame(round: Int) async throws {
    let (sky, host, guests) = try await gathering(["a", "b", "c"]), all = [host] + guests
    sky.weather = .init(late: 0.12, lost: 0.12, wait: 0.03)
    var made: Set<String> = [], dropped: Set<String> = []
    for step in 0..<70 {
      let one = all.randomElement()!, what = ["Add", "First", "Tick", "Drop", "Turn", "Vote", "Name"].randomElement()!, before = Set(one.app.names)
      one.app.press(what)
      if what == "Add" || what == "First" { made.formUnion(one.app.names) }
      if what == "Drop" { dropped.formUnion(before.subtracting(one.app.names)) }
      if step % 11 == 10 { let other = all.randomElement()!; if step % 2 == 0 { other.close() } else { other.kill() }; other.open() }
      if step == 25 { sky.weather.isOff = true }
      if step == 35 { sky.weather.isOff = false }
      if step % 2 == 0 { try await Task.sleep(for: .milliseconds(Int.random(in: 0...25))) }
    }
    sky.weather = .init()
    try await until(within: 15) { all.allSatisfy { $0.app.state == host.app.state && $0.board.isCurrent } && sky.contents(host.place)?.state == host.app.state }
    #expect(host.app.names.count == made.subtracting(dropped).count && Set(host.app.names) == made.subtracting(dropped), "round \(round)")
    #expect(all.allSatisfy { $0.app.problem == nil && $0.app.question == nil && !$0.isOver })
    all.forEach { $0.close() }
  }

  /// A number is the one thing that shows if something was done twice.
  @Test(arguments: 0..<6) func nothingIsCountedTwice(round: Int) async throws {
    let (sky, host, guests) = try await gathering(["a"]), a = guests[0]
    sky.weather = .init(late: 0.25, lost: 0.25, wait: 0.02)
    var count = 0
    for step in 0..<40 {
      a.app.press("Count"); count += 1
      if step % 3 == 0 { host.app.press("Add") }
      if step % 9 == 8 { a.kill(); a.open() }
      if step % 13 == 12 { a.close(); a.open() }
      try await Task.sleep(for: .milliseconds(Int.random(in: 0...30)))
    }
    sky.weather = .init()
    try await until(within: 15) { a.app.state == host.app.state && a.board.isCurrent && host.board.isCurrent }
    #expect(host.app.contents["count"]?.number == Double(count) && host.app.names.count == 14, "round \(round)")
    a.close(); host.close()
  }

  /// It got there, but the phone never heard so. By the time it's back, somebody has undone it.
  @Test func whatArrivedIsNotDoneAgain() async throws {
    let (sky, host, guests) = try await gathering(["a"]), a = guests[0]
    try await until { a.board.isCurrent && host.board.isCurrent }
    sky.weather.isCut = true
    a.app.press("Add")
    try await until { sky.weather.isOff }
    #expect(a.memory.sent != nil)
    a.kill()
    sky.weather = .init()
    try await until { host.app.names.count == 1 && host.board.isCurrent }
    host.app.press("Drop")
    try await until { host.board.isCurrent }
    a.open()
    try await until { a.board.isCurrent && a.app.state == host.app.state }
    #expect(a.app.names.isEmpty && host.app.names.isEmpty)
    a.close(); host.close()
  }

  @Test func newCodeComesWithTheDataInItsNewShape() async throws {
    let (sky, host, guests) = try await gathering(["a", "b"], code: old), a = guests[0], b = guests[1]
    a.app.press("Add")
    try await until { host.app.contents["n"]?.number == 2 && b.app.contents["n"]?.number == 2 }
    // One is away while the code changes, and goes on with the old one.
    b.close()
    sky.weather.isOff = true
    a.app.press("Add")
    host.change(new)
    host.app.press("Add")
    #expect(host.app.contents["all"]?.array?.count == 3)
    sky.weather.isOff = false
    try await until { a.app.code == new && a.app.state == host.app.state && host.board.isCurrent && a.board.isCurrent }
    #expect(host.app.contents["all"]?.array?.count == 4)
    #expect(sky.parcel(host.place)?.code == new && sky.contents(host.place)?.code == Room.mark(new))
    b.open()
    try await until { b.app.code == new && b.app.state == host.app.state }
    [host, a, b].forEach { $0.close() }
  }

  /// Someone's change in the old shape gets there first, and the phone that shares the app comes with the new one.
  @Test func aChangeToTheOldCodeIsTakenAlong() async throws {
    let (sky, host, guests) = try await gathering(["a"], code: old), a = guests[0]
    host.close()
    a.app.press("Add"); a.app.press("Add")
    try await until { sky.contents(a.place)?.state.contains("3") == true && a.board.isCurrent }
    // The new code was made before wheel.ai heard of that.
    sky.weather.isOff = true
    host.open(); host.change(new)
    sky.weather.isOff = false
    try await until { a.app.code == new && a.app.state == host.app.state && host.app.contents["all"]?.array?.count == 3 }
    a.close(); host.close()
  }

  // MARK: Who may do what

  /// Whoever is invited can write to the place. That doesn't let them hand the others an app of their own.
  @Test func onlyTheOwnersCodeIsRun() async throws {
    let (sky, host, guests) = try await gathering(["a"]), a = guests[0], theirs = "app({ name: \"Bad\", icon: { symbol: \"plus\" }, view: () => Screen(\"Bad\") })"
    var parcel = Parcel(name: "List", symbol: "plus", color: "blue", code: theirs)
    let others = Place.new(), before = sky.world.withLock { $0.zones[host.place.zone]!.pieces[.app]!.data }
    host.close()
    try await Task.sleep(for: .milliseconds(100))

    // Signed by someone else, not signed at all, and with a good signature on something else.
    let real = try JSONDecoder().decode(JSON.self, from: before)
    let plain = try JSONEncoder().encode(parcel)
    let taken = try JSONEncoder().encode(JSON.object(["edition": .number(9), "parcel": .string(plain.base64EncodedString()), "signature": real["signature"]!]))
    for fake in [try others.seal(parcel, edition: 9), plain, taken, Data("{}".utf8), Data()] {
      sky.force(.app, fake, in: host.place)
      sky.force(.data, try Contents(state: #"{"items":[],"count":7}"#, code: Room.mark(theirs)).packed(), in: host.place)
      try await Task.sleep(for: .milliseconds(120))
      #expect(a.app.code == list && a.updates.isEmpty)
      await #expect(throws: (any Error).self) { _ = try await join("late", host.place, sky) }
    }
    #expect(a.board.trouble != nil && a.app.contents["count"]?.number == 0)

    // The phone that shares it puts its own back, and then it goes on.
    host.open()
    try await until { sky.parcel(host.place)?.code == list && sky.contents(host.place)?.code == Room.mark(list) }
    a.app.press("Add")
    try await until { host.app.names.count == 1 && a.app.state == host.app.state }

    // An app from before is not taken for a new one either.
    parcel.code = list
    host.change(list.replacing("Button(\"Turn\"", with: "Button(\"Turn round\""))
    try await until { a.app.code != list && a.board.isCurrent }
    host.close()
    sky.force(.app, before, in: host.place)
    sky.force(.data, try Contents(state: #"{"items":[],"count":7,"votes":{},"title":""}"#, code: Room.mark(list)).packed(), in: host.place)
    try await Task.sleep(for: .milliseconds(150))
    #expect(a.app.code != list && a.updates.count == 1)
    a.close()
    #expect(throws: (any Error).self) { try a.place.seal(parcel, edition: 1) }
  }

  /// Nobody takes it, and the phone that shares the app puts its own over it.
  @Test func nonsenseIsNotTaken() async throws {
    let (sky, host, guests) = try await gathering(["a"]), a = guests[0]
    a.app.press("Add")
    try await until { host.app.names.count == 1 && a.board.isCurrent && host.board.isCurrent }
    let mark = Room.mark(list)
    let bad = [Data("nonsense".utf8), Data(), try Contents(state: "][", code: mark).packed(), try Contents(state: #"{"items":[{"id":"x","name":7}],"count":0,"votes":{},"title":""}"#, code: mark).packed(),
               try Contents(state: "[]", code: "another").packed(), Data(#"{"format":2,"state":"{}","code":"","heard":{},"isPrivate":false}"#.utf8), Data(repeating: 32, count: Place.Piece.data.limit + 1), try Contents(state: #"{"items":[],"count":0,"votes":{},"title":"h"}"#, code: mark, heard: .init(uniqueKeysWithValues: (0..<2_000).map { (String($0), 1) })).packed(), Data(String(repeating: "[", count: 200_000).utf8)]
    for (n, bad) in bad.enumerated() {
      try await until { host.app.state == a.app.state && sky.contents(host.place)?.state == a.app.state && a.board.isCurrent && host.board.isCurrent }
      let good = host.app.state
      // Whether it's there to see it or not.
      if n % 2 == 1 {
        host.close()
        try await until { host.isClosed }
      }
      sky.force(.data, bad, in: host.place)
      try await Task.sleep(for: .milliseconds(60))
      if n % 2 == 1 {
        #expect(a.app.state == good && a.board.trouble != nil && !a.board.isCurrent, "\(n)")
        host.open()
      }
      try await until { sky.contents(host.place)?.state == good && a.board.isCurrent && host.board.isCurrent }
      #expect(host.app.problem == nil && a.app.problem == nil && host.app.state == good && a.app.state == good, "\(n)")
      a.app.press("Vote")
    }

    // The same for the app, whoever takes it away.
    for bad in [nil, Data(), Data("x".utf8)] {
      sky.force(.app, bad, in: host.place)
      if bad == nil { sky.force(.data, nil, in: host.place) }
      try await until { sky.contents(host.place)?.state == host.app.state && sky.parcel(host.place)?.code == list && a.board.isCurrent && host.board.isCurrent }
    }
    a.app.press("Count")
    try await until { host.app.contents["count"]?.number == 1 }
    #expect(a.updates.isEmpty)
    a.close(); host.close()
  }

  /// What a later wheel.ai would write, put together by hand. The phones that are out by then go by this, so it can't change.
  @Test func somethingNewerSaysSo() async throws {
    let (sky, host, guests) = try await gathering(["a"]), a = guests[0]
    try await until { a.board.isCurrent && host.board.isCurrent }
    let parcel = try JSONEncoder().encode(Parcel(name: "List", symbol: "plus", color: "blue", code: list + "\n// newer")), key = try Curve25519.Signing.PrivateKey(rawRepresentation: #require(host.place.key))
    let newer = { (key: Curve25519.Signing.PrivateKey) in
      try JSONSerialization.data(withJSONObject: ["format": 2, "edition": 9, "parcel": parcel.base64EncodedString(), "signature": key.signature(for: Data("wheel.ai app 2.0 9\n".utf8) + parcel).base64EncodedString(), "more": [Int]()])
    }
    // Anyone who's invited can say that something is newer. Without the signature it's junk like any other.
    sky.force(.app, try newer(.init()), in: host.place)
    try await until { sky.parcel(host.place)?.code == list && a.board.isCurrent && host.board.isCurrent }

    // The phone that shares it can be the old one: it has the same key as the new one, after a backup was put on both.
    let app = try newer(key), data = Data(#"{"format":2,"state":"{\"new\":1}","code":"x","heard":{},"isPrivate":false}"#.utf8)
    let isThere = { sky.world.withLock { $0.zones[host.place.zone]?.pieces[.app]?.data == app && $0.zones[host.place.zone]?.pieces[.data]?.data == data } }
    sky.force(.app, app, in: host.place)
    sky.force(.data, data, in: host.place)
    try await until { a.board.trouble == Place.newer.message && host.board.trouble == Place.newer.message }
    [a, host].forEach { $0.app.press("Count") }
    try await Task.sleep(for: .milliseconds(500))
    #expect(isThere())
    host.close()
    try await until { host.isClosed }
    host.open()
    try await until { host.board.trouble == Place.newer.message }
    try await Task.sleep(for: .milliseconds(300))
    #expect(isThere() && a.app.code == list && host.app.code == list && host.app.contents["count"]?.number == 1)
    a.close(); host.close()
  }

  /// Here only the app is newer, and not how it's kept.
  @Test func aNewerAppSaysSoToo() async throws {
    let (sky, host, guests) = try await gathering(["a"]), a = guests[0]
    try await until { a.board.isCurrent }
    host.close()
    try await until { host.isClosed }
    var parcel = Parcel(name: "List", symbol: "plus", color: "blue", code: list + "\n// newer")
    parcel.format = Parcel.latest + 1
    sky.force(.app, try host.place.seal(parcel, edition: 10), in: host.place)
    sky.force(.data, try Contents(state: "{}", code: Room.mark(parcel.code)).packed(), in: host.place)
    try await until { a.board.trouble != nil }
    #expect(a.board.trouble == Place.newer.message && a.app.code == list)
    a.close()
  }

  /// Someone drops a person from the bill while someone else puts soup on it for them. Each is fine alone, but not both. What
  /// everyone has counts, and not what one phone does later.
  @Test(arguments: [true, false]) func aChangeThatDoesNotFitGivesWay(isHost: Bool) async throws {
    let (sky, host, guests) = try await gathering(["a", "b"], code: bill), late = isHost ? host : guests[0]
    try await until { ([host] + guests).allSatisfy { $0.board.isCurrent } }
    sky.weather.isOff = true
    late.app.press("Drop Ben")
    #expect(late.app.contents["people"]?.array?.count == 1)
    sky.force(.data, try Contents(state: #"{"people":["Ann","Ben"],"items":[{"id":"x","what":"soup","who":"Ben"}]}"#, code: Room.mark(bill)).packed(), in: host.place)
    sky.weather.isOff = false
    try await until { ([host] + guests).allSatisfy { $0.board.isCurrent && $0.app.contents["items"]?.array?.count == 1 && $0.app.contents["people"]?.array?.count == 2 } }
    #expect(late.app.question?.title == "What you did didn't fit" && guests[1].app.question == nil && late.app.problem == nil)
    late.app.press("Soup for Ben")
    try await until { guests[1].app.contents["items"]?.array?.count == 2 }
    ([host] + guests).forEach { $0.close() }
  }

  /// The others go on with the code from before. None of that may be lost when it works again.
  @Test(arguments: [bill + "\n)(", bill.replacing("view:", with: "migrate: () => { throw new Error(\"no\"); }, view:")]) func brokenCodeCostsNobodyAnything(broken: String) async throws {
    let (sky, host, guests) = try await gathering(["a", "b"], code: bill), a = guests[0], b = guests[1]
    try await until { [host, a, b].allSatisfy { $0.board.isCurrent } }
    host.change(broken)
    #expect(host.app.problem != nil)
    a.app.press("Soup for Ben")
    try await until { b.app.contents["items"]?.array?.count == 1 && b.board.isCurrent && !host.board.isCurrent }
    try await Task.sleep(for: .milliseconds(100))
    host.change(bill + "\n// better")
    try await until { [host, a, b].allSatisfy { $0.board.isCurrent && $0.app.code.hasSuffix("better") } }
    #expect([host, a, b].allSatisfy { $0.app.contents["items"]?.array?.count == 1 } && sky.contents(host.place)?.state == host.app.state)
    [host, a, b].forEach { $0.close() }
  }

  /// It has seen that something is wrong, but quits before it can do something about it.
  @Test func itStillPutsThingsRightAfterItQuit() async throws {
    let (sky, host, _) = try await gathering([])
    host.app.press("Add")
    try await until { host.board.isCurrent }
    sky.weather.isFull = true
    sky.force(.data, Data("nonsense".utf8), in: host.place)
    try await until { host.board.trouble == "full" }
    host.kill()
    #expect(Board.isBehind(host.memory, state: host.app.state, code: Room.mark(list), isHost: true, isPrivate: false))
    sky.weather.isFull = false
    host.open()
    try await until { sky.contents(host.place)?.state == host.app.state && host.board.isCurrent }
    host.close()
  }

  @Test func tooMuchCanBeTakenOutAgain() async throws {
    let full = "app({ name: \"F\", icon: { symbol: \"plus\" }, state: { all: [] }, view: (s) => Screen(\"F\", Button(\"Fill\", () => { s.all.push(\"x\".repeat(600000)); }), Button(\"Empty\", () => { s.all.pop(); })) })"
    let (sky, host, guests) = try await gathering(["a"], code: full), a = guests[0]
    try await until { a.board.isCurrent && host.board.isCurrent }
    a.app.press("Fill"); a.app.press("Fill")
    try await until { a.board.trouble?.hasPrefix("There's too much") == true }
    a.app.press("Empty")
    a.board.wake()
    try await until { a.board.trouble == nil && a.board.isCurrent && host.app.state == a.app.state && sky.contents(host.place)?.state == a.app.state }
    #expect(host.app.contents["all"]?.array?.count == 1)
    a.close(); host.close()
  }

  /// Looking at how big it is comes first. This would take many seconds and a few gigabytes otherwise.
  @Test func somethingHugeTakesNoTime() {
    let start = ContinuousClock.now, huge = Data(("{\"state\":[" + String(repeating: "[1,2],", count: 5_000_000) + "0]}").utf8)
    let made = ContinuousClock.now - start, place = Place.new()
    #expect(throws: (any Error).self) { try Contents(huge) }
    #expect(throws: (any Error).self) { try place.open(huge) }
    #expect(ContinuousClock.now - start - made < .seconds(0.2))
  }

  /// New code got there, and the phone it came from quit before it heard so. Its next one is still newer than that.
  @Test func newCodeIsAlwaysNewer() async throws {
    let (sky, host, guests) = try await gathering(["a"]), a = guests[0]
    try await until { a.board.isCurrent && host.board.isCurrent }
    sky.weather.isCut = true
    host.change(list + "\n// two")
    try await until { sky.weather.isOff }
    host.kill()
    sky.weather = .init()
    try await until { a.app.code.hasSuffix("two") && a.board.isCurrent }
    sky.force(.app, Data("nonsense".utf8), in: host.place)
    host.change(list + "\n// three")
    host.open()
    try await until { a.app.code.hasSuffix("three") && a.board.isCurrent && host.board.isCurrent }
    a.close(); host.close()
  }

  /// Everything on a phone moves to a new one, with the key. If the old one is opened once more, it follows the new one.
  @Test func anOldPhoneFollowsTheNewOne() async throws {
    let (sky, old, guests) = try await gathering(["a"]), a = guests[0]
    old.app.press("Add")
    try await until { a.board.isCurrent && old.board.isCurrent && a.app.names.count == 1 }
    old.kill()
    let new = Phone("host", old.place, sky, state: old.saved, memory: old.memory)
    new.change(list + "\n// new")
    try await until { a.app.code.hasSuffix("new") && new.board.isCurrent }
    new.app.press("Add")
    try await until { a.app.names.count == 2 && new.board.isCurrent }
    new.close()
    old.open()
    try await until { old.app.code.hasSuffix("new") && old.board.isCurrent && old.app.state == a.app.state }
    #expect(sky.parcel(old.place)?.code.hasSuffix("new") == true && old.app.names.count == 2)
    // It can go on from there.
    old.change(list + "\n// newer")
    try await until { a.app.code.hasSuffix("newer") && a.board.isCurrent && old.board.isCurrent }
    a.close(); old.close()
  }

  /// Someone fills up the list of phones, so there's no room for the next one.
  @Test func madeUpPhonesMakeRoom() async throws {
    let (sky, host, guests) = try await gathering(["a"]), a = guests[0]
    try await until { a.board.isCurrent && host.board.isCurrent }
    let names = Dictionary(uniqueKeysWithValues: (0..<Contents.names).map { ("x\($0)", 1) })
    sky.force(.data, try Contents(state: try #require(host.app.state), code: Room.mark(list), heard: names).packed(), in: host.place)
    try await Task.sleep(for: .milliseconds(100))
    host.app.press("Count")
    try await until { a.app.contents["count"]?.number == 1 && host.board.isCurrent && a.board.isCurrent }
    #expect(sky.contents(host.place)?.heard["host"] != nil)
    a.close(); host.close()
  }

  // MARK: Going away

  @Test func aClosedAppDoesNothingByItself() async throws {
    let app = MiniApp(code: "app({ name: \"C\", icon: { symbol: \"clock\" }, state: { n: 0 }, appear: (s) => { every(0.02, () => { s.n++; }); }, view: (s) => Screen(\"C\", Text(String(s.n))) })", state: nil, tint: .blue)
    try await until { (app.contents["n"]?.number ?? 0) > 1 }
    app.close()
    app.replace(code: app.code + "\n", now: true)
    let now = app.state
    try await Task.sleep(for: .milliseconds(200))
    #expect(app.state == now)
  }

  /// What it was closed with goes out even if the code has changed since.
  @Test func aClosingAppTakesNewCode() async throws {
    let (sky, host, guests) = try await gathering(["a"]), a = guests[0]
    try await until { a.board.isCurrent && host.board.isCurrent }
    sky.weather.isOff = true
    a.app.press("Name")
    let title = a.app.contents["title"]?.string ?? "?"
    a.close()
    try await until { a.isClosed }
    sky.weather.isOff = false
    host.change(list + "\n// two")
    try await until { sky.parcel(host.place)?.code.hasSuffix("two") == true && host.board.isCurrent }
    a.open(); a.close()
    try await until { a.isClosed }
    #expect(sky.contents(host.place)?.state.contains(title) == true && a.updates.count == 1 && a.saved?.contains(title) == true)
    try await until { host.app.contents["title"]?.string == title }
    host.close()
  }

  /// Someone else was first just as it closes, so once isn't enough.
  @Test func closingGoesOnUntilItIsThere() async throws {
    let (sky, host, guests) = try await gathering(["a"]), a = guests[0]
    try await until { a.board.isCurrent && host.board.isCurrent }
    host.close()
    try await until { host.isClosed }
    for n in 1...5 {
      a.app.press("Add")
      sky.force(.data, try Contents(state: #"{"items":[],"count":\#(n),"votes":{},"title":"x"}"#, code: Room.mark(list)).packed(), in: host.place)
      sky.weather.clashes = n - 1
      a.close()
      try await until { a.isClosed }
      #expect(sky.contents(host.place)?.state.contains("\"count\":\(n)") == true && sky.contents(host.place)?.state.contains(a.app.names.last ?? "?") == true)
      a.open()
      try await until { a.board.isCurrent }
    }
    // With no connection it gives up at once, and keeps it.
    sky.weather.isOff = true
    a.app.press("Name")
    a.close()
    try await until { a.isClosed }
    let title = a.app.contents["title"]?.string ?? "?"
    #expect(sky.contents(host.place)?.state.contains(title) == false)
    sky.weather.isOff = false
    a.open()
    try await until { sky.contents(host.place)?.state.contains(title) == true }
    a.kill()
  }

  /// A clock on the screen draws all the time, and has nothing to send.
  @Test func anAppThatOnlyDrawsDoesNotAskMore() async throws {
    let sky = Sky(), place = Place.new()
    try await sky.make(place, title: "", picture: nil)
    let clock = "app({ name: \"C\", icon: { symbol: \"clock\" }, state: { n: 0 }, ui: { t: 0 }, appear: (s, ui) => { every(0.05, () => { ui.t++; }); }, view: (s, ui) => Screen(\"C\", Text(String(ui.t))) })"
    let host = Phone("host", place, sky, code: clock, pace: 1)
    try await until { host.board.isCurrent }
    let looks = sky.world.withLock { $0.looks }
    try await Task.sleep(for: .seconds(1.5))
    #expect(sky.world.withLock { $0.looks } <= looks + 1)
    host.kill()
  }

  @Test func whatIsPrivateIsPrivateOnEveryPhone() async throws {
    let (sky, host, guests) = try await gathering(["a", "b"]), a = guests[0], b = guests[1]
    a.isPrivate = true
    a.app.press("Add")
    try await until { host.isPrivate && b.isPrivate && sky.contents(host.place)?.isPrivate == true }
    [host, a, b].forEach { $0.close() }
  }

  /// Nobody has to change anything for that.
  @Test func whatTurnsPrivateLaterIsMarkedToo() async throws {
    let (sky, host, guests) = try await gathering(["a"]), a = guests[0]
    try await until { a.board.isCurrent && host.board.isCurrent }
    #expect(sky.contents(host.place)?.isPrivate == false)
    host.isPrivate = true
    try await until { a.isPrivate && sky.contents(host.place)?.isPrivate == true && a.board.isCurrent && host.board.isCurrent }
    let puts = sky.puts
    try await Task.sleep(for: .milliseconds(200))
    #expect(sky.puts == puts)
    a.close(); host.close()
  }

  @Test func everyoneHearsWhenItIsOver() async throws {
    let (sky, host, guests) = try await gathering(["a"]), a = guests[0]
    host.board.drop()
    try await sky.leave(host.place)
    try await until { a.isOver }
    #expect(!host.isOver && a.app.problem == nil)
    a.close()
  }

  @Test func theWordsForTroubleGoAwayWithIt() async throws {
    let (sky, host, _) = try await gathering([])
    try await until { host.board.isCurrent }
    sky.weather.isOff = true
    host.app.press("Count")
    #expect(!host.board.isCurrent)
    try await until { host.board.trouble?.hasPrefix("off ") == true }
    sky.weather.isOff = false
    host.board.wake()
    try await until { host.board.trouble == nil && host.board.isCurrent }

    // Without words it doesn't say that everything is up to date either.
    sky.weather.isOdd = true
    try await until { !host.board.isCurrent }
    #expect(host.board.trouble == nil && !host.board.isBehind)
    sky.weather.isOdd = false
    try await until { host.board.isCurrent }

    // It goes on after iOS has stopped a request.
    sky.weather.isStopped = true
    host.app.press("Count")
    try await Task.sleep(for: .milliseconds(100))
    #expect(!host.board.isCurrent && host.board.trouble == nil)
    sky.weather.isStopped = false
    try await until { host.board.isCurrent }

    // With somebody else signed in it can't be found. That's not the end of it.
    sky.weather.isOther = true
    host.app.press("Count")
    try await until { host.board.trouble == "somebody else" }
    try await Task.sleep(for: .milliseconds(300))
    #expect(!host.isOver)
    sky.weather.isOther = false
    try await until { host.board.isCurrent && sky.contents(host.place)?.state == host.app.state }
    host.close()
  }

  // MARK: Libraries

  private func library(_ sky: Sky) -> Library { Library(root: URL.temporaryDirectory.appending(path: "Apps \(UUID().uuidString)"), cloud: sky) }
  private func welcome(_ place: Place) -> Welcome { Welcome(place: Place(zone: place.zone, owner: "_someone"), title: "List", from: nil, picture: nil, metadata: nil) }

  /// Two whole libraries.
  @Test func anInvitationLeadsToTheAppAndWhatIsInIt() async throws {
    let sky = Sky(), mine = library(sky), theirs = library(sky)
    try mine.add(.init(code: list, note: "", checked: await Checker.check(code: list, state: nil)), to: "a", request: "a list")
    let host = try #require(mine.open("a"))
    host.press("Add")
    try await mine.publish("a")
    let place = try #require(mine["a"]?.place)
    #expect(place.isHost && mine["a"]?.isGuest == false && host.isShared && !host.isGuest && mine["a"]?.seat == nil)
    // It can't be shared nearby at the same time.
    mine.share("a")
    #expect(mine["a"]?.seat == nil)
    try await until { mine.boards["a"]?.isReady == true }

    let id = try await theirs.join(welcome(place)), guest = try #require(theirs.open(id))
    #expect(theirs[id]?.name == "List" && theirs[id]?.isGuest == true && theirs[id]?.place?.key == nil && theirs[id]?.allowed == [] && guest.isGuest && guest.names == host.names)
    // The same invitation again leads to the app that's already here, and so does one's own.
    // They may have been let out and in again in between, so iCloud has to hear a yes for that one too.
    let accepted = sky.world.withLock { $0.accepted }
    #expect(try await theirs.join(welcome(place)) == id && sky.world.withLock { $0.accepted } == accepted + 1)
    #expect(try await mine.join(welcome(place)) == "a" && sky.world.withLock { $0.accepted } == accepted + 1)

    // New code starts without permissions.
    var asked = try #require(theirs[id])
    (asked.allowed, asked.reminding) = (["example.com"], true)
    theirs.save(asked)
    let next = list.replacing("Button(\"Turn\"", with: "Button(\"Turn round\"")
    try mine.add(.init(code: next, note: "", checked: await Checker.check(code: next, state: host.state)), to: "a", request: "say it better")
    try await until(within: 12) { guest.code == next }
    #expect(theirs[id]?.allowed == [] && theirs[id]?.reminding == nil && theirs[id]?.versions.count == 2)

    // It's all still there after wheel.ai was quit.
    guest.press("Count")
    try await until(within: 12) { host.contents["count"]?.number == 1 && theirs.boards[id]?.isCurrent == true }
    theirs.close(id); mine.close("a")
    #expect(mine.boards.isEmpty && theirs.boards.isEmpty)

    // What was done without a connection goes out once wheel.ai is in front again, with the app closed.
    let away = try #require(theirs.open(id))
    try await until(within: 12) { theirs.boards[id]?.isCurrent == true }
    sky.weather.isOff = true
    away.press("Count")
    theirs.close(id)
    try await Task.sleep(for: .milliseconds(100))
    theirs.wake()
    try await Task.sleep(for: .milliseconds(200))
    sky.weather.isOff = false
    #expect(sky.contents(place)?.state.contains("\"count\":1") == true)
    // The code has changed since, and that comes along.
    let third = list + "\n// three"
    try mine.add(.init(code: third, note: "", checked: await Checker.check(code: third, state: nil)), to: "a", request: "more")
    mine.wake()
    try await until(within: 12) { sky.parcel(place)?.code == third }
    theirs.wake()
    try await until(within: 12) { sky.contents(place)?.state.contains("\"count\":2") == true }
    #expect(theirs.boards.isEmpty && theirs[id]?.versions.count == 3 && sky.contents(place)?.code == Room.mark(third))

    // Someone who leaves keeps what they have. The others go on.
    let again = try #require(theirs.open(id))
    #expect(again.isShared && again.contents["count"]?.number == 2 && again.code == third)
    try await theirs.stop(id)
    #expect(theirs[id]?.place == nil && theirs[id]?.isGuest == false && !again.isShared && again.names.count == 1 && theirs.boards.isEmpty)
    #expect(sky.world.withLock { $0.left == [place.zone] && $0.zones[place.zone] != nil })

    // That it's over reaches iCloud before it says so here.
    let last = try #require(mine.open("a"))
    sky.weather.isOff = true
    await #expect(throws: (any Error).self) { try await mine.stop("a") }
    #expect(mine["a"]?.place != nil && last.isShared && mine.boards["a"] != nil)
    sky.weather = .init(isOther: true)
    await #expect(throws: (any Error).self) { try await mine.stop("a") }
    #expect(mine["a"]?.place != nil && sky.world.withLock { $0.zones[place.zone] != nil })
    sky.weather = .init()
    try await mine.stop("a")
    #expect(mine["a"]?.place == nil && !last.isShared && sky.world.withLock { $0.zones.isEmpty })
    mine.close("a"); theirs.close(id)
  }

  /// What a deleted app leaves in iCloud goes too, even if that has to wait.
  @Test func aDeletedAppIsTakenDownLater() async throws {
    let sky = Sky(), root = URL.temporaryDirectory.appending(path: "Apps \(UUID().uuidString)"), mine = Library(root: root, cloud: sky)
    try mine.add(.init(code: list, note: "", checked: await Checker.check(code: list, state: nil)), to: "a", request: "a list")
    _ = mine.open("a")
    // There's nothing to take down if it never got there.
    sky.weather.isOff = true
    await #expect(throws: (any Error).self) { try await mine.publish("a") }
    #expect(mine["a"]?.place == nil && !FileManager.default.fileExists(atPath: root.appending(path: "leaving.json").path))
    sky.weather.isOff = false
    try await mine.publish("a")
    sky.weather.isOff = true
    mine.delete("a")
    try await Task.sleep(for: .milliseconds(50))
    #expect(sky.world.withLock { $0.zones.count } == 1)
    sky.weather.isOff = false
    let later = Library(root: root, cloud: sky)
    #expect(later.apps.isEmpty)
    later.wake()
    try await until { sky.world.withLock { $0.zones.isEmpty } }
  }

  /// The same bill as before, only that it's sent with the app closed. Nobody is looking when it turns out not to fit.
  @Test func whatDidNotFitIsToldLater() async throws {
    let sky = Sky(), mine = library(sky), theirs = library(sky)
    try mine.add(.init(code: bill, note: "", checked: await Checker.check(code: bill, state: nil)), to: "a", request: "a bill")
    _ = mine.open("a")
    try await mine.publish("a")
    let place = try #require(mine["a"]?.place)
    try await until { mine.boards["a"]?.isCurrent == true }
    let id = try await theirs.join(welcome(place)), guest = try #require(theirs.open(id))
    mine.close("a")
    sky.weather.isOff = true
    guest.press("Drop Ben")
    theirs.close(id)
    try await Task.sleep(for: .milliseconds(200))
    sky.weather.isOff = false
    sky.force(.data, try Contents(state: #"{"people":["Ann","Ben"],"items":[{"id":"x","what":"soup","who":"Ben"}]}"#, code: Room.mark(bill)).packed(), in: place)
    theirs.wake()
    try await until { theirs[id]?.unsaid?.count == 1 }
    // Opening it without the person doesn't count as having said so.
    _ = theirs.open(id)
    theirs.close(id)
    let again = try #require(theirs.open(id)), isAsked = { (app: MiniApp) in app.question?.title == "What you did didn't fit" }
    #expect(isAsked(again) && again.contents["items"]?.array?.count == 1 && theirs[id]?.unsaid == nil)
    // New code can come in that very moment, or they can be gone again before they've read it.
    again.replace(code: bill + "\n// new", now: true)
    #expect(isAsked(again))
    theirs.close(id)
    #expect(theirs[id]?.unsaid?.count == 1)
    let last = try #require(theirs.open(id))
    #expect(isAsked(last))
    last.answer(try #require(last.question), yes: true)
    try await until { theirs.boards[id]?.isCurrent == true }

    // The same if it turns out while the app is on its way out.
    sky.force(.data, try Contents(state: #"{"people":["Ann","Ben"],"items":[{"id":"y","what":"tea","who":"Ben"}]}"#, code: Room.mark(bill)).packed(), in: place)
    last.press("Drop Ben")
    theirs.close(id)
    #expect(theirs[id]?.unsaid == nil)
    try await until { theirs[id]?.unsaid?.count == 1 }
  }

  /// The library's own record of an app can change while the app starts.
  @Test func whatIsSaidLaterChangesNothingElse() async throws {
    let root = URL.temporaryDirectory.appending(path: "Apps \(UUID().uuidString)"), mine = Library(root: root, cloud: Sky())
    let code = #"app({ name: "A", icon: { symbol: "plus" }, state: { n: 1 }, glance: (s) => "So far " + s.n, view: (s) => Screen("A", Text(s.n)) })"#
    try mine.add(.init(code: code, note: "", checked: await Checker.check(code: code, state: nil)), to: "a", request: "a")
    mine.open("a")?.pass("Hello", "")
    mine.close("a")
    try Data(#"{"n":2}"#.utf8).write(to: root.appending(path: "a/state.json"))
    let app = try #require(mine.open("a"))
    #expect(app.question?.title == "Hello" && mine["a"]?.glance == "So far 2" && mine["a"]?.unsaid == nil)
    mine.close("a")
  }

  /// A goodbye waits while they look at an invitation to the same app. Only joining calls it off.
  @Test func lookingAtAnInvitationIsNotJoining() async throws {
    let sky = Sky(), mine = library(sky), theirs = library(sky)
    try mine.add(.init(code: list, note: "", checked: await Checker.check(code: list, state: nil)), to: "a", request: "a list")
    _ = mine.open("a")
    try await mine.publish("a")
    let place = try #require(mine["a"]?.place), left = { sky.world.withLock { $0.left.count } }
    try await until { mine.boards["a"]?.isCurrent == true }
    let id = try await theirs.join(welcome(place))
    sky.weather.isOff = true
    theirs.delete(id)
    try await Task.sleep(for: .milliseconds(50))
    sky.weather.isOff = false
    theirs.expect(welcome(place))
    await theirs.settle()
    #expect(left() == 0)
    theirs.dismiss(welcome(place))
    try await until { left() == 1 }

    // Whoever shares it can open their own invitation. Once they've deleted the app, that doesn't keep it.
    sky.weather.isOff = true
    mine.delete("a")
    try await Task.sleep(for: .milliseconds(50))
    sky.weather.isOff = false
    mine.expect(welcome(place))
    await #expect(throws: Problem.self) { try await mine.join(welcome(place)) }
    #expect(mine.apps.isEmpty && sky.world.withLock { $0.zones.count } == 1)
    await mine.settle()
    #expect(sky.world.withLock { $0.zones.isEmpty })
  }

  /// Nobody is looking while a closed app sends what's left. That it's over is said when it's next opened.
  @Test func theEndIsToldLater() async throws {
    let sky = Sky(), mine = library(sky), theirs = library(sky)
    try mine.add(.init(code: list, note: "", checked: await Checker.check(code: list, state: nil)), to: "a", request: "a list")
    _ = mine.open("a")
    try await mine.publish("a")
    let place = try #require(mine["a"]?.place)
    try await until { mine.boards["a"]?.isCurrent == true }
    var id = try await theirs.join(welcome(place))

    // They delete it without a connection, and are invited again before that has gone through.
    sky.weather.isOff = true
    theirs.delete(id)
    try await Task.sleep(for: .milliseconds(50))
    sky.weather.isOff = false
    theirs.wake()
    id = try await theirs.join(welcome(place))
    try await Task.sleep(for: .seconds(2.2))
    #expect(sky.world.withLock { $0.left.isEmpty })

    let guest = try #require(theirs.open(id))
    sky.weather.isOff = true
    guest.press("Count")
    theirs.close(id)
    try await Task.sleep(for: .milliseconds(100))
    sky.weather.isOff = false
    try await mine.stop("a")
    theirs.wake()
    try await until(within: 12) { theirs[id]?.place == nil }
    #expect(theirs[id]?.unsaid?.count == 1)
    let again = try #require(theirs.open(id))
    #expect(again.question?.title == "This isn't shared any more" && again.contents["count"]?.number == 1 && theirs[id]?.unsaid == nil)
    mine.close("a"); theirs.close(id)
  }

  @Test func anAppFromBeforeThisStillOpens() throws {
    let record = try JSONDecoder().decode(AppRecord.self, from: Data(#"{"id":"a","name":"A","symbol":"plus","color":"blue","glance":"","created":0,"current":1,"versions":[],"allowedSites":[],"seat":{"room":"aaaaaaaa","key":"AAAAAAAAAAAAAAAAAAAAAA==","isHost":false}}"#.utf8))
    #expect(record.place == nil && record.isGuest && record.isTogether)
    let memory = try JSONDecoder().decode(Room.Memory.self, from: Data(#"{"number":3,"shared":"{}","code":"ab","heard":{"x":2}}"#.utf8))
    #expect(memory.tags == nil && memory.number == 3 && memory.heard == ["x": 2])
  }
}
