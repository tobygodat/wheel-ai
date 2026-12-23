import Foundation
import Testing
@testable import Wheel

/// Two ends of a line without a network. What goes in one end comes out of the other, through JSON as it would for real.
private nonisolated final class Cord: Line, @unchecked Sendable {
  let inbox: AsyncStream<Note>, put: AsyncStream<Note>.Continuation
  weak var other: Cord?
  /// Notes wait here while the line is slow.
  var held: [Note]?
  init() { (inbox, put) = AsyncStream.makeStream() }
  static func pair() -> (Cord, Cord) { let a = Cord(), b = Cord(); (a.other, b.other) = (b, a); return (a, b) }
  func send(_ note: Note) {
    if held != nil { held?.append(note); return }
    other?.put.yield(try! JSONDecoder().decode(Note.self, from: JSONEncoder().encode(note)))
  }
  func release() { let all = held ?? []; held = nil; all.forEach(send) }
  func close() { put.finish(); other?.put.finish() }
  /// Breaks with whatever was still on its way lost.
  func snap() { held = []; other?.held = []; close() }
}

/// A list, a counter and a choice each, with a button for each thing someone can do. No two things get the same name.
private let list = """
  let n = 0;
  app({ name: "List", icon: { symbol: "plus" }, state: { items: [], count: 0, votes: {}, title: "" }, view: (s) => Screen("List",
    Text(s.items.map((i) => i.name + (i.done ? "!" : "")).join(",")), Text(String(s.count)), Text(Object.values(s.votes).join("")),
    Button("Add", () => { s.items.push({ id: uid(), name: "i" + me() + n++, done: false }); }), Button("First", () => { s.items.unshift({ id: uid(), name: "f" + me() + n++, done: false }); }),
    Button("Tick", () => { const i = s.items[Math.floor(Math.random() * s.items.length)]; if (i) i.done = !i.done; }),
    Button("Drop", () => { s.items.splice(Math.floor(Math.random() * s.items.length), 1); }), Button("Turn", () => { s.items.reverse(); }),
    Button("Count", () => { s.count++; }), Button("Vote", () => { s.votes[me()] = "y"; }), Button("Name", () => { s.title = me() + n++; }),
    ...s.items.map((i) => { if (typeof i.name !== "string") throw new Error("bad item"); return Row(i.name, { id: i.id }); })) })
  """

@MainActor private final class Table {
  let host: MiniApp, room: Room, doors: AsyncStream<Radio.Event>.Continuation
  let seat = Seat(room: "aaaaaaaa", key: Data(count: 16), isHost: true)
  /// Whether something in it came from a service that the agent can't look at.
  var isPrivate = false
  var memory = Room.Memory()
  init(state: String? = nil, code: String = list) {
    let (events, doors) = AsyncStream<Radio.Event>.makeStream()
    self.doors = doors
    let app = MiniApp(code: code, state: state, tint: .blue, me: "host")
    host = app
    var me: Table?
    room = Room(seat, app: app, desk: .init(keep: { me?.memory = $0 }, parcel: { Parcel(name: "List", symbol: "", color: "", code: app.code) }, isPrivate: { me?.isPrivate == true }, makePrivate: { me?.isPrivate = true }), guests: { _ in events })
    me = self
  }

  /// Someone sits down. `cords` gets this phone's end of each line, newest last.
  final class Chair { var app: MiniApp!, room: Room!, cords: [Cord] = [], memory = Room.Memory(), isAway = false, isPrivate = false, isOver = false, code: [String] = [], saved: String? }
  func join(_ me: String, state: String? = nil, memory: Room.Memory? = nil, code: String? = nil) -> Chair {
    let chair = Chair(), code = code ?? host.code, state = state ?? host.state!
    chair.memory = memory ?? .init(shared: state, code: Room.mark(code))
    chair.app = MiniApp(code: code, state: state, tint: .blue, me: me, save: { state, _ in if let state { chair.saved = state } })
    let doors = doors
    chair.room = Room(Seat(room: seat.room, key: seat.key, isHost: false), app: chair.app, desk: .init(memory: chair.memory, keep: { chair.memory = $0 }, update: { chair.code.append($0.code); chair.app.replace(code: $0.code, now: true) },
                                                                                                    over: { chair.isOver = true }, isPrivate: { chair.isPrivate }, makePrivate: { chair.isPrivate = true }), host: { _, _ in
      while chair.isAway { try await Task.sleep(for: .milliseconds(5)) }
      let (mine, theirs) = Cord.pair()
      chair.cords.append(mine); chair.cords.append(theirs)
      doors.yield(.line(theirs))
      return mine
    })
    return chair
  }
}
private extension MiniApp {
  func press(_ name: String) { if let button = tree?.first({ $0.kind == "Button" && $0.string("text") == name }) { send(button, "tap", animated: false) } }
  var data: JSON { (try? JSONDecoder().decode(JSON.self, from: Data((state ?? "").utf8))) ?? .null }
  var names: [String] { (data["items"]?.array ?? []).compactMap { $0["name"]?.string } }
}

