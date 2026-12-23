import SwiftUI
import WebKit

/// Turns files somebody made elsewhere into an app: sorts them out, fetches what they need, and tries them.
enum Importer {
  enum Step: Equatable, Sendable { case sorting, fetching(done: Int, of: Int), trying }

  struct Brought: Sendable {
    var made: Maker.Made
    /// What's different here, in words for the person.
    var notes: [String]
    /// What went wrong when it was tried, in words for the agent.
    var flaws: [String]
    /// True if there's something the agent could put right.
    var canAdapt: Bool
  }

  /// `old` is the app these files are a newer version of. It keeps its script, and with it anything the agent added there.
  static func run(_ crate: Crate, over old: Source? = nil, step: @escaping (Step) -> Void) async throws -> Brought {
    step(.sorting)
    var (source, home) = try await pack(crate)
    let reached = await gather(source) { done, all in step(.fetching(done: done, of: all)) }
    guard reached else { throw Problem(message: "It uses code from the web, and there's no connection. Try again when you're online.") }
    step(.trying)
    let name = await naming(source, home, crate.name)
    if let old, old.isWeb, old.script.contains(JSON.string(home).text) { source.script = old.script } else {
      let look = await Glimpse.take(source, home: home)
      source.script = script(name.title, name.symbol, home: home, look)
    }
    let code = source.text, checked = await Checker.check(code: code, state: nil, alone: true)
    guard !checked.name.isEmpty else { throw Problem(message: checked.problems.first ?? "It couldn't be opened.") }
    let (notes, isLacking) = await notes(source, checked.problems)
    return Brought(made: .init(code: code, note: "", checked: checked), notes: notes, flaws: checked.problems, canAdapt: isLacking || !checked.problems.isEmpty)
  }

  @concurrent private static func pack(_ crate: Crate) async throws -> (Source, String) { try crate.packed() }
  @concurrent private static func naming(_ source: Source, _ home: String, _ file: String) async -> (title: String, symbol: String) {
    let title = Crate.title(source, home: home, file: file)
    return (title.isEmpty ? "Untitled" : title, Crate.symbol(title, source))
  }

  /// The whole of the app's script: one screen, with the page all over it.
  private static func script(_ name: String, _ symbol: String, home: String, _ look: Glimpse) -> String {
    let title = JSON.string(name).text, page = JSON.string(home).text
    return """
      app({
        name: \(title),
        icon: { symbol: "\(symbol)", color: "\(look.tint)" },
        theme: \(look.theme),
        // What the page keeps in localStorage and the like.
        state: { saved: {} },
        view: (state) => Screen(\(title), { full: true }, Page(\(page), { web: true, storage: "saved" })),
      });
      """
  }

  // MARK: Libraries

  /// Fetches every library it names and whatever those load, so it works with no connection from here on. False if none could be reached.
  @concurrent static func gather(_ source: Source, progress: @escaping @MainActor (Int, Int) -> Void) async -> Bool {
    let code = Site.code(in: source)
    var waiting = Array(Site.libraries(in: source).union(code.reduce(into: Set<String>()) { $0.formUnion(Shelf.pictures(in: $1)) }))
    if source.files.keys.contains(where: { ["jsx", "tsx", "ts"].contains(($0 as NSString).pathExtension) }) { waiting.append(Compiler.address) }
    var known = Set(waiting), done = 0, got = 0, offline = false
    guard !waiting.isEmpty else { return true }
    await withTaskGroup(of: (Shelf.Item?, Bool).self) { group in
      var busy = 0
      func more() {
        while busy < 8, let address = waiting.popLast() {
          busy += 1
          group.addTask { do { return (try await Shelf.item(address), false) } catch { return (nil, (error as? URLError).map { [.notConnectedToInternet, .cannotFindHost, .networkConnectionLost, .dataNotAllowed].contains($0.code) } ?? false) } }
        }
      }
      more()
      for await (item, unreached) in group {
        busy -= 1; done += 1
        if item != nil { got += 1 }
        offline = offline || unreached
        // Fonts come in dozens of alphabets. The page loads the ones it uses as it's tried.
        for need in (item?.needs ?? []).map(Shelf.name) where known.count < 600 && Shelf.sites.contains(URL(string: need)?.host() ?? "") && !need.contains("fonts.gstatic.com") && known.insert(need).inserted { waiting.append(need) }
        more()
        await progress(done, known.count)
      }
    }
    return got > 0 || !offline
  }

  // MARK: What's different

