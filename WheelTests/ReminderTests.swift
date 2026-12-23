import Foundation
import Testing
@testable import Wheel

private let soon = Date.now.addingTimeInterval(86_400).timeIntervalSince1970 * 1000
private let bills = """
app({ name: "Bills", icon: { symbol: "calendar", color: "green" }, state: { bills: [] },
  reminders: (s) => s.bills.map((b) => ({ id: b, at: \(soon), title: `Pay ${b}` })),
  view: (s) => Screen("Bills", Button("Add rent", () => { s.bills.push("rent"); }), Button("Add phone", () => { s.bills.push("phone"); }), Button("Paid", () => { s.bills.shift(); })) })
"""

struct ReminderTests {
  // MARK: Dates

  private var calendar: Calendar { var it = Calendar(identifier: .gregorian); it.timeZone = TimeZone(identifier: "America/Chicago")!; return it }
  private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 9) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))! }
  private func reminder(_ date: Date, _ every: Reminder.Every? = nil) -> Reminder { Reminder(id: "a", at: date.timeIntervalSince1970 * 1000, title: "A", every: every) }

  @Test func oneInThePastIsOver() {
    #expect(reminder(at(2026, 12, 1)).slots(after: at(2026, 12, 22), in: calendar).isEmpty)
    #expect(reminder(at(2026, 12, 24)).slots(after: at(2026, 12, 22), in: calendar).map(\.next) == [at(2026, 12, 24)])
  }

  @Test(arguments: [(Reminder.Every.day, 23), (.week, 29), (.month, 1), (.year, 1)]) func repeatingOnesCarryOn(every: Reminder.Every, day: Int) throws {
    // First on Tuesday, December 1. It's now 9:30 on Tuesday the 22nd, so today's has gone.
    let slots = reminder(at(2026, 12, 1), every).slots(after: at(2026, 12, 22).addingTimeInterval(1800), in: calendar), slot = try #require(slots.first)
    #expect(slots.count == 1 && slot.repeats)
    #expect(calendar.component(.day, from: slot.next) == day)
    #expect(slot.parts.hour == 9 && slot.parts.minute == 0 && slot.parts.year == nil)
  }

  /// iOS would skip every month without a 31st.
  @Test func theLastOfTheMonthIsNeverSkipped() {
    let slots = reminder(at(2026, 12, 31), .month).slots(after: at(2027, 1, 5), in: calendar)
    #expect(slots.map(\.next) == [at(2027, 1, 31), at(2027, 2, 28), at(2027, 3, 31)])
    #expect(slots.allSatisfy { !$0.repeats })
  }

  /// iOS would start a yearly or monthly one at the next match, however far off its first time is.
  @Test func aRepeatWaitsForItsFirstTime() {
    let slots = reminder(at(2027, 3, 5), .month).slots(after: at(2026, 12, 22), in: calendar)
    #expect(slots.map(\.next) == [at(2027, 3, 5), at(2027, 4, 5), at(2027, 5, 5)])
  }

  @Test func theSoonestGetTheRoom() {
    func app(_ id: String, _ count: Int, from day: Double, on: Bool? = true) -> AppRecord {
      var app = AppRecord(id: id, name: id, symbol: "", color: "")
      app.reminders = (0..<count).map { Reminder(id: "\($0)", at: (Date.now.timeIntervalSince1970 + (day + Double($0)) * 86_400) * 1000, title: "\($0)") }
      app.reminding = on
      return app
    }
    let plan = Reminders.plan([app("late", 60, from: 30), app("soon", 20, from: 1), app("asked", 5, from: 1, on: nil), app("no", 5, from: 1, on: false)], now: .now)
    #expect(plan.count == 64)
    #expect(plan.count { $0.app == "soon" } == 20)
    #expect(Set(plan.map(\.app)) == ["soon", "late"])
  }

  // MARK: The script

  @Test func theListFollowsTheData() throws {
    var lists: [[String]] = []
    let app = MiniApp(code: bills, state: nil, tint: .green, remind: { lists.append($0.map(\.title)); return false })
    for button in ["Add rent", "Add phone", "Paid"] { app.send(try #require(app.tree).button(button), "tap") }
    #expect(lists == [[], ["Pay rent"], ["Pay rent", "Pay phone"], ["Pay phone"]])
  }

  @Test func timesCanBeWrittenOut() throws {
    var list: [Reminder] = []
    _ = MiniApp(code: #"app({ name: "A", reminders: () => [{ title: "Both", at: "2027-01-05 18:30", every: "week" }, null, { title: "Day", at: "2027-01-05" }, { title: "Broken", at: "soon" }], view: () => Screen("A", Text("Hi")) })"#,
                state: nil, tint: .green, remind: { list = $0; return false })
    let parts = list.map { Calendar.current.dateComponents([.month, .day, .hour, .minute], from: $0.date) }
    #expect(list.map(\.title) == ["Both", "Day"])
    #expect(parts == [DateComponents(month: 1, day: 5, hour: 18, minute: 30), DateComponents(month: 1, day: 5, hour: 9, minute: 0)])
    #expect(list.first?.every == .week)
  }

  @Test(arguments: [
    ("[{ title: 'Pay', at: 'soon' }]", "The reminder \"Pay\" needs a time"), ("[{ title: 'Pay', at: now() / 1000 }]", "needs a time"),
    ("[{ id: 'x', at: now() }]", "needs a title"), ("[{ title: 'Pay', at: now(), every: 'fortnight' }]", "needs `every`"), ("s.gone.map((x) => x)", "undefined"),
  ]) func theCheckCatches(list: String, clue: String) async {
    let checked = await Checker.check(code: "app({ name: \"A\", icon: { symbol: \"plus\" }, reminders: (s) => \(list), view: () => Screen(\"A\", Text(\"Hi\")) })", state: nil)
    #expect(checked.problems.contains { $0.contains(clue) }, "\(checked.problems)")
  }

  // MARK: The phone

  private final class Fake {
    var waiting: [String: String] = [:], added = 0, says = true
    var phone: Reminders.Phone {
      .init(allow: { self.says }, waiting: { Array(self.waiting.keys) }, add: { self.waiting[$0.id] = $0.reminder.title; self.added += 1 }, remove: { for id in $0 { self.waiting[id] = nil } })
    }
  }

  @Test func fromATapToThePhoneAndBack() async throws {
    let fake = Fake(), reminders = Reminders(phone: fake.phone), root = URL.temporaryDirectory.appending(path: "Reminders \(UUID().uuidString)")
    let library = Library(root: root, reminders: reminders)
    try library.add(Maker.Made(code: bills, note: "", checked: await Checker.check(code: bills, state: nil)), to: "abc", request: "bills")
    let app = try #require(library.open("abc"))
    #expect(app.question == nil)
    func tap(_ name: String) async throws { app.send(try #require(app.tree).button(name), "tap"); await reminders.settled() }

    try await tap("Add rent")
    let question = try #require(app.question)
    #expect(question.title == "Let this app remind you?" && question.message.contains("Pay rent"))
    #expect(fake.waiting.isEmpty)
    app.answer(question, yes: true)
    try await until { library["abc"]?.reminding == true }
    await reminders.settled()
    #expect(Array(fake.waiting.values) == ["Pay rent"])

    try await tap("Add phone")
    #expect(app.question == nil)
    #expect(Set(fake.waiting.values) == ["Pay rent", "Pay phone"])
    // The one that was there already stays as it is.
    #expect(fake.added == 2)
    try await tap("Paid")
    #expect(Array(fake.waiting.values) == ["Pay phone"])

    await library.remind(false, for: "abc"); await reminders.settled()
    #expect(fake.waiting.isEmpty)
    await library.remind(true, for: "abc"); await reminders.settled()
    #expect(fake.waiting.count == 1)
    library.delete("abc"); await reminders.settled()
    #expect(fake.waiting.isEmpty)
  }

  @Test func aNoFromIOSIsExplained() async throws {
    let fake = Fake(), root = URL.temporaryDirectory.appending(path: "Reminders \(UUID().uuidString)")
    fake.says = false
    let library = Library(root: root, reminders: Reminders(phone: fake.phone))
    try library.add(Maker.Made(code: bills, note: "", checked: await Checker.check(code: bills, state: nil)), to: "abc", request: "bills")
    let app = try #require(library.open("abc"))
    app.send(try #require(app.tree).button("Add rent"), "tap")
    app.answer(try #require(app.question), yes: true)
    try await until { app.question != nil }
    #expect(app.question?.title == "Notifications are off")
    #expect(library["abc"]?.reminding == false)
    library.delete("abc")
  }
}
