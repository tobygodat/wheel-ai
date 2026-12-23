import Foundation
import JavaScriptCore
import Synchronization

/// A month of use in a second or so. `month.js` plays the person and the clock.
nonisolated enum Month {
  struct Finding: Decodable, Sendable {
    /// False for something that might be meant, such as a button that does nothing.
    var sure: Bool
    var what: String
    /// The part of it that's the same however it was come across.
    var cause: String
    var day = 1
    /// Which of the pretend people it happened to, if there was more than one.
    var whose = ""
    /// The last few things they did.
    var trail: [String] = []

    static let arrow = " › "
    var told: String {
      let found = trail.isEmpty ? "" : " Found on day \(day) of pretend use\(whose.isEmpty ? "" : " \(whose)"), after: \(trail.joined(separator: Self.arrow))"
      return what + (what.hasSuffix(".") ? "" : ".") + found
    }
    /// What went wrong, when, and each step before it. Nil for a problem that wasn't found this way.
    static func parts(of told: String) -> (what: String, when: String, steps: [String])? {
      guard let when = told.matches(of: #/ Found on day \d+ of pretend use[^,"]*, after: /#).last else { return nil }
      return (String(told[..<when.range.lowerBound]), String(when.output), told[when.range.upperBound...].components(separatedBy: arrow))
    }
  }

  /// Stops after `seconds` wherever it has got to, so a slow app gets fewer days. `sent` is what the app's pages are known to send it.
  @concurrent static func live(code: String, state: String?, props: Checker.Props = .init(), sent: [Touch] = [], seconds: Double = 3) async -> [Finding] {
    let doing = Mutex("{}"), noted = Mutex("[]"), end = ContinuousClock.now + .seconds(seconds)
    let source = Source(code)
    do {
      let person = try Person(.init(prelude: Engine.prelude, code: source.script, pages: source.pages.values.joined(separator: "\n"), saved: state, looks: props.results, apps: props.apps, sent: sent)) { step in doing.withLock { $0 = step } } noted: { all in noted.withLock { $0 = all } }
      while ContinuousClock.now < end, !Task.isCancelled, try person.turn() {}
      return try person.report()
    } catch {
      // A stuck script can't be asked for its report, but it said what it found on the way.
      let before = noted.withLock { $0 }, last = doing.withLock { $0 }, what = error.localizedDescription
      var hang = (try? JSONDecoder().decode(Finding.self, from: Data(last.utf8))) ?? Finding(sure: true, what: "", cause: "")
      hang.what = what; hang.cause = what
      return ((try? findings(before)) ?? []) + [hang]
    }
  }

  private static func findings(_ text: String) throws -> [Finding] { try JSONDecoder().decode([Finding].self, from: Data(text.utf8)) }

  private struct Given: Encodable { var prelude: String, code: String, pages: String, saved: String?, looks: [Checker.Look], apps: [String: String], sent: [Touch] }

  private final class Person: Script, @unchecked Sendable {
    private var month: JSValue!

    init(_ given: Given, doing: @escaping @Sendable (String) -> Void, noted: @escaping @Sendable (String) -> Void) throws {
      try super.init()
      let text = String(decoding: try JSONEncoder().encode(given), as: UTF8.self)
      try run(within: 3) { [self] in
        let does: @convention(block) (String) -> Void = { doing($0) }, notes: @convention(block) (String) -> Void = { noted($0) }
        let given = context.evaluateScript("JSON.parse")!.call(withArguments: [text])!
        given.setObject(does, forKeyedSubscript: "doing" as NSString)
        given.setObject(notes, forKeyedSubscript: "noted" as NSString)
        context.setObject(given, forKeyedSubscript: "__month" as NSString)
        month = context.evaluateScript(Script.resource("month"))
      }
    }

    /// False once the month is over. What takes longer than this never ends.
    func turn() throws -> Bool { try run(within: 5) { [self] in month.invokeMethod("turn", withArguments: [])?.toBool() ?? false } }
    func report() throws -> [Finding] {
      let text = try run(within: 2) { [self] in month.invokeMethod("report", withArguments: [])?.toString() ?? "[]" }
      return try findings(text)
    }
  }
}