struct TogetherTests {
  @Test func whatOnePersonDoesTheOthersSee() async throws {
    let table = Table()
    table.host.press("Add")
    let a = table.join("a", state: table.host.state), b = table.join("b", state: table.host.state)
    try await until { table.room.here == 3 && a.room.here == 3 && b.room.here == 3 }
    a.app.press("Count"); a.app.press("Vote")
    // It doesn't wait for anyone on the phone it was done on.
    #expect(a.app.data["count"]?.number == 1)
    b.app.press("Add"); b.app.press("Vote"); table.host.press("Vote")
    try await until { table.host.state == a.app.state && a.app.state == b.app.state && table.host.names.count == 2 }
    #expect(table.host.data["votes"] == .object(["a": .string("y"), "b": .string("y"), "host": .string("y")]) && b.app.data["count"]?.number == 1)
    try await until { a.memory.shared == table.host.state && a.memory.sent == nil }

    // Someone leaving is noticed, and nothing is lost.
    a.room.close()
    try await until { table.room.here == 2 && b.room.here == 2 }
    #expect(b.app.names.count == 2)
  }

  /// Everyone does things at once over slow lines that sometimes break. In the end all of them have the same.
  @Test func everyoneEndsUpWithTheSame() async throws {
    for round in 0..<6 {
      let table = Table()
      for _ in 0..<4 { table.host.press("Add") }
      let start = table.host.state, chairs = ["a", "b", "c"].map { table.join($0, state: start) }
      let all = [table.host] + chairs.map { $0.app! }
      var counts = 0, made = Set(table.host.names), dropped: Set<String> = []
      for step in 0..<60 {
        let one = all.randomElement()!, what = ["Add", "First", "Tick", "Drop", "Turn", "Vote", "Name"].randomElement()!, before = Set(one.names)
        one.press(what)
        if what == "Add" || what == "First" { made.formUnion(one.names) }
        if what == "Drop" { dropped.formUnion(before.subtracting(one.names)) }
        if step == 30 { chairs[0].app.press("Count"); counts += 1 }
        let chair = chairs.randomElement()!
        if step % 7 == 0 { chair.cords.last?.held = []; chair.cords.dropLast().last?.held = [] }
        if step % 5 == 0 { for cord in chairs.flatMap(\.cords) { cord.release() } }
        if step % 23 == 22 { chair.cords.last?.snap() }
        if step % 3 == 0 { try await Task.sleep(for: .milliseconds(Int.random(in: 0...40))) }
      }
      for cord in chairs.flatMap(\.cords) { cord.release() }
      try await until(within: 8) { table.room.here == 4 && all.allSatisfy { $0.state == table.host.state } }
      // Everything anyone put in is there once, except what someone took out.
      #expect(table.host.names.count == made.subtracting(dropped).count && Set(table.host.names) == made.subtracting(dropped), "round \(round)")
      #expect(table.host.data["count"]?.number == Double(counts), "round \(round)")
      #expect(all.allSatisfy { $0.problem == nil && $0.question == nil })
      table.room.close(); chairs.forEach { $0.room.close() }
    }
  }

  @Test func whatWasDoneAwayGoesThroughLater() async throws {
    let table = Table()
    table.host.press("Add")
    let a = table.join("a", state: table.host.state)
    try await until { a.room.here == 2 }
    a.isAway = true
    a.cords.last?.close()
    try await until { a.room.here == 1 && table.room.here == 1 }
    a.app.press("Add"); a.app.press("Count"); table.host.press("First")
    #expect(a.app.names.count == 2 && table.host.names.count == 2)

    // wheel.ai was quit in between. The phone still knows what it and the host last agreed on.
    a.room.close()
    let again = table.join("a", state: a.app.state, memory: a.memory)
    try await until { again.app.state == table.host.state && table.host.names.count == 3 }
    #expect(table.host.names.first?.hasPrefix("f") == true && table.host.data["count"]?.number == 1)
  }

