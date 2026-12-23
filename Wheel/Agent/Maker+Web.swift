import Foundation

/// What the agent needs to know, and be able to look at, to change an app that was brought in.
nonisolated extension Maker {
  /// What's asked for when something didn't come across. Then nothing that was wrong is let go.
  static let adapt = "Get all of it working here"

  static let web = """
    This app wasn't made here. It's a web page somebody made for a browser or for Claude and brought in, and the script only puts it on the screen. \
    Keep it that way and work on the page's own files, in the style they're written in. Your instructions for making apps, and for ```html pages, \
    are about apps made here. Where they disagree with this, this is right:

    - `web: true` runs the page the way a browser would. It lays itself out, has its own look, and gets nothing from the theme. Keep `web`, `storage` and `state.saved` in the script as they are.
    - Its files are below, each in a block named after it. Send a few changed lines as edits. If the same lines are in more than one file, put the name after the word: ```edit css/site.css. To add or replace one, send the whole file in a ```file block with its path, or ```html for a page. Files find each other by relative paths, and `import` and `fetch` work on them.
    - Where it says a line goes on or that lines were left out, that was shortened for you. Never send those marks back. `@@…@@` stands for a picture or sound written into the code, and can be moved but not changed. The assets block only lists files you can't read.
    - To read more, reply with only a ```look block, a JSON list of up to six of these: `{ "file": "index.html", "from": 1200, "to": 1400 }` for those lines, or `{ "file": "index.html", "find": "function draw" }` for every place that text is.
    - localStorage and window.storage are kept with the app's data. IndexedDB and cookies aren't there.
    - Libraries, styles and fonts load from the usual places (cdnjs, jsDelivr, unpkg, esm.sh, Google Fonts), always at an exact version, and are kept on the phone. JSX and TypeScript files are compiled as they load, and packages without a path come from the page's import map.
    - `fetch` reaches any https site once the person allows that site. Sites that need a login or a key won't work that way.
    - `await claude.use("sample")` gives a function that asks the person's agent and returns `{ text }`. "db", "downloads" and "user" work too. Claude's other features aren't here, and `use` returns null for them.
    - What it used a connector in Claude for, the script can do here: call `tool()` there, pass the result to the page as `data`, and draw it in the page with `wheel.show((data) => …)`. The page asks for things with `wheel.send("name", value)`, which calls the handler of that name on `Page`.
    - There's no camera, microphone, location or second window. It's used on a phone, by touch.
    """

  /// The parts of its files the agent asked to read. Nil if it asked for something else.
  static func read(_ request: String, in source: Source) -> String? {
    guard let calls = (try? JSONDecoder().decode(JSON.self, from: Data(request.utf8)))?.array, !calls.isEmpty, calls.allSatisfy({ $0["file"] != nil }) else { return nil }
    return calls.prefix(6).map { call in
      let name = call["file"]?.string ?? ""
      guard let text = source.pages[name] ?? source.files[name] else { return "There's no file called \(name)." }
      let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
      func numbered(_ range: Range<Int>, around word: String? = nil) -> String {
        range.map { "\($0 + 1): \(clip(lines[$0], around: word))" }.joined(separator: "\n")
      }
      if let word = call["find"]?.string, !word.isEmpty {
        let found = lines.indices.filter { lines[$0].contains(word) }
        guard !found.isEmpty else { return "\"\(word)\" isn't in \(name)." }
        let places = found.prefix(12).map { numbered(max(0, $0 - 3)..<min(lines.count, $0 + 4), around: word) }
        return "\"\(word)\" is on \(found.count) line\(found.count == 1 ? "" : "s") of \(name)\(found.count > 12 ? ". The first 12" : ""):\n\n```\n\(places.joined(separator: "\n…\n"))\n```"
      }
      let from = min(max(1, call["from"]?.number.flatMap(Int.init(exactly:)) ?? 1), lines.count), to = min(max(from, call["to"]?.number.flatMap(Int.init(exactly:)) ?? from + 199), lines.count)
      var end = from - 1, size = 0
      while end < to, size < 40_000 { size += min(lines[end].utf8.count, 4_000); end += 1 }
      return "Lines \(from) to \(end) of the \(lines.count) in \(name):\n\n```\n\(numbered(from - 1..<end))\n```"
    }.joined(separator: "\n\n") + "\n\nThe numbers aren't part of the code, so leave them out of edits."
  }

  /// A line somebody could read. One that was squeezed onto a single line is shown around the word that was looked for.
  private static func clip(_ line: Substring, around word: String?) -> String {
    guard line.utf8.count > 4_000 else { return String(line) }
    let middle = word.flatMap { line.range(of: $0)?.lowerBound } ?? line.startIndex
    let start = line.index(middle, offsetBy: -1_500, limitedBy: line.startIndex) ?? line.startIndex, end = line.index(middle, offsetBy: 1_500, limitedBy: line.endIndex) ?? line.endIndex
    return (start > line.startIndex ? "… " : "") + line[start..<end] + (end < line.endIndex ? " …" : "")
  }

  /// What's still wrong that wasn't when the change was asked for. The same trouble can turn up after using a different button.
  static func fresh(_ problems: [String], besides known: [String]) -> [String] {
    let core = { (text: String) in text.replacing(#/After using ".*?": /#, with: "") }, old = Set(known.map(core))
    return problems.filter { !old.contains(core($0)) }
  }
}
