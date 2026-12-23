import Foundation
import OSLog

/// Where an app came from, if an agent sent it here from somewhere else.
nonisolated struct Origin: Codable, Hashable, Sendable {
  /// What the agent is called: "Claude".
  var agent: String
  /// What the agent calls the page, for finding the app when a newer one comes. Nil once they've gone separate ways.
  var page: String?
  /// The server's number for the one that came last. A newer one has a higher number.
  var seq: Int
  /// The version that came from there last. If the app is on another one, somebody has changed it here.
  var landed: Int
}

/// Collects the pages the person's agents make elsewhere. They wait on a small server until this phone comes for them,
/// because those agents run in places that can't reach a phone. Nothing is sent anywhere until the first agent is added.
@Observable final class Mailbox {
  nonisolated struct Sender: Codable, Identifiable, Hashable, Sendable { var id: String, name: String, used: Double? }
  nonisolated struct Page: Codable, Hashable, Sendable {
    var sender: String, id: String, title: String, kind: String, seq: Int, size: Int
    var name: String { sender + "/" + id }
  }
  private nonisolated struct News: Codable { var senders: [Sender], pages: [Page] }
  /// What to type in for an agent: a code to sign in with, or a token for one that can't.
  nonisolated struct Pass: Codable, Sendable { var id: String, code: String?, token: String? }
  nonisolated struct Failure: Codable, Hashable, Identifiable, Sendable { var title: String, agent: String, reason: String, id = UUID() }

  static let server = URL(string: "https://wheel-ai.tobygodat.workers.dev")!

  private(set) var senders: [Sender]
  /// The page being put in right now.
  private(set) var arriving: Page?
  /// Pages that wouldn't open. They're gone from the server too.
  private(set) var failures: [Failure]

  let base: URL
  @ObservationIgnored private let web: URLSession
  @ObservationIgnored private let account: String
  @ObservationIgnored private let shelf: UserDefaults
  @ObservationIgnored private var working: Task<Void, Never>?
  /// How often each version of a page has failed, and the ones to leave alone until wheel.ai is opened again.
  @ObservationIgnored private var tries: [String: Int]
  @ObservationIgnored private var resting: Set<String> = []
  private let log = Logger(subsystem: "com.tobygodat.wheel", category: "mailbox")

  init(base: URL? = nil, web: URLSession = Web.session, account: String = "mailbox", shelf: UserDefaults = .standard) {
    #if DEBUG
    let here = UserDefaults.standard.string(forKey: "mailbox.server").flatMap(URL.init)
    #else
    let here: URL? = nil
    #endif
    (self.base, self.web, self.account, self.shelf) = (base ?? here ?? Self.server, web, account, shelf)
    let read = { (name: String) in shelf.data(forKey: "mailbox." + name) }
    senders = read("senders").flatMap { try? JSONDecoder().decode([Sender].self, from: $0) } ?? []
    failures = read("failures").flatMap { try? JSONDecoder().decode([Failure].self, from: $0) } ?? []
    tries = read("tries").flatMap { try? JSONDecoder().decode([String: Int].self, from: $0) } ?? [:]
  }

  /// The address agents sign in to.
  var address: String { base.appending(path: "mcp").absoluteString }

  // MARK: Agents

  /// Makes room for one more agent. It isn't on the list until it has used its code.
  func add(_ name: String, token: Bool = false) async throws -> Pass {
    if key == nil {
      let new = WebForm.random()
      Keychain.write(account, Data(new.utf8))
      // Losing it later would leave the agents connected to an inbox nobody can open.
      guard key == new else { throw Problem(message: "This phone couldn't keep the key for it. Try again.") }
    }
    let pass = try JSONDecoder().decode(Pass.self, from: try await ask("POST", ["senders"], body: .object(["name": .string(name), "token": .bool(token)])))
    if token { _ = try? await look() }
    return pass
  }

  func remove(_ sender: Sender) async throws {
    _ = try await ask("DELETE", ["senders", sender.id])
    senders.removeAll { $0.id == sender.id }
    keep()
  }

  func clearFailures() { failures = []; keep() }

  /// Finds out which agents are connected, without fetching anything.
  @discardableResult func look() async throws -> [Page] {
    guard key != nil else { return [] }
    let news = try JSONDecoder().decode(News.self, from: try await ask("GET", []))
    if news.senders != senders { senders = news.senders; keep() }
    return news.pages
  }

  // MARK: Pages

  /// The name its app is filed under.
  func maker(of page: Page) -> String? { senders.first { $0.id == page.sender }.map { Way.filed($0.name) } }

  /// Lets pages that failed be tried again.
  func wake() { resting = [] }

