import Synchronization
import UIKit

/// What came out of trying new code.
nonisolated struct Checked: Sendable {
  var name = "", symbol = "", color = ""
  var problems: [String] = []
  /// What looks wrong but may be meant. Worth telling the agent once.
  var doubts: [String] = []
  /// What its pages sent when their controls were used.
  var sent: [Touch] = []
  /// The app as it was tried, ready to have its picture taken: the first time it's opened, and in use if there was data for that.
  var fresh: Tour?, used: Tour?
}

/// An app that has been opened and looked through, with a way back to every kind of screen it has.
nonisolated struct Tour: Sendable { var engine: Engine; var screens: [String] }

/// Something a page sent the script, and the data that page was showing.
nonisolated struct Touch: Encodable, Sendable { var page: String; var event: String; var value: JSON; var data: JSON }

/// Runs new code out of sight before anyone sees it. What goes wrong here goes back to the agent.
nonisolated enum Checker {
  /// What a rehearsal can use in place of the real services.
  struct Props: Sendable {
    var connectors: [Connector] = []
    var results: [Look] = []
    /// Made-up data for each of the person's other apps that the code reads, by id.
    var apps: [String: String] = [:]

    /// The real result closest to what was asked: same tool, most arguments in common.
    func result(_ tool: String, _ arguments: JSON) -> String? {
      var wanted: [String: JSON] = [:]
      if case .object(let fields) = arguments { wanted = fields }
      let ranked = results.filter { $0.tool == tool }.map { look in (look.text, wanted.count(where: { look.arguments[$0.key] == $0.value })) }
      return ranked.max { $0.1 < $1.1 }?.0
    }
  }

  /// Something the agent looked at while making the app, as "linear/list_issues".
  struct Look: Encodable, Sendable { var tool: String; var arguments: JSON; var text: String }

  /// Once as a stranger would open it, and once in use: with the data already on the phone, or the agent's sample if there is none.
  /// Then for a month. `alone` leaves out all but the first, for code that has been through this before.
  @concurrent static func check(code: String, state: String?, props: Props = Props(), alone: Bool = false) async -> Checked {
    async let used = alone ? nil : attempt(code, inUse: state, props)
    var result = await attempt(code, state: nil, props)
    // What goes wrong both times is worth saying once.
    if let used = await used {
      result.used = used.fresh
      result.sent += used.sent
      result.problems += used.problems.filter { !result.problems.contains($0) }.map { "With \(state == nil ? "your sample" : "the person's saved") data: " + $0 }
    }
    if result.name.isEmpty && result.problems.isEmpty { result.problems.append("app({...}) needs a name.") }
    guard !alone, result.fresh != nil, !Source(code).isWeb, !result.problems.contains(where: { $0.contains(Script.hung.message) }) else { return result }
    // Trying each control once has already found some of what a month does.
    for finding in await Month.live(code: code, state: state, props: props, sent: result.sent) where !result.problems.contains(where: { $0.contains(finding.cause) }) {
      if finding.sure { result.problems.append(finding.told) } else { result.doubts.append(finding.told) }
    }
    return result
  }

  @concurrent private static func attempt(_ code: String, inUse state: String?, _ props: Props) async -> Checked? {
    do {
      guard let state = try state ?? sample(of: code) else { return nil }
      return await attempt(code, state: state, props)
    } catch { return Checked(problems: [error.localizedDescription]) }
  }

  /// An app that doesn't load has no sample either, and says why when it's tried.
  private static func sample(of code: String) throws -> String? {
    guard let engine = try? Engine(code: code, host: Host()) else { return nil }
    return try engine.sample()
  }

  @concurrent private static func attempt(_ code: String, state: String?, _ props: Props) async -> Checked {
    var result = Checked()
    let desk = Desk(props)
    do {
      let engine = try Engine(code: code, host: desk.host)
      let first = try engine.start(state: state)
      let info = try engine.info()
      result.name = info["name"]?.string ?? ""
      result.symbol = info["symbol"]?.string ?? ""
      result.color = info["color"]?.string ?? ""
      try desk.answer(engine)
      let rehearsal = try engine.rehearse()
      result.fresh = Tour(engine: engine, screens: rehearsal.screens)
      let pages = rehearsal.pages.isEmpty ? [] : await PageCheck.problems(rehearsal.pages, code: code, engine: engine, sent: &result.sent) { try desk.answer(engine) }
      result.problems = rehearsal.problems + desk.complaints + pages
      if state == nil { result.problems += Theme(info["theme"]).problems + symbolProblems(in: first, icon: result.symbol) + offlineProblems(code) }
    } catch { result.problems.append(error.localizedDescription) }
    var seen = Set<String>()
    result.problems = result.problems.filter { seen.insert($0).inserted }
    return result
  }

  /// Opens the app with every connection failing. It should say so, not fall over.
  private static func offlineProblems(_ code: String) -> [String] {
    let desk = Desk(Props())
    do {
      let engine = try Engine(code: code, host: desk.host)
      _ = try engine.start(state: nil)
      guard var call = desk.next() else { return [] }
      for _ in 0..<10 {
        _ = try engine.answer(call.id, ok: false, "The connection dropped.")
        guard let another = desk.next() else { break }
        call = another
      }
      return desk.failures.map { "When a connection fails as the app opens: \($0). Catch it and say so on screen." }
    } catch { return ["When a connection fails as the app opens: \(error.localizedDescription)"] }
  }

  private static func symbolProblems(in commit: Commit, icon: String) -> [String] {
    var names: Set<String> = [icon]
    func walk(_ node: Node) {
      if let name = node.string("symbol") { names.insert(name) }
      node.kids.forEach(walk)
      node.slots.values.joined().forEach(walk)
    }
    walk(commit.tree)
    return names.filter { !$0.isEmpty && UIImage(systemName: $0) == nil }.sorted().map { "\"\($0)\" is not an SF Symbol. Pick one that exists." }
  }

  /// Stands in for the phone: notes what the app asks for and answers with real results where there are some.
  private final class Desk: Sendable {
    struct Call: Sendable { var id: Int; var tool = ""; var arguments = JSON.null }
    private let props: Props
    private let calls = Mutex<[Call]>([])
    private let wrong = Mutex<(uses: [String], failures: [String])>(([], []))
    init(_ props: Props) { self.props = props }

    var host: Host {
      Host(fail: { problem in self.wrong.withLock { $0.failures.append(problem.localizedDescription) } },
           get: { _, id in self.calls.withLock { $0.append(Call(id: id)) } },
           tool: { connector, name, arguments, id in
             let arguments = (try? JSONDecoder().decode(JSON.self, from: Data(arguments.utf8))) ?? .null
             if let complaint = self.complaint(connector, name, arguments) { self.wrong.withLock { $0.uses.append(complaint) } }
             self.calls.withLock { $0.append(Call(id: id, tool: "\(connector)/\(name)", arguments: arguments)) }
           },
           other: { app, id in
             if self.props.apps[app] == nil { self.wrong.withLock { $0.uses.append("There's no other app with the id \"\(app)\".") } }
             self.calls.withLock { $0.append(Call(id: id, tool: AppRecord.reading(app))) }
           })
    }

    var failures: [String] { wrong.withLock { $0.failures } }
    var complaints: [String] { wrong.withLock { $0.uses + $0.failures } }
    func next() -> Call? { calls.withLock { $0.isEmpty ? nil : $0.removeFirst() } }

    /// One answer can lead to the next question, so this carries on until there are none, within reason.
    func answer(_ engine: Engine) throws {
      for _ in 0..<40 {
        guard let call = next() else { return }
        if let result = AppRecord.app(call.tool).map({ props.apps[$0] }) ?? props.result(call.tool, call.arguments) { _ = try engine.answer(call.id, ok: true, result) }
      }
    }

    private func complaint(_ id: String, _ name: String, _ arguments: JSON) -> String? {
      guard let connector = props.connectors.first(where: { $0.id == id }) else { return "Nothing called \"\(id)\" is connected." }
      guard let tool = connector.tools.first(where: { $0.name == name }) else { return "\(connector.name) has no tool called \(name)." }
      return tool.complaint(about: arguments)
    }
  }
}