  @concurrent private static func notes(_ source: Source, _ problems: [String]) async -> ([String], isLacking: Bool) {
    let code = Site.code(in: source).map { String(decoding: $0, as: UTF8.self) }.joined(separator: "\n")
    let uses = Set(code.matches(of: /[.\s]use\(\s*["'](\w+)["']\s*\)/).map { String($0.1) })
    var notes: [String] = []
    if problems.contains(where: { $0.contains("Nothing shows up") }) { notes.append("Nothing showed up when it was tried.") }
    else if !problems.isEmpty { notes.append("Something in it broke when it was tried.") }
    if uses.contains("sample") || code.contains("claude.complete") || code.contains("api.anthropic.com/v1/messages") { notes.append("Where it asks Claude something, it asks your agent.") }
    if uses.contains("db") { notes.append("Its database is on this phone now, just for you, and starts empty.") }
    if uses.contains("mcp") { notes.append("It can't reach the services it used in Claude. Your agent can connect it to the ones you have here.") }
    let gone = uses.intersection(["dictation", "room", "assets", "artifact", "comments"])
    if !gone.isEmpty { notes.append("It used things only Claude has: \(gone.sorted().formatted()). Those parts won't work.") }
    return (notes, uses.contains("mcp") || !gone.isEmpty)
  }
}

/// A first look at a page, for giving its app a background and a color of its own.
struct Glimpse {
  var tint = "blue"
  /// As the script has it.
  var theme = "{}"

  static func take(_ source: Source, home: String) async -> Glimpse {
    var glimpse = Glimpse()
    guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.windows.first { $0.windowLevel == .normal } }).first else { return glimpse }
    let host = PageHost(name: home, site: Site(home: home, source: source, isWeb: true), data: .null, theme: [:])
    host.view.frame = window.bounds
    host.view.covered = window.safeAreaInsets
    host.view.overrideUserInterfaceStyle = .light
    window.insertSubview(host.view, at: 0)
    defer { host.close(); host.view.removeFromSuperview() }
    for _ in 0..<240 where !host.ready { try? await Task.sleep(for: .milliseconds(50)) }
    var light: UIImage?
    let shot = WKSnapshotConfiguration()
    shot.rect = host.view.clear
    for _ in 0..<10 {
      try? await Task.sleep(for: .milliseconds(250))
      light = try? await host.view.takeSnapshot(configuration: shot)
      if light?.isBlank == false { break }
    }
    host.view.overrideUserInterfaceStyle = .dark
    try? await Task.sleep(for: .milliseconds(350))
    guard let light, let dark = try? await host.view.takeSnapshot(configuration: shot), let day = light.corner, let night = dark.corner else { return glimpse }
    glimpse.tint = light.liveliest ?? dark.liveliest ?? "gray"
    if day.apart(night) < 0.06 {
      glimpse.theme = "{ mode: \"\(day.isDark ? "dark" : "light")\", background: \"\(day.hex)\", card: \"\(day.hex)\", text: \"\(day.isDark ? "#FFFFFF" : "#000000")\" }"
    } else {
      let ink = { (paint: Paint) in paint.isDark ? "#FFFFFF" : "#000000" }, ground = "{ light: \"\(day.hex)\", dark: \"\(night.hex)\" }"
      glimpse.theme = "{ background: \(ground), card: \(ground), text: { light: \"\(ink(day))\", dark: \"\(ink(night))\" } }"
    }
    return glimpse
  }
}

private struct Paint {
  var red: Double, green: Double, blue: Double
  var hex: String { "#" + [red, green, blue].map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined() }
  /// White words are easier to read on it than black ones.
  var isDark: Bool {
    let light = [red, green, blue].map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
    return 0.2126 * light[0] + 0.7152 * light[1] + 0.0722 * light[2] < 0.179
  }
  func apart(_ other: Paint) -> Double { max(abs(red - other.red), abs(green - other.green), abs(blue - other.blue)) }
}

extension UIImage {
  /// A small copy, as rows of colors.
  private func paints(_ side: Int) -> [Paint] {
    var pixels = [UInt8](repeating: 0, count: side * side * 4)
    guard let cgImage, let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
    return stride(from: 0, to: pixels.count, by: 4).map { Paint(red: Double(pixels[$0]) / 255, green: Double(pixels[$0 + 1]) / 255, blue: Double(pixels[$0 + 2]) / 255) }
  }

  /// True if it's one color all over.
  var isBlank: Bool {
    let all = paints(160)
    guard let first = all.first else { return false }
    return all.allSatisfy { $0.apart(first) < 0.016 }
  }

  fileprivate var corner: Paint? { paints(64).first }
  /// The color there's most of, whatever words or lines are on it.
  var ground: UIColor? {
    let piles = Dictionary(grouping: paints(24)) { Int($0.red * 12) * 169 + Int($0.green * 12) * 13 + Int($0.blue * 12) }
    guard let most = piles.values.max(by: { $0.count < $1.count }) else { return nil }
    let count = Double(most.count)
    return UIColor(red: most.reduce(0) { $0 + $1.red } / count, green: most.reduce(0) { $0 + $1.green } / count, blue: most.reduce(0) { $0 + $1.blue } / count, alpha: 1)
  }

  /// The strong color there's most of. Nil if it's all grays.
  fileprivate var liveliest: String? {
    var piles: [Int: (Double, Paint)] = [:]
    for paint in paints(64) {
      let top = max(paint.red, paint.green, paint.blue), low = min(paint.red, paint.green, paint.blue), depth = top > 0 ? (top - low) / top : 0
      guard depth > 0.35, top > 0.3 else { continue }
      let place = Int(paint.red * 5) * 36 + Int(paint.green * 5) * 6 + Int(paint.blue * 5), now = piles[place]
      piles[place] = ((now?.0 ?? 0) + depth * top, now?.1 ?? paint)
    }
    return piles.values.max { $0.0 < $1.0 }?.1.hex
  }
}
