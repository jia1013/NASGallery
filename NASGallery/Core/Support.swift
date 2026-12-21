import Foundation

enum Policy {
  static func allow(_ online: Bool, _ wifi: Bool, _ cell: Bool, _ expensive: Bool, _ enabled: Bool)
    -> Bool
  {
    online && ((wifi && !cell && !expensive) || (enabled && (wifi || cell)))
  }
}
enum Capture {
  static func time(_ value: String?, _ offset: String?, _ fallback: Date) -> Date {
    guard let value else { return fallback }
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = .current
    f.isLenient = false
    f.dateFormat = "yyyy:MM:dd HH:mm:ssXXXXX"
    if let offset, let date = f.date(from: value + offset) { return date }
    f.dateFormat = "yyyy:MM:dd HH:mm:ss"
    return f.date(from: value) ?? fallback
  }
}
struct LocalCache {
  let root: URL
  init(_ url: URL) { root = url }
  func put(_ bytes: Data, _ key: String) throws {
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try bytes.write(to: root.appendingPathComponent(key), options: .atomic)
  }
  func get(_ key: String) -> Data? { try? Data(contentsOf: root.appendingPathComponent(key)) }
  func trim(_ limit: Int) {
    let files =
      (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil))
      ?? []
    var sum = 0
    for f in files.compactMap({ try? Stamp($0) }).sorted(by: { $0.modified > $1.modified }) {
      sum += f.bytes
      if sum > limit { try? FileManager.default.removeItem(at: f.url) }
    }
  }
}
