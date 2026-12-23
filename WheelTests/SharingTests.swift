import Foundation
import Testing
@testable import Wheel

struct SendingTests {
  private func library() -> Library { Library(root: URL.temporaryDirectory.appending(path: "Apps \(UUID().uuidString)")) }

  @Test func aCopyHasTheLookAndNoneOfTheData() async throws {
    let mine = library()
    try mine.add(.init(code: counter, note: "", checked: await Checker.check(code: counter, state: nil)), to: "a", request: "a counter for my secret habit")
    var look = Arrangement()
    look.name = .init(was: mine["a"]!.name, now: "Tally")
    look.color = .init(was: mine["a"]!.color, now: "orange")
    look.parts["Rent for the flat"] = .init(hidden: true)
    look.parts["Add"] = .init(title: .init(was: "Owed to Sam", now: "Owed"), size: 2)
    mine.keep(look, for: "a")
    mine.fire(Pot.thrown(1), for: "a")
    let open = try #require(mine.open("a")), button = try #require(open.tree?.first { $0.handles("tap") })
    open.send(button, "tap")
    #expect(mine.state("a") != nil)

    let data = try JSONEncoder().encode(try #require(mine.parcel("a"))), text = String(decoding: data, as: UTF8.self)
    #expect(!text.contains("secret habit") && !text.contains("flat") && !text.contains("Sam"))
    // Whatever is added to it one day shouldn't be what was saved.
    guard case .object(let fields) = try JSONDecoder().decode(JSON.self, from: data) else { Issue.record("not an object"); return }
    #expect(Set(fields.keys) == ["format", "name", "symbol", "color", "code", "arrangement", "choice", "pot"] && fields["code"]?.string == counter)
    // Only an app with pictures in it needs a newer wheel.ai to open it.
    #expect(fields["format"] == .number(1))

    let theirs = library(), id = try await theirs.install(try Parcel(data)), app = try #require(theirs[id])
    #expect(id != "a" && app.name == "Tally" && app.color == "orange" && app.icon == .pot && app.pot == Pot.thrown(1) && app.arrangement?.parts["Add"]?.size == 2)
    #expect(app.versions.map(\.request) == ["An app someone sent you"] && app.allowed.isEmpty && theirs.state(id) == nil)
    #expect(theirs.code(id, 1) == counter)
  }

  @Test func whatIsNotAnAppIsTurnedAway() async throws {
    func problem(_ text: String) -> String? { do { _ = try Parcel(Data(text.utf8)); return nil } catch { return error.localizedDescription } }
    #expect(problem("hello") == "There's no app in that file.")
    #expect(problem(#"{"format":3,"what":"else"}"#)?.contains("newer wheel.ai") == true)
    #expect(problem(#"{"format":1,"name":"A","symbol":"","color":"","code":"nothing"}"#) == "There's no app in that file.")
    #expect(problem(String(repeating: "a", count: Parcel.limit + 1)) == "That app is too big to open.")

    // Numbers that would run off the end of the clay, and a name that would fill the screen.
    var pot = Pot.thrown(1)
    pot.radii.removeLast()
    let odd = try Parcel(JSONEncoder().encode(Parcel(name: "A\n" + String(repeating: "b", count: 500), symbol: "", color: "", code: counter, choice: .pot, pot: pot)))
    #expect(odd.pot == nil && odd.choice == nil && odd.name.count == 60 && !odd.name.contains("\n"))
    pot = Pot.thrown(1); pot.radii[3] = .greatestFiniteMagnitude
    #expect(!pot.isSound && Pot.thrown(1).isSound && Pot.thrown(0).isSound)

    let library = library()
    await #expect(throws: Problem.self) { try await library.install(Parcel(name: "A", symbol: "", color: "", code: "app({ name: \"A\", view: () => nope })")) }
    #expect(library.apps.isEmpty)
  }

  @Test func theFileIsNamedAfterTheApp() async throws {
    try Shared.library.add(.init(code: counter, note: "", checked: await Checker.check(code: counter, state: nil)), to: "sent", request: "a counter")
    defer { Shared.library.delete("sent") }
    let file = try await Package(id: "sent", name: "Ins/outs: a list").file()
    #expect(file.lastPathComponent == "Ins outs  a list.wheel")
    #expect(try Parcel(Data(contentsOf: file)).code == counter)
  }
}
