import Foundation
import JavaScriptCore
import Synchronization

/// Turns JSX and TypeScript, which no browser runs, into JavaScript. Babel does the work, on the phone.
nonisolated enum Compiler {
  static let address = "https://cdn.jsdelivr.net/npm/@babel/standalone@7.26.4/babel.min.js"
  private static let root = URL.cachesDirectory.appending(path: "Compiled")
  private static let babel = Mutex<Babel?>(nil)
  private struct Babel: @unchecked Sendable { let context: JSContext }

  /// The JavaScript, or a script that says what's wrong with the code.
  static func run(_ code: String, name: String) -> String {
    let file = root.appending(path: Cellar.hash(Data((name + "\n" + code).utf8)))
    if let done = try? String(contentsOf: file, encoding: .utf8) { return done }
    do {
      let done = try babel.withLock { babel in
        if babel == nil {
          guard let library = Shelf.kept(address) else { throw Problem(message: "It needs a connection the first time, to get what turns React code into an app.") }
          let context = JSContext()!
          context.evaluateScript(String(decoding: library.data, as: UTF8.self))
          context.evaluateScript(setup)
          babel = Babel(context: context)
        }
        let context = babel!.context
        context.exception = nil
        let result = context.objectForKeyedSubscript("compile")?.call(withArguments: [code, name])?.toString()
        if let error = context.exception { throw Problem(message: error.objectForKeyedSubscript("message")?.toString() ?? "\(name) can't be read.") }
        return result ?? ""
      }
      try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      try? Data(done.utf8).write(to: file, options: .atomic)
      return done
    } catch { return "throw new SyntaxError(\(JSON.string(error.localizedDescription).text));" }
  }

  /// Styles and pictures loaded from a script get an address that answers with a script. Lines stay where they were.
  private static let setup = """
    const point = (source) => { if (!source) return; const v = source.value;
      if (/\\.css$/.test(v)) source.value = v + "?style"; else if (/\\.(svg|png|jpe?g|gif|webp|avif|mp3|wav|woff2?)$/.test(v)) source.value = v + "?asset"; };
    const paths = () => ({ visitor: { ImportDeclaration(p) { point(p.node.source); }, ExportNamedDeclaration(p) { point(p.node.source); } } });
    function compile(code, name) {
      return Babel.transform(code, { filename: name, sourceType: "module", retainLines: true, compact: false, babelrc: false, configFile: false, plugins: [paths],
        presets: [["react", { runtime: "automatic" }], ...(/\\.tsx?$/.test(name) ? [["typescript", { isTSX: name.endsWith("x"), allExtensions: true }]] : [])] }).code;
    }
    """
}