  @Test func newCodeReachesEveryoneWithTheDataInItsNewShape() async throws {
    let old = "app({ name: \"A\", icon: { symbol: \"plus\" }, state: { n: 1 }, view: (s) => Screen(\"A\", Text(s.n), Button(\"Add\", () => { s.n++; })) })"
    let new = "app({ name: \"A\", icon: { symbol: \"plus\" }, state: { all: [] }, migrate: (s) => { if (s.n) { s.all = Array(s.n).fill(0); delete s.n; } return s; }, view: (s) => Screen(\"A\", Text(s.all.length), Button(\"Add\", () => { s.all.push(0); })) })"
    let table = Table(code: old), a = table.join("a", state: table.host.state)
    try await until { a.room.here == 2 }
    a.app.press("Add")
    try await until { table.host.data["n"]?.number == 2 }
    table.host.replace(code: new)
    try await until { a.app.code == new && a.app.data["all"]?.array?.count == 2 }
    a.app.press("Add")
    try await until { table.host.data["all"]?.array?.count == 3 && table.host.state == a.app.state }
    #expect(a.code == [new] && a.app.data["n"] == nil)
  }

  /// The way agents are told to write it: things that had no ids get them, and there's something new to set.
  private static let bare = """
    app({ name: "A", icon: { symbol: "plus" }, state: { items: [] }, view: (s) => Screen("A", Text(s.items.join()),
      Button("Tea", () => { s.items.unshift({ name: "tea" }); }), Button("Rice", () => { s.items.push({ name: "rice" }); }))})
    """
  private static let better = """
    app({ name: "A", icon: { symbol: "plus" }, state: { items: [], goal: 8, shops: [{ id: uid(), name: "Main" }] }, migrate: (s) => { for (const i of s.items) i.id ??= uid(); return s; },
      appear: (s) => { s.seen = true; }, view: (s) => Screen("A", Text(s.items.join()), Button("Tea", () => { s.items.push({ id: uid(), name: "tea" }); }), Button("Rice", () => { s.items.push({ id: uid(), name: "rice" }); }),
      Button("Ten", () => { s.goal = 10; }), Button("Drop", () => { s.items.shift(); })) })
    """
  @Test func newCodeLosesAndDoublesNothing() async throws {
    // One phone is there for the change, one comes back after it with nothing new, and one with something new.
    let table = Table(state: #"{"items":[{"name":"milk"},{"name":"eggs"}]}"#, code: Self.bare), there = table.join("a"), away = table.join("b"), busy = table.join("c")
    try await until { table.room.here == 4 }
    for one in [away, busy] { one.isAway = true; one.cords.last?.close() }
    try await until { table.room.here == 2 && away.room.here == 1 && busy.room.here == 1 }
    busy.app.press("Tea")
    table.host.replace(code: Self.better)
    // Pressed on the old code while the new one is on its way.
    there.app.press("Rice")
    table.host.press("Ten"); table.host.press("Drop")
    try await until { there.app.code == Self.better && table.host.names.contains("rice") && there.app.state == table.host.state }
    for one in [away, busy] { one.isAway = false }
    let all = [there, away, busy]
    try await until { table.room.here == 4 && all.allSatisfy { $0.app.code == Self.better && $0.app.state == table.host.state } && table.host.names.contains("tea") }
    #expect(table.host.names.sorted() == ["eggs", "rice", "tea"] && table.host.data["goal"]?.number == 10 && table.host.data["shops"]?.array?.count == 1)
    #expect(Set((table.host.data["items"]?.array ?? []).compactMap { $0["id"]?.string }).count == 3)

    // It stays that way when each of them is opened again.
    for (name, one) in zip(["a", "b", "c"], all) { one.room.close(); _ = table.join(name, state: one.app.state, memory: one.memory) }
    let before = table.host.state
    try await until { table.room.here == 4 }
    try await Task.sleep(for: .milliseconds(150))
    #expect(table.host.state == before)
  }

  /// Every phone moves the data to its new shape by itself, starting from what it has.
  @Test func newIdsAreTheSameOnEveryPhone() throws {
    let code = """
      app({ name: "A", icon: { symbol: "plus" }, state: { lists: [] }, view: (s) => Screen("A"),
        migrate: (s) => { if (s.items) { s.lists = [{ id: uid(), name: "Main", items: s.items.map((i) => ({ id: uid(), ...i })) }]; s.open = s.lists[0].id; s.order = { [s.lists[0].items[0].id]: 1 }; delete s.items; } return s; } })
      """
    func moved(_ text: String) throws -> (list: JSON, items: [JSON], all: JSON) {
      let engine = try Engine(code: code, host: Host()), all = try JSONDecoder().decode(JSON.self, from: Data(engine.data(state: text).utf8)), list = try #require(all["lists"]?.array?.first)
      return (list, list["items"]?.array ?? [], all)
    }
    let one = try moved(#"{"items":[{"n":"milk"},{"n":"eggs"},{"n":"milk"}]}"#), two = try moved(#"{"items":[{"n":"tea"},{"n":"milk"},{"n":"eggs"}]}"#)
    #expect(one.list["id"] == two.list["id"] && one.items[0]["id"] == two.items[1]["id"] && one.items[1]["id"] == two.items[2]["id"])
    #expect(Set((one.items + two.items).compactMap { $0["id"]?.string }).count == 4)
    // What pointed at one of them still does.
    let milk = try #require(one.items[0]["id"]?.string)
    #expect(one.all["open"] == one.list["id"] && one.all["order"] == .object([milk: .number(1)]))
  }

  /// A phone's clock and its name don't belong in an id. Nor does the name of the one thing everything was put in, because
  /// someone may have changed it since.
  @Test func newIdsHaveNothingOfThePhoneInThem() async throws {
    let code = """
      app({ name: "A", icon: { symbol: "plus" }, state: { lists: [] }, view: (s) => Screen("A"), migrate: (s) => { if (s.items) { s.lists = [{ id: uid(), name: s.title, made: now(),
        items: s.items.map((i) => ({ id: uid(), ...i, by: me(), at: new Date().toISOString(), day: day(), roll: Math.random(), old: new Date(0).getTime() })) }]; delete s.items; } return s; } })
      """
    func list(_ me: String, _ title: String) throws -> JSON {
      let text = try Engine(code: code, host: Host(me: me)).data(state: #"{"title":"\#(title)","items":[{"n":"milk"},{"n":"eggs"}]}"#)
      return try #require(JSONDecoder().decode(JSON.self, from: Data(text.utf8))["lists"]?.array?.first)
    }
    let one = try list("a", "Groceries")
    try await Task.sleep(for: .milliseconds(5))
    let two = try list("b", "Food"), first = try #require(one["items"]?.array), second = try #require(two["items"]?.array)
    #expect(one["id"]?.string != nil && one["id"] == two["id"] && first.map { $0["id"] } == second.map { $0["id"] } && first[0]["id"] != first[1]["id"])
    // Only the ids. The rest is as the code made it, on this phone and now.
    #expect(first[0]["by"]?.string == "a" && second[0]["by"]?.string == "b" && first[0]["at"] != second[0]["at"] && first[0]["roll"] != second[0]["roll"] && first[0]["old"]?.number == 0)
    #expect(abs((one["made"]?.number ?? 0) / 1000 - Date.now.timeIntervalSince1970) < 60)
  }

  @Test func whatWasPutInAndTakenOutAgainStaysOut() async throws {
    let table = Table(), a = table.join("a")
    try await until { a.room.here == 2 }
    // The first is still on its way when the second happens, and then the phone has what the two last had in common.
    let mine = a.cords[a.cords.count - 2]
    mine.held = []
    a.app.press("Add"); a.app.press("Drop"); table.host.press("Count")
    try await until { a.app.data["count"]?.number == 1 }
    mine.release()
    try await until { table.memory.heard["a"] == 2 && a.app.state == table.host.state }
    #expect(table.host.names.isEmpty && table.host.data["count"]?.number == 1)
  }

  /// A list that starts afresh when it's opened on a new day. Whoever opens it later hasn't unticked anything.
  @Test func openingAnAppIsNotAChange() async throws {
    let code = """
      app({ name: "A", icon: { symbol: "plus" }, state: { day: 1, done: true }, appear: (s) => { if (me() !== "host") { s.day++; s.done = false; } }, view: (s) => Screen("A", Text(s.day + " " + s.done),
        Button("Morning", () => { s.day++; s.done = false; }), Button("Done", () => { s.done = true; })) })
      """
    let last = #"{"day":1,"done":true}"#, table = Table(state: last, code: code)
    table.host.press("Morning"); table.host.press("Done")
    let a = table.join("a", state: last)
    #expect(a.app.data["done"] == .bool(false))
    try await until { a.app.state == table.host.state }
    try await Task.sleep(for: .milliseconds(100))
    #expect(table.host.state == #"{"day":2,"done":true}"# && a.app.state == table.host.state)

    // If the others haven't started the new day, this phone does it for everyone.
    let still = Table(state: last, code: code), b = still.join("b", state: last)
    try await until { still.host.state == #"{"day":2,"done":false}"# && b.app.state == still.host.state }
    // And what someone did do counts, also if it was before the line was there.
    let other = Table(state: last, code: code)
    other.host.press("Morning")
    let c = other.join("c", state: last)
    c.app.press("Done")
    try await until { other.host.state == #"{"day":2,"done":true}"# && c.app.state == other.host.state }
  }

  /// The newest code knows the shape before its own, and not the one before that.
  @Test func whoeverMissedAVersionStillGetsTheNext() async throws {
    let first = "app({ name: \"A\", icon: { symbol: \"plus\" }, state: { items: [\"milk\"] }, view: (s) => Screen(\"A\", Text(s.items.join()), Button(\"Tea\", () => { s.items.push(\"tea\"); })) })"
    let third = "app({ name: \"A\", icon: { symbol: \"plus\" }, state: { items: [] }, migrate: (s) => { for (const i of s.items) i.tags.push(1); return s; }, view: (s) => Screen(\"A\", Text(s.items.map((i) => i.name.trim()).join())) })"
    let old = #"{"items":["milk"]}"#
    for isBusy in [false, true] {
      let table = Table(state: #"{"items":[{"id":"a","name":"milk","tags":[]}]}"#, code: third), a = table.join("a", state: old, memory: .init(shared: old, code: Room.mark(first)), code: first)
      a.isAway = true
      if isBusy { a.app.press("Tea") }
      a.isAway = false
      try await until { a.app.code == third && a.app.state == table.host.state }
      #expect(a.app.problem == nil && a.app.names == ["milk"] && table.host.names == ["milk"] && (a.app.question != nil) == isBusy)
      // It's there when the app is opened again.
      #expect(a.saved == table.host.state && a.memory.shared == table.host.state && a.memory.sent == nil)
    }
  }

  /// The last thing said on a line can be lost with it. Whether it arrived is settled on the next one.
  @Test func whatArrivedJustBeforeALineBrokeIsNotDoneTwice() async throws {
    let table = Table(state: #"{"items":[{"name":"milk"}]}"#, code: Self.bare), a = table.join("a")
    try await until { a.room.here == 2 }
    // The host's end is held up, so the change arrives and the answer doesn't.
    let theirs = try #require(a.cords.last)
    theirs.held = []
    a.isAway = true
    a.app.press("Tea")
    try await until { table.host.names == ["tea", "milk"] && theirs.held?.isEmpty == false }
    theirs.snap()
    try await until { a.room.here == 1 }
    a.app.press("Rice")
    a.isAway = false
    try await until { table.host.names.contains("rice") && a.app.state == table.host.state }
    #expect(table.host.names == ["tea", "milk", "rice"])

    // The other way round: it never arrived. And both were quit in between.
    let mine = a.cords[a.cords.count - 2]
    mine.held = []
    a.isAway = true
    a.app.press("Tea")
    try await until { mine.held?.isEmpty == false }
    mine.snap()
    a.room.close()
    let again = table.join("a", state: a.app.state, memory: a.memory)
    try await until { table.host.names.count == 4 && again.app.state == table.host.state }
    #expect(table.host.names == ["tea", "tea", "milk", "rice"] && table.memory.heard["a"] == again.memory.number)
  }

  @Test func whatComesWhileTheAppHasAProblemIsKept() async throws {
    let code = """
      app({ name: "A", icon: { symbol: "plus" }, state: { items: [] }, view: (s) => { if (globalThis.broken) throw new Error("broken"); return Screen("A", Text(s.items.length),
        Button("Tea", () => { s.items.push({ id: uid(), name: "tea" }); }), Button("Break", () => { globalThis.broken = true; s.items = null; })); } })
      """
    let table = Table(code: code), a = table.join("a")
    try await until { a.room.here == 2 }
    table.host.press("Break")
    try await until { table.host.problem != nil }
    a.app.press("Tea")
    try await Task.sleep(for: .milliseconds(150))
    #expect(a.app.names == ["tea"] && a.memory.sent != nil)
    table.host.restart()
    try await until { table.host.names == ["tea"] && a.memory.sent == nil }
    #expect(a.app.names == ["tea"])

    a.app.press("Break")
    try await until { a.app.problem != nil }
    table.host.press("Tea")
    try await Task.sleep(for: .milliseconds(150))
    a.app.restart()
    try await until { a.app.names == ["tea", "tea"] && a.app.state == table.host.state }
  }

  @Test func onlyTheHostIsOfferedAFix() async throws {
    let table = Table(code: "app({ name: \"A\", icon: { symbol: \"plus\" }, state: { n: 1 }, view: (s) => Screen(\"A\", Text(s.n), Button(\"Bad\", () => { s.n = 2; s.x.y = 1; })) })"), a = table.join("a")
    try await until { a.room.here == 2 }
    for app in [table.host, a.app!] { app.press("Bad"); app.press("Bad") }
    #expect(table.host.question?.action == "Ask Agent to Fix It" && a.app.question?.action == "" && a.app.question?.decide == nil && a.app.question?.title == table.host.question?.title)
    a.app.answer(try #require(a.app.question), yes: false); a.app.press("Bad")
    #expect(a.app.question?.action == "Start Again")
    a.app.answer(try #require(a.app.question), yes: true)
    #expect(a.app.state == #"{"n":1}"# && a.app.question == nil && a.app.problem == nil)
  }

  @Test func everyoneHearsWhenItIsOver() async throws {
    let table = Table(), a = table.join("a")
    try await until { a.room.here == 2 }
    table.room.close(over: true)
    try await until { a.isOver }
    #expect(!table.host.isShared)

    // Someone who only closes it is just away.
    let other = Table(), b = other.join("b")
    try await until { b.room.here == 2 }
    other.room.close()
    try await until { b.room.here == 1 }
    #expect(!b.isOver)
  }

  @Test func whatIsPrivateIsPrivateOnEveryPhone() async throws {
    let table = Table(), a = table.join("a"), b = table.join("b")
    try await until { table.room.here == 3 }
    a.app.press("Add")
    try await until { b.app.names.count == 1 }
    #expect(!table.isPrivate && !b.isPrivate)
    a.isPrivate = true
    a.app.press("Add")
    try await until { b.app.names.count == 2 }
    #expect(table.isPrivate && b.isPrivate)
  }

  /// A new app says what its data is the first time it's drawn, also if it does something as it opens.
  @Test func anAppThatHasNeverBeenUsedCanBeShared() throws {
    for end in ["", ", appear: () => {}", ", appear: (s) => { s.n++; }"] {
      var saved: [String] = []
      let app = MiniApp(code: "app({ name: \"A\", icon: { symbol: \"plus\" }, state: { n: 1 }, view: (s) => Screen(\"A\", Text(s.n))\(end) })", state: nil, tint: .blue, save: { state, _ in if let state { saved.append(state) } })
      #expect(app.state == #"{"n":\#(end.contains("++") ? 2 : 1)}"# && saved == [app.state])
    }
  }

  /// A guest can send anything. What the app can't show is not taken, and the guest is put right.
  @Test func nonsenseIsNotTaken() async throws {
    let table = Table()
    table.host.press("Add")
    let before = table.host.state!, (mine, theirs) = Cord.pair()
    table.doors.yield(.line(theirs))
    var answers = mine.inbox.makeAsyncIterator()
    // Nothing it sends counts until it has said who it is.
    mine.send(.did(number: 9, code: "", base: before, state: "{}", isPrivate: false)); mine.send(.over)
    mine.send(.hello(name: "a", code: "something else"))
    guard case .now(let app?, before, 0, 2, false) = await answers.next() else { Issue.record("no welcome"); return }
    #expect(app.code == list)
    for (number, bad) in zip(1..., [#"{"items":[{"id":"x","name":7}],"count":0,"votes":{},"title":""}"#, "[1]", "not json", #"{"items":null}"#]) {
      mine.send(.did(number: number, code: number.isMultiple(of: 2) ? "" : Room.mark(list), base: before, state: bad, isPrivate: false))
      guard case .now(nil, before, number, 2, false) = await answers.next() else { Issue.record("\(bad) was taken"); return }
      #expect(table.host.state == before && table.host.problem == nil && table.host.question == nil)
    }
  }

  @Test func whatTwoPeopleDidIsPutTogether() throws {
    let engine = try Engine(code: counter, host: Host())
    func mix(_ a: String, _ b: String, _ base: String) throws -> String { try engine.mix(a, b, since: base) }
    // Different things both count. The same thing goes to the first.
    #expect(try mix(#"{"a":2,"b":1}"#, #"{"a":1,"b":2}"#, #"{"a":1,"b":1}"#) == #"{"a":2,"b":2}"#)
    #expect(try mix(#"{"a":2}"#, #"{"a":3}"#, #"{"a":1}"#) == #"{"a":2}"#)
    #expect(try mix(#"{"a":{"x":1}}"#, #"{"a":{"y":1}}"#, #"{}"#) == #"{"a":{"y":1,"x":1}}"#)
    #expect(try mix(#"{"b":1}"#, #"{"a":1,"b":1,"c":1}"#, #"{"a":1,"b":1}"#) == #"{"b":1,"c":1}"#)
    // Things with ids: one is ticked, one renamed, one removed, one added at each end.
    #expect(try mix(#"[{"id":1,"t":1},{"id":3,"n":"c"},{"id":4}]"#, #"[{"id":0},{"id":1,"n":"z"},{"id":2},{"id":3,"n":"c"}]"#, #"[{"id":1},{"id":2},{"id":3,"n":"c"}]"#)
      == #"[{"id":0},{"id":1,"n":"z","t":1},{"id":3,"n":"c"},{"id":4}]"#)
    #expect(try mix(#"[{"id":2},{"id":1}]"#, #"[{"id":1},{"id":2},{"id":3}]"#, #"[{"id":1},{"id":2}]"#) == #"[{"id":2},{"id":3},{"id":1}]"#)
    // A board, and a plain list.
    #expect(try mix(#"["x","","",""]"#, #"["","","o",""]"#, #"["","","",""]"#) == #"["x","","o",""]"#)
    #expect(try mix("[1,2,3]", "[2,9]", "[1,2]") == "[2,3,9]" || mix("[1,2,3]", "[2,9]", "[1,2]") == "[2,9,3]")
    #expect(try mix(#"["eggs","tea"]"#, #"["milk","rice"]"#, #"["milk","eggs"]"#) == #"["tea","rice"]"# || mix(#"["eggs","tea"]"#, #"["milk","rice"]"#, #"["milk","eggs"]"#) == #"["rice","tea"]"#)
    // Both ticked the first, and one added something.
    #expect(try mix(#"[{"n":"milk","t":1}]"#, #"[{"n":"milk","t":1},{"n":"tea"}]"#, #"[{"n":"milk"}]"#) == #"[{"n":"milk","t":1},{"n":"tea"}]"#)
    #expect(try mix(#"[5,5]"#, #"[5,1]"#, #"[]"#) == "[5,5,5,1]")
    #expect(try mix(#"{"constructor":1,"toString":2}"#, #"{"b":1}"#, "{}") == #"{"b":1,"constructor":1,"toString":2}"#)
  }

  /// A handler that waits holds on to one item. It should still be that one if someone puts another in front of it.
  @Test func anItemStaysItselfWhileItWaits() async throws {
    let code = "app({ name: \"A\", icon: { symbol: \"plus\" }, state: { items: [{ id: \"a\", n: 0 }] }, view: (s) => Screen(\"A\", ...s.items.map((i) => Row(i.id + i.n, { id: i.id }, async () => { try { await get(\"nope\"); } catch { i.n = 5; } }))) })"
    let app = MiniApp(code: code, state: nil, tint: .blue), before = try #require(app.state)
    app.send(try #require(app.tree?.first { $0.kind == "Row" }), "tap")
    #expect(app.merge(#"{"items":[{"id":"b","n":0},{"id":"a","n":0}]}"#, since: before, winning: true))
    try await until { app.state == #"{"items":[{"id":"b","n":0},{"id":"a","n":5}]}"# }
  }

  @Test func oneThingInTwoPlacesIsChangedInOne() throws {
    let code = "app({ name: \"A\", icon: { symbol: \"plus\" }, state: { items: [{ id: \"a\", n: 0 }] }, view: (s) => Screen(\"A\", Button(\"Pick\", () => { s.now = s.items[0]; })) })"
    let app = MiniApp(code: code, state: nil, tint: .blue)
    app.press("Pick")
    let theirs = #"{"items":[{"id":"a","n":5}],"now":{"id":"a","n":0}}"#
    #expect(app.merge(theirs, since: try #require(app.state), winning: true) && app.state == theirs)
  }

  /// A host can say anything too.
  @Test func aNumberWithNoNextIsNoTrouble() async throws {
    let app = MiniApp(code: list, state: nil, tint: .blue, me: "a"), (mine, theirs) = Cord.pair()
    let room = Room(Seat(room: "aaaaaaaa", key: Data(count: 16), isHost: false), app: app, desk: .init(memory: .init(shared: app.state, code: Room.mark(list))), host: { _, _ in mine })
    defer { room.close() }
    var notes = theirs.inbox.makeAsyncIterator()
    guard case .hello = await notes.next() else { Issue.record("no hello"); return }
    theirs.send(.now(app: nil, state: try #require(app.state), heard: .max, here: 2, isPrivate: false))
    try await until { room.here == 2 }
    app.press("Add")
    guard case .did(let number, _, _, _, _) = await notes.next() else { Issue.record("nothing came"); return }
    #expect(number > 1 && number < .max)
  }

  @Test func anInviteFitsInACode() throws {
    let seat = Seat.new(), invite = Invite(seat, name: "Mum & dad's list / 50%")
    let read = try #require(Invite(invite.url))
    #expect(read == invite && read.seat.key == seat.key && !read.seat.isHost && invite.url.absoluteString.count < 160)
    for bad in ["wheelai://join?room=zz&key=AAAAAAAAAAAAAAAAAAAAAA", "wheelai://join?room=aaaaaaaa&key=short", "https://join?room=aaaaaaaa&key=AAAAAAAAAAAAAAAAAAAAAA", "wheelai://join"] { #expect(Invite(URL(string: bad)!) == nil) }
  }

  @Test func joiningPutsTheAppOnThisPhone() async throws {
    let mine = Library(root: URL.temporaryDirectory.appending(path: "Apps \(UUID().uuidString)")), theirs = Library(root: URL.temporaryDirectory.appending(path: "Apps \(UUID().uuidString)"))
    try mine.add(.init(code: list, note: "", checked: await Checker.check(code: list, state: nil)), to: "a", request: "a list")
    mine.share("a")
    let seat = try #require(mine["a"]?.seat), state = #"{"items":[{"id":"q","name":"Milk","done":false}],"count":3,"votes":{},"title":""}"#
    let (near, far) = Cord.pair()
    far.send(.now(app: mine.parcel("a"), state: state, heard: 0, here: 1, isPrivate: true))
    let id = try await theirs.join(Invite(seat, name: "List")) { _ in near }
    #expect(theirs[id]?.sources == [AppRecord.elsewhere] && theirs.sources(of: id).isEmpty)
    #expect(theirs[id]?.name == "List" && theirs[id]?.isGuest == true && theirs[id]?.seat?.room == seat.room && theirs.state(id) == state)
    // The same code again leads to the app that's already here, and so does one's own.
    #expect(try await theirs.join(Invite(seat, name: "List")) { _ in throw Problem(message: "no") } == id)
    #expect(try await mine.join(Invite(seat, name: "List")) { _ in throw Problem(message: "no") } == "a")

    theirs.unshare(id)
    #expect(theirs[id]?.seat == nil && theirs.state(id) == state)
    #expect(mine["a"]?.versions.count == 1)
  }

  /// Two whole libraries, over the network.
  @Test func newCodeStartsWithoutPermissionsAndTheEndReachesEveryone() async throws {
    let mine = Library(root: URL.temporaryDirectory.appending(path: "Apps \(UUID().uuidString)")), theirs = Library(root: URL.temporaryDirectory.appending(path: "Apps \(UUID().uuidString)"))
    try mine.add(.init(code: list, note: "", checked: await Checker.check(code: list, state: nil)), to: "a", request: "a list")
    mine.share("a")
    let host = try #require(mine.open("a")), id = try await theirs.join(Invite(try #require(mine["a"]?.seat), name: "List")), guest = try #require(theirs.open(id))
    guest.press("Add")
    try await until { host.names.count == 1 }
    var asked = try #require(theirs[id])
    (asked.allowed, asked.reminding) = (["example.com"], true)
    theirs.save(asked)

    let new = list.replacing("Button(\"Turn\"", with: "Button(\"Turn round\"")
    try mine.add(.init(code: new, note: "", checked: await Checker.check(code: new, state: host.state)), to: "a", request: "say it better")
    try await until { guest.code == new }
    #expect(theirs[id]?.allowed == [] && theirs[id]?.reminding == nil && theirs[id]?.versions.count == 2 && guest.names == host.names)

    mine.unshare("a")
    try await until { theirs[id]?.seat == nil }
    #expect(!guest.isShared && guest.names.count == 1 && mine["a"]?.seat == nil)
    mine.close("a"); theirs.close(id)
  }

  /// The real thing, on this machine: found by name, let in by key, and turned away with the wrong one.
  @Test func phonesFindEachOther() async throws {
    let app = MiniApp(code: list, state: nil, tint: .blue), seat = Seat.new(), room = Room(seat, app: app, desk: .init(parcel: { Parcel(name: "List", symbol: "", color: "", code: list) }))
    defer { room.close() }
    app.press("Add")
    var wrong = seat
    wrong.key = Data(count: 16)
    await #expect(throws: (any Error).self) { try await Radio.host(of: wrong) { _ in } }
    #expect(room.here == 1)
    let line = try await Radio.host(of: seat) { _ in }
    var notes = line.inbox.makeAsyncIterator()
    line.send(.hello(name: "a", code: nil))
    guard case .now(let parcel?, let state, 0, 2, false) = await notes.next() else { Issue.record("no welcome"); return }
    #expect(parcel.code == list && state == app.state && room.here == 2)
    line.send(.did(number: 1, code: Room.mark(list), base: state, state: state.replacing(#""count":0"#, with: #""count":4"#), isPrivate: false))
    guard case .now(nil, let next, 1, 2, false) = await notes.next() else { Issue.record("not heard"); return }
    #expect(next.contains(#""count":4"#) && app.state == next)

    // Having been let in with the right key once is no help with the wrong one.
    await #expect(throws: (any Error).self) { try await Radio.host(of: wrong) { _ in } }
    #expect(room.here == 2)
    line.close()
    try await until(within: 5) { room.here == 1 }
  }
}
