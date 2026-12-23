import Foundation
import Testing
@testable import Wheel

/// Never answers until it's told to, and then always with the same app.
private nonisolated final class Waiter: Agent, @unchecked Sendable {
  let company = "Test", sees = false, answer: String
  var isOpen: Bool, heard: [String] = []
  @MainActor init(open: Bool = false) { isOpen = open; answer = "Done.\n\n```js\n\(counter.replacing("(await get(\"https://example.com/n.json\")).n", with: "9"))\n```" }
  func reply(system: String, messages: [Message]) -> AsyncThrowingStream<Piece, Error> {
    heard.append(messages[0].text)
    return AsyncThrowingStream { out in
      let task = Task {
        while !self.isOpen, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
        out.yield(.text(self.answer)); out.yield(.finished(raw: nil)); out.finish()
      }
      out.onTermination = { _ in task.cancel() }
    }
  }
}

struct RequestTests {
  private let root = URL.temporaryDirectory.appending(path: "Apps \(UUID().uuidString)")
  private func order(_ id: String) -> Bool { FileManager.default.fileExists(atPath: root.appending(path: "\(id)/request.json").path) }
  private func one(_ library: Library, _ id: String = "a") async throws {
    try library.add(.init(code: counter, note: "", checked: await Checker.check(code: counter, state: nil)), to: id, request: "a counter")
  }

  /// Making another library from the same folder is what happens when wheel.ai is quit and opened again.
  @Test func aNewAppIsStartedAgainAfterQuitting() async throws {
    let library = Library(root: root), id = library.make("a counter", with: Waiter())
    var hidden = Arrangement()
    hidden.parts["Add"] = .init(hidden: true)
    library.keep(hidden, for: id)
    library.ask(id, "make it blue", with: Waiter())

    let later = Library(root: root), agent = Waiter(open: true), job = try #require(later.jobs[id])
    #expect(later.apps.isEmpty && job.request == "a counter" && job.isNew && job.isCut && job.error == nil && agent.heard.isEmpty)
    later.resume(with: agent)
    try await until(within: 20) { later.jobs.isEmpty }
    #expect(agent.heard.count == 2 && agent.heard[0] == "a counter" && agent.heard[1].hasSuffix("make it blue"))
    #expect(later[id]?.versions.map(\.request) == ["a counter", "make it blue"])
    #expect(later[id]?.arrangement?.parts["Add"]?.hidden == true)
    #expect(!order(id))
  }

  @Test func aChangeIsStartedAgainWithWhatItWasAbout() async throws {
    let library = Library(root: root), view = Picture(title: "Now", jpeg: Data([1, 2]))
    try await one(library)
    library.change("a", "fix it", problem: Problem(message: "x is undefined", line: 3), view: view, with: Waiter())
    let later = Library(root: root), agent = Waiter(open: true)
    #expect(later.jobs["a"]?.isNew == false && later["a"]?.versions.count == 1)
    later.resume(with: agent)
    try await until(within: 20) { later.jobs.isEmpty }
    #expect(agent.heard[0].contains("x is undefined (line 3)") && agent.heard[0].contains("The picture is what") == false && agent.heard[0].contains("can't be sent to you"))
    #expect(later["a"]?.versions.map(\.request) == ["a counter", "fix it"] && !order("a"))
  }

  @Test func itStopsStartingAgainAfterTwoTries() throws {
    var library = Library(root: root)
    let id = library.make("a counter", with: Waiter())
    for _ in 0..<2 {
      library = Library(root: root)
      library.resume(with: Waiter())
      #expect(library.jobs[id]?.error == nil && library.jobs[id]?.isCut == false)
    }
    library = Library(root: root)
    let agent = Waiter()
    library.resume(with: agent)
    #expect(library.jobs[id]?.error?.contains("was closed") == true && agent.heard.isEmpty)
    library.resume(with: agent)
    #expect(agent.heard.isEmpty)
    // Asking again by hand starts the count over.
    library.retry(try #require(library.jobs[id]), with: agent)
    #expect(library.jobs[id]?.error == nil)
    #expect(Library(root: root).jobs[id]?.isCut == true)
  }

  /// Someone who keeps going to look at something else isn't a reason to give up.
  @Test func leavingDoesNotCount() throws {
    var library = Library(root: root)
    let id = library.make("a counter", with: Waiter())
    for step in 0..<6 {
      library.pause(try #require(library.jobs[id]))
      #expect(library.jobs[id]?.isCut == true)
      // iOS may quit it while it's away, too.
      if step.isMultiple(of: 2) { library = Library(root: root) }
      library.resume(with: Waiter())
      #expect(library.jobs[id]?.error == nil && library.jobs[id]?.isCut == false)
    }
  }

  @Test func nobodyToAskIsSaid() throws {
    let library = Library(root: root), id = library.make("a counter", with: Waiter()), later = Library(root: root)
    later.resume(with: nil)
    #expect(later.jobs[id]?.error?.contains("was closed") == true)
  }

  @Test func whatIsStoppedOrDoneStaysThatWay() async throws {
    let library = Library(root: root), id = library.make("a counter", with: Waiter())
    #expect(order(id))
    library.cancel(id)
    try await one(library)
    library.change("a", "bigger", with: Waiter())
    #expect(order("a"))
    library.cancel("a")
    #expect(!order("a") && library.code("a", 1) == counter)
    library.change("a", "bigger", with: Waiter(open: true))
    try await until(within: 20) { library.jobs.isEmpty }
    #expect(!order("a") && Library(root: root).jobs.isEmpty && Library(root: root).apps.count == 1)
  }
}