  /// Puts whatever is waiting into the library, one at a time. Asking again while it's busy just waits for it.
  func collect(into library: Library) async {
    if working == nil {
      working = Task {
        await fetch(into: library)
        (working, arriving) = (nil, nil)
      }
    }
    await working?.value
  }

  private func fetch(into library: Library) async {
    guard let pages = try? await look() else { return }
    for var page in pages where !resting.contains(mark(page)) {
      defer { arriving = nil }
      let agent = maker(of: page) ?? "Your agent"
      do {
        if library.wants(page.name), !library.has(page: page.name, seq: page.seq) {
          guard !library.isBusy(page: page.name) else { continue }
          arriving = page
          let (data, response) = try await answer("GET", ["pages", page.sender, page.id])
          // A newer one may have come since the list did.
          if let seq = response.value(forHTTPHeaderField: "Page-Seq").flatMap(Int.init), let kind = response.value(forHTTPHeaderField: "Page-Kind") { (page.seq, page.kind) = (seq, kind) }
          guard try await library.receive(try await Self.open(data, page), page: page.name, seq: page.seq, from: agent) else { continue }
        }
        _ = try await ask("DELETE", ["pages", page.sender, page.id], [.init(name: "seq", value: String(page.seq))])
        tries[mark(page)] = nil
      } catch let problem as Problem {
        // It could be a library that didn't load just then, so it gets a few chances, on different days or at least different visits.
        log.error("\(page.name) didn't open: \(problem.message)")
        resting.insert(mark(page))
        tries[mark(page), default: 0] += 1
        guard tries[mark(page)]! >= 3 else { continue }
        guard (try? await ask("DELETE", ["pages", page.sender, page.id], [.init(name: "seq", value: String(page.seq))])) != nil else { continue }
        tries[mark(page)] = nil
        failures = Array(([Failure(title: page.title, agent: agent, reason: problem.message)] + failures).prefix(10))
      } catch {
        // No connection, or the server is having trouble. The rest can wait too.
        log.error("Fetching \(page.name) stopped: \(error.localizedDescription)")
        break
      }
    }
    keep()
  }

  private func mark(_ page: Page) -> String { "\(page.name)#\(page.seq)" }

  @concurrent private static func open(_ data: Data, _ page: Page) async throws -> Crate {
    // The title stands in for the name of a file, for pages that don't say what they're called.
    let name = page.title + ".html"
    switch page.kind {
    case "zip": return Crate(name: name, files: try Unzip.files(in: data)).tidied()
    case "files":
      struct Bundle: Decodable { var files: [String: Data] }
      guard let bundle = try? JSONDecoder().decode(Bundle.self, from: data) else { throw Problem(message: "It didn't arrive in one piece.") }
      return Crate(name: name, files: bundle.files).tidied()
    default:
      guard let crate = Crate(pasted: String(decoding: data, as: UTF8.self)) else { throw Problem(message: "It isn't a whole page or a React component.") }
      return Crate(name: name, files: crate.files)
    }
  }

  // MARK: The server

  private struct Trouble: LocalizedError { var errorDescription: String? }
  private var key: String? { Keychain.read(account).map { String(decoding: $0, as: UTF8.self) } }

  private func ask(_ method: String, _ path: [String], _ query: [URLQueryItem] = [], body: JSON? = nil) async throws -> Data {
    try await answer(method, path, query, body: body).0
  }

  private func answer(_ method: String, _ path: [String], _ query: [URLQueryItem] = [], body: JSON? = nil) async throws -> (Data, HTTPURLResponse) {
    var url = path.reduce(base.appending(path: "inbox")) { $0.appending(component: $1) }
    if !query.isEmpty { url.append(queryItems: query) }
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
    request.httpMethod = method
    request.setValue("Bearer \(key ?? "")", forHTTPHeaderField: "Authorization")
    if let body { request.httpBody = Data(body.text.utf8); request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
    let (data, response): (Data, URLResponse)
    do { (data, response) = try await web.data(for: request) } catch is CancellationError { throw CancellationError() } catch { throw Trouble(errorDescription: "There's no connection to wheel.ai's server. Try again in a moment.") }
    guard let response = response as? HTTPURLResponse, response.statusCode == 200 else {
      throw Trouble(errorDescription: (try? JSONDecoder().decode(JSON.self, from: data))?["error"]?.string ?? "wheel.ai's server isn't working right now. Try again in a moment.")
    }
    return (data, response)
  }

  private func keep() {
    for (name, data) in [("senders", try? JSONEncoder().encode(senders)), ("failures", try? JSONEncoder().encode(failures)), ("tries", try? JSONEncoder().encode(tries))] { shelf.set(data, forKey: "mailbox." + name) }
  }
}
