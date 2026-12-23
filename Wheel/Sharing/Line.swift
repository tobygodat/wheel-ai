import Foundation
import Network
import Synchronization

/// A place in an app that several phones use together.
nonisolated struct Seat: Codable, Hashable, Sendable {
  /// What phones find each other by, and what proves they were invited. Only the second is a secret.
  var room: String, key: Data
  /// True on the phone that shares the app. Everyone else goes by the data it has.
  var isHost: Bool

  static func new() -> Seat {
    var bytes = SystemRandomNumberGenerator()
    return Seat(room: UUID().uuidString.prefix(8).lowercased(), key: Data((0..<16).map { _ in UInt8.random(in: 0...255, using: &bytes) }), isHost: true)
  }
}

/// What the code on the first phone's screen says.
nonisolated struct Invite: Equatable, Sendable {
  var seat: Seat, name: String

  var url: URL {
    var parts = URLComponents()
    (parts.scheme, parts.host) = ("wheelai", "join")
    let key = seat.key.base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    parts.queryItems = [.init(name: "room", value: seat.room), .init(name: "key", value: key), .init(name: "name", value: name)]
    return parts.url!
  }

  init(_ seat: Seat, name: String) { self.seat = seat; self.name = name; self.seat.isHost = false }

  init?(_ url: URL) {
    guard url.scheme == "wheelai", url.host() == "join", let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
    func item(_ name: String) -> String? { items.first { $0.name == name }?.value }
    guard let room = item("room"), room.wholeMatch(of: /[0-9a-f]{8}/) != nil, var key = item("key")?.replacing("-", with: "+").replacing("_", with: "/") else { return nil }
    key += String(repeating: "=", count: (4 - key.count % 4) % 4)
    guard let key = Data(base64Encoded: key), key.count == 16 else { return nil }
    self.init(Seat(room: room, key: key, isHost: false), name: String((item("name") ?? "").split(whereSeparator: \.isNewline).joined(separator: " ").prefix(60)))
  }
}

/// What phones using an app together say to each other.
nonisolated enum Note: Codable, Sendable {
  /// From a guest, before anything else: its own name in this app, and a mark of the code it has. Without a name it only
  /// wants the app to start with.
  case hello(name: String?, code: String?)
  /// From the host: how things are now. `app` comes along if the guest has other code. `heard` is the number of the last
  /// thing from this guest that's in it. `here` is how many phones have the app open.
  case now(app: Parcel?, state: String, heard: Int, here: Int, isPrivate: Bool)
  /// From a guest: its data, the data from the host that it started from, and a mark of the code both go with.
  case did(number: Int, code: String, base: String, state: String, isPrivate: Bool)
  /// From the host: it isn't shared any more.
  case over
}

/// One connection to another phone. `inbox` ends when the other side goes away.
nonisolated protocol Line: AnyObject, Sendable {
  var inbox: AsyncStream<Note> { get }
  func send(_ note: Note)
  func close()
}

