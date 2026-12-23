import Foundation

/// Another app on this phone. An app the person allows gets what it has saved. The agent only ever hears its name,
/// what it was asked for as, and made-up data in the same shape.
nonisolated struct Neighbor: Sendable {
  var id: String, name: String, request: String, code: String, state: String?

  /// What it has saved, in the shape its code has for it now.
  @concurrent func data() async throws -> String { try Engine(code: code, host: Host()).data(state: state) }

  /// The same shape with nothing of the person's in it: the sample its own agent made up, or empty fields.
  @concurrent func example() async -> String {
    guard let engine = try? Engine(code: code, host: Host()) else { return "{}" }
    if let sample = try? engine.sample() { return sample }
    let text = (try? engine.data(state: state)) ?? "{}"
    return (try? JSONDecoder().decode(JSON.self, from: Data(text.utf8)))?.blank(in: code).text ?? "{}"
  }

  /// The end of the agent's instructions.
  static func brief(_ all: [Neighbor]) -> String {
    let lines = all.map { "- \"\($0.id)\" is \(line($0.name, 40)). They asked for: \(line($0.request, 140))" }
    return "# Their other apps now\n\n" + (lines.isEmpty ? "None yet." : lines.joined(separator: "\n"))
  }

  private static func line(_ text: String, _ limit: Int) -> String {
    let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return words.count > limit ? words.prefix(limit) + "…" : words
  }
}
