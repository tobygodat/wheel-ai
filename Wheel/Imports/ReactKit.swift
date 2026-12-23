import Foundation

/// What Claude's React apps take for granted: React, Tailwind, a page to sit in, and the parts of shadcn/ui.
nonisolated enum ReactKit {
  /// The versions Claude writes for. Anything else is whatever is newest when it's brought in.
  private static let versions = ["react": "18.3.1", "react-dom": "18.3.1", "lucide-react": "0.383.0", "recharts": "2.12.7", "d3": "7.9.0", "lodash": "4.17.21", "mathjs": "13.2.0", "papaparse": "5.4.1", "three": "0.128.0", "tone": "14.8.49",
                                 "date-fns": "3.6.0", "framer-motion": "11.11.17", "chart.js": "4.4.4", "mammoth": "1.8.0", "clsx": "2.1.1", "tailwind-merge": "2.5.4", "class-variance-authority": "0.7.0", "zustand": "4.5.5"]

  /// Writes the page that a component on its own is missing, and returns its path.
  static func page(for source: inout Source) throws -> String {
    let parts = source.files.keys.filter { ["jsx", "tsx"].contains(($0 as NSString).pathExtension) || $0.hasSuffix(".js") && source.files[$0]!.contains(/export\s+default/) }
    let main = parts.first { $0.contains(/(^|\/)(main|index)\.[jt]sx$/) && source.files[$0]!.contains("createRoot") }
    let app = parts.filter { source.files[$0]!.contains(/export\s+default/) || source.files[$0]!.contains(/export\s*\{[^}]*\bas\s+default\b/) }
      .min { a, b in ((a as NSString).lastPathComponent.hasPrefix("App.") ? 0 : 1, a.count) < ((b as NSString).lastPathComponent.hasPrefix("App.") ? 0 : 1, b.count) }
    guard main != nil || app != nil else { throw Problem(message: "There's no web page in there. It needs an .html file, or a React component in a .jsx or .tsx file.") }
    let start = main.map { "<script type=\"module\" src=\"/\($0)\"></script>" } ?? """
      <script type="module">
      import { createElement } from "react";
      import { createRoot } from "react-dom/client";
      import App from "/\(app!)";
      createRoot(document.getElementById("root")).render(createElement(App));
      </script>
      """
    source.files["index.html"] = """
      <!doctype html>
      <html lang="en">
      <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width, initial-scale=1">
      <script src="https://cdn.tailwindcss.com/3.4.16"></script>
      </head>
      <body>
      <div id="root"></div>
      \(start)
      </body>
      </html>
      """
    return "index.html"
  }

  /// Says where each library is, for a page that leaves that to a build tool, and adds the shadcn/ui parts it uses.
  static func finish(_ source: inout Source, home: String, package: Data?) throws {
    let modules = source.files.filter { ["js", "mjs", "jsx", "ts", "tsx"].contains(($0.key as NSString).pathExtension) }
    let isBuilt = package != nil || modules.keys.contains { !$0.hasSuffix("js") }
    guard var page = source.files[home], !page.contains("importmap"), isBuilt || !page.contains(/https?:\/\/[^"']*babel/) else { return }
    var names = Set((Array(modules.values) + [page]).flatMap { Code.imports(in: Array($0.utf8)) })
    names = names.filter { $0.contains(/^(@[\w.-]+\/)?[A-Za-z][\w.-]*(\/[\w.\/-]+)?$|^@\//) }
    // A page that isn't built with anything has no use for bare names, so these are only words in it.
    guard isBuilt, !names.isEmpty || modules.keys.contains(where: { !$0.hasSuffix("js") }) else { return }

    let folder = modules.keys.contains { $0.hasPrefix("src/") } ? "src/" : ""
    for name in names where name.hasPrefix("@/components/ui/") {
      let part = String(name.dropFirst("@/components/ui/".count)), path = "\(folder)components/ui/\(part)"
      guard !source.files.keys.contains(where: { $0.hasPrefix(path + ".") }), let code = shadcn[part] else { continue }
      source.files[path + ".jsx"] = code
    }
    if names.contains("@/lib/utils"), !source.files.keys.contains(where: { $0.hasPrefix(folder + "lib/utils.") }) { source.files[folder + "lib/utils.js"] = "export const cn = (...names) => names.flat(9).filter((x) => typeof x === \"string\" && x).join(\" \");\n" }

    let said = (package.flatMap { try? JSONDecoder().decode(JSON.self, from: $0) })?["dependencies"]?.fields.compactMapValues { $0.string?.firstMatch(of: /\d+(\.\d+)*/).map { String($0.0) } } ?? [:]
    var map = ["react/jsx-runtime": "", "react/jsx-dev-runtime": "", "react": "", "react-dom": "", "react-dom/client": ""]
    for name in names where !name.hasPrefix("@/") && !name.hasPrefix("node:") { map[name] = "" }
    for name in map.keys {
      let parts = name.split(separator: "/", maxSplits: name.hasPrefix("@") ? 2 : 1).map(String.init), root = name.hasPrefix("@") ? parts.prefix(2).joined(separator: "/") : parts[0]
      let inside = name.dropFirst(root.count), version = (said[root] ?? versions[root]).map { "@" + $0 } ?? ""
      map[name] = "https://esm.sh/\(root)\(version)\(inside)" + (root == "react" ? "" : "?external=react,react-dom")
    }
    if names.contains(where: { $0.hasPrefix("@/") }) { map["@/"] = "/" + folder }
    let lines = map.sorted { $0.key < $1.key }.map { "  \(JSON.string($0.key).text): \(JSON.string($0.value).text)" }.joined(separator: ",\n")
    var extra = "<script type=\"importmap\">\n{ \"imports\": {\n\(lines)\n} }\n</script>\n"
    let isTailwind = !page.contains("tailwindcss") && (source.files.values.contains { $0.contains("@tailwind") || $0.contains(/@import\s+["']tailwindcss/) })
    if isTailwind { extra = "<script src=\"https://cdn.tailwindcss.com/3.4.16\"></script>\n" + extra }
    if let first = page.firstRange(of: /(?i)<script|<\/head>/) { page.insert(contentsOf: extra, at: first.lowerBound) } else { page = extra + page }
    source.files[home] = page
  }

  /// Plain stand-ins with the same names and looks. They're the app's own files from then on, so the agent can change them.
  private static let shadcn: [String: String] = {
    let all = Engine.resource("shadcn")
    return Dictionary(all.components(separatedBy: "\n// FILE ").dropFirst().map { part in
      let end = part.firstIndex(of: "\n") ?? part.endIndex
      return (String(part[..<end]), String(part[end...]).trimmingCharacters(in: .newlines) + "\n")
    }) { $1 }
  }()
}
