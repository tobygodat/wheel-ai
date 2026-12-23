import Foundation
import JavaScriptCore
import Synchronization

/// What a mini app may ask the phone to do. Everything else is out of its reach.
nonisolated struct Host: Sendable {
  /// What `me()` gives: this phone's own name in this app.
  var me = "me"
  var fail: @Sendable (Problem) -> Void = { _ in }
  var haptic: @Sendable (String) -> Void = { _ in }
  var copy: @Sendable (String) -> Void = { _ in }
  var share: @Sendable (String) -> Void = { _ in }
  var back: @Sendable () -> Void = {}
  /// Title, message, button ("" for a plain notice), destructive, and a callback id.
  var ask: @Sendable (String, String, String, Bool, Int?) -> Void = { _, _, _, _, _ in }
  var get: @Sendable (String, Int) -> Void = { _, _ in }
  /// Connector, tool, arguments as JSON text, and a callback id.
  var tool: @Sendable (String, String, String, Int) -> Void = { _, _, _, _ in }
  /// Another app's id, and a callback id.
  var other: @Sendable (String, Int) -> Void = { _, _ in }
  var open: @Sendable (String) -> Void = { _ in }
  var timer: @Sendable (Int, Double, Bool) -> Void = { _, _, _ in }
  var cancel: @Sendable (Int) -> Void = { _ in }
}

/// JavaScript on its own thread.
///
/// Calls are synchronous so a tap is on screen in the same frame. Generated code can loop forever,
/// and iOS has no public way to stop JavaScriptCore, so the caller waits only up to a deadline and
/// then gives up on this context for good.
///
/// `@unchecked Sendable`: everything but `queue` and `stuck` is touched only on `queue`.
nonisolated class Script: @unchecked Sendable {
  private let queue = DispatchQueue(label: "wheel.engine", qos: .userInteractive)
  private let stuck = Mutex(false)
  private(set) var context: JSContext!
  private var thrown: Problem?

  init() throws {
    try run(within: 3) { [self] in
      context = JSContext()
      context.exceptionHandler = { [unowned self] _, error in
        guard thrown == nil, let error else { return }
        thrown = Problem(message: error.toString() ?? "Unknown error", line: Int(error.forProperty("line")?.toInt32() ?? 0))
      }
    }
  }

  static func resource(_ name: String) -> String { try! String(contentsOf: Bundle.main.url(forResource: name, withExtension: "js")!, encoding: .utf8) }

  /// True once a script has run too long. This one won't answer again.
  var isStuck: Bool { stuck.withLock { $0 } }

  static let hung = Problem(message: "The app stopped responding. Look for a loop that never ends.")

  func run<T: Sendable>(within limit: Double, _ body: @escaping @Sendable () -> T) throws -> T {
    if isStuck { throw Self.hung }
    // Outlives this call, because a stuck script may still try to write its result later.
    let cell = Box(nil as Result<T, Problem>?)
    let done = DispatchSemaphore(value: 0)
    queue.async { [self] in
      thrown = nil
      let value = body()
      cell.set(thrown.map(Result.failure) ?? .success(value))
      done.signal()
    }
    guard done.wait(timeout: .now() + limit) == .success, let result = cell.get() else {
      stuck.withLock { $0 = true }
      throw Self.hung
    }
    return try result.get()
  }
}

