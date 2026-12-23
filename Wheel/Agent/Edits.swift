import Foundation

/// Small changes to code, each as the lines to find and what takes their place. Far quicker to write than the whole app again.
nonisolated struct Edits {
  struct Edit: Equatable { var old: String, new: String }
  private(set) var all: [Edit] = []
  /// Edits without a beginning, a middle or an end. There's no telling what was meant.
  private(set) var broken: [Edit] = []

  /// Reads one ```edit block. Words between edits are ignored.
  init(_ body: String) {
    var old: [String] = [], new: [String] = [], place = 0
    func drop() { if place > 0 { broken.append(Edit(old: old.joined(separator: "\n"), new: new.joined(separator: "\n"))) } }
    for line in body.components(separatedBy: "\n") {
      let mark = line.trimmingCharacters(in: .whitespaces)
      if mark.hasPrefix("<<<<<<<") { drop(); (old, new, place) = ([], [], 1) }
      else if place == 1, mark.hasPrefix("=======") { place = 2 }
      else if place == 2, mark.hasPrefix(">>>>>>>") { all.append(Edit(old: old.joined(separator: "\n"), new: new.joined(separator: "\n"))); (old, place) = ([], 0) }
      else if place == 0, mark.hasPrefix(">>>>>>>") {
        if !old.allSatisfy({ $0.allSatisfy(\.isWhitespace) }) { broken.append(Edit(old: old.joined(separator: "\n"), new: "")) }
        old = []
      } else if place == 2 { new.append(line) } else { old.append(line) }
    }
    drop()
  }

  /// Makes the changes in the script or whichever page or file has those lines, or only in `file`. Returns the edits that fit nowhere or in more than one place, and the broken ones.
  func apply(to source: inout Source, only file: String? = nil) -> [Edit] {
    var missed = broken
    for edit in all {
      let texts = ([(nil as String?, source.script)] + source.pages.map { ($0.key, $0.value) } + source.files.map { ($0.key, $0.value) }).filter { file == nil || $0.0 == file }
      let found = texts.flatMap { name, text in Self.places(of: edit.old, in: text).map { (name, text, $0) } }
      guard found.count == 1, let (name, text, place) = found.first else { missed.append(edit); continue }
      let result = text.replacingCharacters(in: place, with: edit.new)
      if let name { source[name] = result } else { source.script = result }
    }
    return missed
  }

  /// Where these lines are. If they aren't there to the letter, a difference in the space around each line is let go.
  private static func places(of old: String, in text: String) -> [Range<String.Index>] {
    guard !old.allSatisfy(\.isWhitespace) else { return [] }
    let exact = text.ranges(of: old)
    if !exact.isEmpty { return exact }
    let wanted = old.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
    guard lines.count >= wanted.count else { return [] }
    let bare = lines.map { $0.trimmingCharacters(in: .whitespaces) }
    return (0...(lines.count - wanted.count)).filter { bare[$0..<($0 + wanted.count)].elementsEqual(wanted) }.map { lines[$0].startIndex..<lines[$0 + wanted.count - 1].endIndex }
  }
}