/// Finds phones on the same Wi-Fi, or nearby without any, and talks to the ones that have the key.
nonisolated enum Radio {
  enum Event: Sendable { case line(any Line), trouble(String?) }
  private static let type = "_wheelai._tcp", queue = DispatchQueue(label: "wheel.radio")
  static let forbidden = "wheel.ai isn't allowed to find other phones. Turn on Local Network for it in Settings."

  private static func parameters(_ seat: Seat) -> NWParameters {
    let tls = NWProtocolTLS.Options(), secure = tls.securityProtocolOptions
    let key = seat.key.withUnsafeBytes { DispatchData(bytes: $0) }, name = Data(seat.room.utf8).withUnsafeBytes { DispatchData(bytes: $0) }
    sec_protocol_options_add_pre_shared_key(secure, key as __DispatchData, name as __DispatchData)
    sec_protocol_options_append_tls_ciphersuite(secure, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
    // The key is checked every time. Otherwise having been let in once would be enough.
    sec_protocol_options_set_tls_resumption_enabled(secure, false)
    sec_protocol_options_set_tls_tickets_enabled(secure, false)
    let tcp = NWProtocolTCP.Options()
    // Notices within about ten seconds that a phone has walked off.
    (tcp.noDelay, tcp.enableKeepalive, tcp.keepaliveIdle, tcp.keepaliveInterval, tcp.keepaliveCount) = (true, true, 4, 2, 3)
    let parameters = NWParameters(tls: tls, tcp: tcp)
    parameters.includePeerToPeer = true
    return parameters
  }

  private static func trouble(_ error: NWError) -> String? {
    if case .dns(let code) = error, code == kDNSServiceErr_PolicyDenied { return forbidden }
    return nil
  }

  /// Everyone who turns up, for as long as someone is listening to this.
  static func guests(of seat: Seat) -> AsyncStream<Event> {
    AsyncStream { out in
      let task = Task {
        while !Task.isCancelled {
          if let listener = try? NWListener(using: parameters(seat)) {
            listener.service = .init(name: seat.room, type: type)
            listener.newConnectionHandler = { connection in
              let line = Wire(connection)
              // Only one that has shown it has the key counts as here.
              Task {
                guard (try? await line.ready()) != nil, case .enqueued = out.yield(.line(line)) else { return line.close() }
              }
            }
            let over = Once<Void>()
            listener.stateUpdateHandler = { state in
              switch state {
              case .waiting(let error): out.yield(.trouble(trouble(error)))
              case .failed(let error): out.yield(.trouble(trouble(error))); over.finish(())
              case .cancelled: over.finish(())
              case .ready: out.yield(.trouble(nil))
              default: break
              }
            }
            listener.start(queue: queue)
            // iOS takes this away while wheel.ai is in the background. It starts again afterwards.
            await withTaskCancellationHandler { await over.value } onCancel: { over.finish(()) }
            listener.cancel()
          }
          try? await Task.sleep(for: .seconds(1))
        }
        out.finish()
      }
      out.onTermination = { _ in task.cancel() }
    }
  }

  /// Looks until it finds the phone that shares this, and connects.
  static func host(of seat: Seat, trouble tell: @escaping @Sendable (String?) -> Void) async throws -> any Line {
    let looking = NWParameters()
    looking.includePeerToPeer = true
    let browser = NWBrowser(for: .bonjour(type: type, domain: nil), using: looking), found = Once<NWEndpoint?>()
    browser.browseResultsChangedHandler = { results, _ in
      // A phone that was away for a moment can find its own name still taken. Then it's called "name (2)".
      let all = results.compactMap { one in if case .service(let name, _, _, _) = one.endpoint, name == seat.room || name.hasPrefix(seat.room + " (") { (name, one.endpoint) } else { nil } }
      if let newest = all.max(by: { $0.0.localizedStandardCompare($1.0) == .orderedAscending }) { found.finish(newest.1) }
    }
    browser.stateUpdateHandler = { state in
      switch state {
      case .waiting(let error): tell(trouble(error))
      case .failed(let error): tell(trouble(error)); found.finish(nil)
      case .ready: tell(nil)
      default: break
      }
    }
    browser.start(queue: queue)
    defer { browser.cancel() }
    let place = await withTaskCancellationHandler { await found.value } onCancel: { found.finish(nil) }
    try Task.checkCancellation()
    guard let place else { throw Problem(message: "Couldn't look for the other phone.") }
    let line = Wire(NWConnection(to: place, using: parameters(seat)))
    do { try await line.ready(); return line } catch { line.close(); throw error }
  }

  /// A connection that carries each note as its length and then its JSON.
  private final class Wire: Line {
    let inbox: AsyncStream<Note>
    private let connection: NWConnection, notes: AsyncStream<Note>.Continuation, open = Once<Bool>()
    private static let most = 40_000_000

    init(_ connection: NWConnection) {
      self.connection = connection
      (inbox, notes) = AsyncStream.makeStream()
      connection.stateUpdateHandler = { [weak self] state in
        switch state {
        case .ready: self?.open.finish(true); self?.read()
        case .failed, .cancelled, .waiting(.tls): self?.open.finish(false); self?.notes.finish()
        default: break
        }
      }
      connection.start(queue: queue)
    }

    // The system keeps a connection going for as long as it's waiting to read.
    deinit { connection.cancel() }

    func ready() async throws {
      let limit = Task { [open] in try await Task.sleep(for: .seconds(8)); open.finish(false) }
      defer { limit.cancel() }
      guard await open.value else { throw Problem(message: "The other phone didn't answer.") }
    }

    func send(_ note: Note) {
      guard let body = try? JSONEncoder().encode(note) else { return }
      connection.send(content: withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) } + body, completion: .contentProcessed { [weak self] in if $0 != nil { self?.close() } })
    }

    func close() { connection.cancel(); notes.finish() }

    private func read() {
      connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] head, _, _, _ in
        guard let self else { return }
        guard let head, head.count == 4 else { return close() }
        let size = head.reduce(0) { $0 << 8 | Int($1) }
        guard (1...Self.most).contains(size) else { return close() }
        connection.receive(minimumIncompleteLength: size, maximumLength: size) { [weak self] body, _, _, _ in
          guard let self else { return }
          guard let body, body.count == size, let note = try? JSONDecoder().decode(Note.self, from: body) else { return close() }
          notes.yield(note)
          read()
        }
      }
    }
  }
}

/// A value that arrives once, from whichever thread gets there first.
private nonisolated final class Once<Value: Sendable>: Sendable {
  private let state = Mutex<(value: Value?, waiting: [CheckedContinuation<Value, Never>])>((nil, []))
  func finish(_ value: Value) {
    let waiting = state.withLock { now in
      guard now.value == nil else { return [CheckedContinuation<Value, Never>]() }
      now.value = value
      defer { now.waiting = [] }
      return now.waiting
    }
    for one in waiting { one.resume(returning: value) }
  }
  var value: Value {
    get async {
      await withCheckedContinuation { one in
        let value = state.withLock { now in if now.value == nil { now.waiting.append(one) }; return now.value }
        if let value { one.resume(returning: value) }
      }
    }
  }
}
