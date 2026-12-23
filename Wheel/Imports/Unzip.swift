import Compression
import Foundation

/// Reads a zip file. iOS can make one but has no public way to open one.
nonisolated enum Unzip {
  /// More than any small app needs, and few enough to fit in memory.
  private static let most = 120_000_000

  static func files(in zip: Data) throws -> [String: Data] {
    let bytes = [UInt8](zip), broken = Problem(message: "That zip file is damaged. Try saving it again.")
    func number(_ at: Int, _ size: Int) throws -> Int {
      guard at >= 0, at + size <= bytes.count else { throw broken }
      return (0..<size).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) }
    }
    // The list of what's inside is at the end, after which there may be a comment.
    guard bytes.count >= 22, let end = stride(from: bytes.count - 22, through: max(0, bytes.count - 65_557), by: -1).first(where: { bytes[$0] == 0x50 && bytes[$0 + 1] == 0x4b && bytes[$0 + 2] == 5 && bytes[$0 + 3] == 6 }) else { throw broken }
    var files: [String: Data] = [:], at = try number(end + 16, 4), total = 0
    for _ in 0..<(try number(end + 10, 2)) {
      guard try number(at, 4) == 0x02014b50 else { throw broken }
      let flags = try number(at + 8, 2), method = try number(at + 10, 2), packed = try number(at + 20, 4), size = try number(at + 24, 4)
      let nameSize = try number(at + 28, 2), local = try number(at + 42, 4)
      guard at + 46 + nameSize <= bytes.count else { throw broken }
      let name = String(decoding: bytes[(at + 46)..<(at + 46 + nameSize)], as: UTF8.self)
      at += 46 + nameSize + (try number(at + 30, 2)) + (try number(at + 32, 2))
      guard !name.hasSuffix("/") else { continue }
      if flags & 1 == 1 { throw Problem(message: "That zip file has a password. Save it without one and try again.") }
      total += size
      guard total < most else { throw Problem(message: "That's too large to bring in.") }
      let start = local + 30 + (try number(local + 26, 2)) + (try number(local + 28, 2))
      guard start + packed <= bytes.count else { throw broken }
      switch method {
      case 0 where packed == size: files[name] = Data(bytes[start..<(start + packed)])
      case 8: files[name] = try inflate(bytes[start..<(start + packed)], to: size) ?? { throw broken }()
      case 0: throw broken
      default: throw Problem(message: "That zip file is packed in a way this phone can't open. Zip it again on a computer.")
      }
    }
    return files
  }

  private static func inflate(_ packed: ArraySlice<UInt8>, to size: Int) throws -> Data? {
    guard size > 0 else { return Data() }
    var out = Data(count: size)
    let wrote = out.withUnsafeMutableBytes { to in
      packed.withUnsafeBufferPointer { from in
        compression_decode_buffer(to.bindMemory(to: UInt8.self).baseAddress!, size, from.baseAddress!, from.count, nil, COMPRESSION_ZLIB)
      }
    }
    return wrote == size ? out : nil
  }
}
