import Foundation

enum Layout { static func split(_ width: CGFloat) -> Bool { width >= 650 } }
enum Archive {
  static func name(_ s: String) -> String? {
    guard !s.isEmpty, !s.hasPrefix("."), !s.contains("/"), !s.contains("\\"), !s.contains(":"),
      !s.contains("\0")
    else { return nil }
    return s
  }
  enum Fault: Error { case different, verification, empty }
  static func same(_ a: URL, _ b: URL, check: () throws -> Void = {}) throws -> Bool {
    let x = try FileHandle(forReadingFrom: a)
    defer { try? x.close() }
    let y = try FileHandle(forReadingFrom: b)
    defer { try? y.close() }
    while true {
      try check()
      let chunk = try x.read(upToCount: 524288) ?? Data()
      if chunk.isEmpty { return (try y.read(upToCount: 1) ?? Data()).isEmpty }
      var other = Data()
      while other.count < chunk.count {
        guard let part = try y.read(upToCount: chunk.count - other.count), !part.isEmpty else {
          return false
        }
        other.append(part)
      }
      if chunk != other { return false }
    }
  }
  static func store(_ source: URL, _ target: URL, check: () throws -> Void = {}) throws -> Bool {
    let fm = FileManager.default
    guard (try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) > 0 else {
      throw Fault.empty
    }
    if fm.fileExists(atPath: target.path) {
      guard try same(source, target, check: check) else { throw Fault.different }
      return false
    }
    let temp = target.deletingLastPathComponent().appendingPathComponent(
      UUID().uuidString + ".partial")
    try check()
    try Data().write(to: temp, options: .withoutOverwriting)
    defer { try? fm.removeItem(at: temp) }
    do {
      let input = try FileHandle(forReadingFrom: source)
      defer { try? input.close() }
      let out = try FileHandle(forWritingTo: temp)
      defer { try? out.close() }
      while let chunk = try input.read(upToCount: 524288), !chunk.isEmpty {
        try check()
        try out.write(contentsOf: chunk)
      }
      try out.close()
    }
    guard try same(source, temp, check: check) else { throw Fault.verification }
    try check()
    try fm.moveItem(at: temp, to: target)
    guard try same(source, target, check: check) else { throw Fault.verification }
    return true
  }
}
