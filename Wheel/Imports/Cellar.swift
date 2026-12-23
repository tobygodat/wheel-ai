import CryptoKit
import Foundation

/// The parts of brought-in apps that nobody reads as text, such as pictures and fonts. Each is kept once, under a name
/// worked out from what's in it, so every version of an app can point at the same one.
nonisolated enum Cellar {
  private static let root = URL.applicationSupportDirectory.appending(path: "Cellar")

  static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

  static func keep(_ data: Data) throws -> Source.Asset {
    let name = hash(data), file = root.appending(path: name)
    if !FileManager.default.fileExists(atPath: file.path) {
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      try data.write(to: file, options: .atomic)
    }
    return .init(hash: name, bytes: data.count)
  }

  static func data(_ hash: String) -> Data? {
    guard hash.utf8.count == 64, hash.utf8.allSatisfy(Bytes.isHex) else { return nil }
    return try? Data(contentsOf: root.appending(path: hash), options: .mappedIfSafe)
  }

  /// What this code has in here.
  static func names(in source: Source) -> Set<String> {
    let marks = ([source.script] + source.pages.values + source.files.values).filter { $0.contains("@@") }.flatMap { $0.matches(of: /@@([0-9a-f]{64})@@/).map { String($0.1) } }
    return Set(source.assets.values.map(\.hash) + marks)
  }

  /// Clears out what none of this code mentions. Anything new stays, in case the app it's for isn't saved yet.
  @concurrent static func sweep(keeping code: [String]) async {
    let files = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])) ?? []
    for file in files {
      let made = (try? file.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .now
      if made < .now.addingTimeInterval(-3600), !code.contains(where: { $0.contains(file.lastPathComponent) }) { try? FileManager.default.removeItem(at: file) }
    }
  }

  // MARK: Long stretches

  private static let mark = Array("@@".utf8), long = 1_000

  /// Takes out pictures and sounds written into the code as text, which run to thousands of letters, and leaves a short mark
  /// for each. `whole` puts them back before anything runs.
  static func lift(_ text: String) throws -> String {
    let bytes = Array(text.utf8)
    var out: [UInt8] = [], from = 0, i = 0
    while i < bytes.count {
      guard Bytes.isBase64(bytes[i]) else { i += 1; continue }
      let start = i
      while i < bytes.count, Bytes.isBase64(bytes[i]) { i += 1 }
      guard i - start >= long else { continue }
      out += bytes[from..<start] + mark + Array(try keep(Data(bytes[start..<i])).hash.utf8) + mark
      from = i
    }
    return from == 0 ? text : String(decoding: out + bytes[from...], as: UTF8.self)
  }

  static func whole(_ text: String) -> String {
    guard text.contains("@@") else { return text }
    let bytes = Array(text.utf8)
    var out: [UInt8] = [], from = 0, i = 0
    while let at = Bytes.find(mark, in: bytes, from: i) {
      i = at + 2
      guard at + 68 <= bytes.count, bytes[at + 66] == mark[0], bytes[at + 67] == mark[0], let data = data(String(decoding: bytes[(at + 2)..<(at + 66)], as: UTF8.self)) else { continue }
      out += bytes[from..<at] + data
      from = at + 68; i = from
    }
    return from == 0 ? text : String(decoding: out + bytes[from...], as: UTF8.self)
  }
}

/// Looking through long texts a byte at a time. Swift's own characters are far slower, and web pages can be megabytes.
nonisolated enum Bytes {
  static func isHex(_ b: UInt8) -> Bool { (48...57).contains(b) || (97...102).contains(b) }
  static func isBase64(_ b: UInt8) -> Bool { (97...122).contains(b) || (65...90).contains(b) || (47...57).contains(b) || b == 43 || b == 61 }
  static func isName(_ b: UInt8) -> Bool { (97...122).contains(b) || (65...90).contains(b) || (48...57).contains(b) || b == 95 || b == 36 || b == 45 || b == 46 }
  static func isSpace(_ b: UInt8) -> Bool { b == 32 || (9...13).contains(b) }

  /// Where `what` next turns up. Capital letters count as small ones, so `what` has to be in small ones.
  static func find(_ what: [UInt8], in bytes: [UInt8], from start: Int = 0) -> Int? {
    guard let first = what.first, start >= 0 else { return nil }
    return bytes.withUnsafeBufferPointer { all in
      var i = start
      let last = all.count - what.count
      while i <= last {
        if lower(all[i]) == first, matches(what, all, i) { return i }
        i += 1
      }
      return nil
    }
  }
  static func has(_ what: [UInt8], in bytes: [UInt8], at i: Int) -> Bool { i >= 0 && i + what.count <= bytes.count && bytes.withUnsafeBufferPointer { matches(what, $0, i) } }

  private static func lower(_ b: UInt8) -> UInt8 { b >= 65 && b <= 90 ? b + 32 : b }
  private static func matches(_ what: [UInt8], _ all: UnsafeBufferPointer<UInt8>, _ at: Int) -> Bool {
    for k in 0..<what.count where lower(all[at + k]) != what[k] { return false }
    return true
  }
}