/// One mini app's code, with nothing but `prelude.js` around it.
nonisolated final class Engine: Script, @unchecked Sendable {
  private var wheel: JSValue!
  private var callbacks: [Int: JSValue] = [:]
  private var nextCallback = 0

  static let common = resource("common")
  static let prelude = "globalThis.__common = \(common);\n\(resource("prelude"))"

  init(code: String, host: Host) throws {
    try super.init()
    try run(within: 3) { [self] in
      install(host)
      context.evaluateScript(Self.prelude)
      wheel = context.objectForKeyedSubscript("__wheel")
      context.globalObject.deleteProperty("__wheel")
      context.evaluateScript(Source(code).script, withSourceURL: URL(string: "app.js"))
    }
  }

  func start(state: String?) throws -> Commit { try commit("start", [state ?? NSNull()], within: 3) }
  func redraw() throws -> Commit { try commit("render", []) }
  /// The library's line and the reminders for this data, without opening the app.
  func glance(state: String?) throws -> Glance { try decode(text("glance", [state ?? NSNull()])) }
  /// This data the way the code has it once it's loaded, for another app to read.
  func data(state: String?) throws -> String { try text("data", [state ?? NSNull()]) }
  /// Works in what another phone did since `base`. `winning` says whether its side counts where both changed the same thing.
  func merge(_ state: String, since base: String, winning: Bool) throws -> Commit { try commit("merge", [state, base, winning]) }
  /// Two sets of changes to the same data as one. The first counts where both changed the same thing.
  func mix(_ first: String, _ second: String, since base: String) throws -> String { try text("mix", [first, second, base]) }
  func call(_ id: String, _ arg: JSON? = nil) throws -> Commit { try commit("call", arg.map { [id, $0.text] } ?? [id]) }
  func fire(_ timer: Int) throws -> Commit { try commit("fire", [timer]) }
  func navigate(_ ids: [String]) throws -> Commit { try commit("navigate", [JSON.array(ids.map(JSON.string)).text]) }
  func info() throws -> JSON { try decode(text("info", [])) }
  /// What a page that was brought in has kept.
  func saved(_ name: String) throws -> JSON { try decode(text("saved", [name])) }
  func rehearse() throws -> Rehearsal { try decode(text("rehearse", [], within: 6)) }
  /// Goes back to a page the rehearsal found, by its place in `Rehearsal.pages`.
  func visit(_ page: Int) throws -> Commit { try commit("visit", [page]) }
  /// Goes back to a screen the rehearsal opened, by its place in `Rehearsal.screens` counted from 1. 0 is the first screen.
  func reopen(_ screen: Int) throws -> Commit { try commit("reopen", [screen]) }
  /// Data the agent made up to show the app in use, if it did.
  func sample() throws -> String? { let text = try text("sample", []); return text == "null" || text.isEmpty ? nil : text }
  func frame(_ id: String, _ size: CGSize, _ time: Double) throws -> [Stroke] {
    try decode(text("frame", [id, size.width, size.height, time], within: 0.5))
  }

  /// Answers a `get`, `tool` or `confirm`, then redraws. `ok` picks which of the pair to call.
  func answer(_ id: Int, ok: Bool, _ value: String = "") throws -> Commit {
    try run(within: 2) { [self] in
      let pair = [callbacks.removeValue(forKey: id * 2), callbacks.removeValue(forKey: id * 2 + 1)]
      _ = pair[ok ? 0 : 1]?.call(withArguments: [value])
    }
    return try redraw()
  }

  private func commit(_ method: String, _ args: [any Sendable], within limit: Double = 2) throws -> Commit {
    try decode(text(method, args, within: limit))
  }

  private func text(_ method: String, _ args: [any Sendable], within limit: Double = 2) throws -> String {
    try run(within: limit) { [self] in wheel.invokeMethod(method, withArguments: args)?.toString() ?? "" }
  }

  private func decode<T: Decodable>(_ text: String) throws -> T {
    do { return try JSONDecoder().decode(T.self, from: Data(text.utf8)) }
    catch { throw Problem(message: "The app returned something that can't be drawn.") }
  }

  private func keep(_ yes: JSValue?, _ no: JSValue? = nil) -> Int {
    nextCallback += 1
    callbacks[nextCallback * 2] = yes
    callbacks[nextCallback * 2 + 1] = no
    return nextCallback
  }

  private func install(_ host: Host) {
    let fail: @convention(block) (String, Int) -> Void = { host.fail(Problem(message: $0, line: $1)) }
    let haptic: @convention(block) (String) -> Void = { host.haptic($0) }
    let copy: @convention(block) (String) -> Void = { host.copy($0) }
    let share: @convention(block) (String) -> Void = { host.share($0) }
    let back: @convention(block) () -> Void = { host.back() }
    let ask: @convention(block) (String, String, String, Bool, JSValue) -> Void = { [unowned self] title, message, action, destructive, fn in
      host.ask(title, message, action, destructive, fn.isObject ? keep(fn) : nil)
    }
    let get: @convention(block) (String, JSValue, JSValue) -> Void = { [unowned self] url, yes, no in host.get(url, keep(yes, no)) }
    let tool: @convention(block) (String, String, String, JSValue, JSValue) -> Void = { [unowned self] connector, name, arguments, yes, no in
      host.tool(connector, name, arguments, keep(yes, no))
    }
    let other: @convention(block) (String, JSValue, JSValue) -> Void = { [unowned self] id, yes, no in host.other(id, keep(yes, no)) }
    let open: @convention(block) (String) -> Void = { host.open($0) }
    let timer: @convention(block) (Int, Double, Bool) -> Void = { host.timer($0, $1, $2) }
    let cancel: @convention(block) (Int) -> Void = { host.cancel($0) }
    let object = JSValue(newObjectIn: context)!
    let entries: [String: Any] = ["fail": fail, "haptic": haptic, "copy": copy, "share": share, "back": back, "ask": ask, "get": get, "tool": tool, "other": other, "open": open, "timer": timer, "cancel": cancel, "me": host.me]
    for (name, block) in entries { object.setObject(block, forKeyedSubscript: name as NSString) }
    context.setObject(object, forKeyedSubscript: "__host" as NSString)
  }
}

private nonisolated final class Box<T: Sendable>: Sendable {
  private let value: Mutex<T>
  init(_ first: T) { value = Mutex(first) }
  func set(_ new: T) { value.withLock { $0 = new } }
  func get() -> T { value.withLock { $0 } }
}

/// One drawing step recorded by a `Canvas`.
nonisolated struct Stroke: Decodable, Sendable {
  var op: String
  var at: [Double]
  var fill: JSON?
  var stroke: JSON?
  var width: Double
  var opacity: Double
  var text: String?
  var weight: String?
  var closed: Bool?
}
