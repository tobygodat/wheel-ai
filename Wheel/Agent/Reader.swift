import Foundation

/// Follows a reply a line at a time while it streams in, and picks out the sketch and each part as it's written.
nonisolated struct Reader {
  private(set) var lines = 0
  /// The sketch's code, once all of it is here.
  private(set) var sketch: String?
  /// True once the code itself has started.
  private(set) var writing = false
  /// Parts in the order the code first names them.
  private(set) var parts: [String] = []
  private var rest = "", block: String?, body = ""

  /// Returns true when there was at least one whole new line.
  mutating func add(_ more: String) -> Bool {
    rest += more
    let before = lines
    while let end = rest.firstIndex(where: \.isNewline) {
      read(rest[..<end])
      rest = String(rest[rest.index(after: end)...])
    }
    return lines > before
  }

  private mutating func read(_ line: Substring) {
    lines += 1
    if line.hasPrefix("```") {
      if block == "sketch" { sketch = body }
      block = block == nil ? line.dropFirst(3).trimmingCharacters(in: .whitespaces) : nil
      body = ""
      if let block, block.hasPrefix("j") { writing = true }
      // Pages come after the script that names them, and take the longest. This is the one being written now.
      if let page = Source.page(line) { parts.removeAll { $0 == page }; parts.append(page) }
    } else if block == "sketch" { body += line + "\n" }
    else if let block, block.hasPrefix("j") { for name in Self.parts(in: line) where !parts.contains(name) { parts.append(name) } }
  }

  static func parts(in code: Substring) -> [String] {
    guard code.contains("part:") || code.contains("Page(") else { return [] }
    var seen = Set<String>()
    return code.matches(of: /(?:\bpart:\s*|\bPage\(\s*)(?:"([^"]+)"|'([^']+)')/).compactMap { ($0.1 ?? $0.2).map(String.init) }.filter { seen.insert($0).inserted }
  }
}

/// How apps have been going on this phone, so a wait can come with an honest range.
nonisolated struct Pace: Equatable {
  /// Seconds from asking to a working app, and letters in the reply. These are what Claude Opus 5.6 did in our own
  /// tests, until this phone has three of its own.
  var seconds = 70.0...140.0
  var letters = 13_000.0...23_500.0

  init() {}
  init(_ kind: String, in defaults: UserDefaults = .standard) {
    seconds = Self.range("pace.\(kind)", in: defaults) ?? seconds
    letters = Self.range("letters.\(kind)", in: defaults) ?? letters
  }

  private static func range(_ key: String, in defaults: UserDefaults) -> ClosedRange<Double>? {
    let past = (defaults.array(forKey: key) as? [Double] ?? []).sorted()
    guard past.count >= 3 else { return nil }
    // One slow evening shouldn't stretch every estimate after it.
    func at(_ share: Double) -> Double { past[Int((Double(past.count - 1) * share).rounded())] }
    return at(0.2)...at(0.8)
  }

  static func record(seconds: Double, letters: Int, _ kind: String, in defaults: UserDefaults = .standard) {
    for (key, value) in [("pace.\(kind)", seconds), ("letters.\(kind)", Double(letters))] {
      defaults.set(Array(((defaults.array(forKey: key) as? [Double] ?? []) + [value]).suffix(20)), forKey: key)
    }
  }

  /// How long is left. Once the reply is coming in, its own speed says more than how long other apps took.
  func left(after passed: Double, _ now: Maker.Progress) -> String {
    if now.checking { return "A few seconds left" }
    guard let speed = now.speed else { return Self.words(seconds.lowerBound - passed, seconds.upperBound - passed) }
    let got = Double(now.letters)
    return Self.words((letters.lowerBound - got) / speed, (letters.upperBound - got) / speed)
  }

  static func words(_ least: Double, _ most: Double) -> String {
    if most <= 0 { return "Taking longer than usual" }
    if most > 90 {
      let low = max(1, Int(least / 60)), high = Int((most / 60).rounded(.up))
      return low < high ? "About \(low)–\(high) min left" : "About \(high) min left"
    }
    let low = Int(max(0, least) / 5) * 5, high = Int((most / 5).rounded(.up)) * 5
    if high <= 10 { return "A few seconds left" }
    return low == 0 ? "Less than \(high) sec left" : low >= high ? "About \(high) sec left" : "About \(low)–\(high) sec left"
  }
}
