import Foundation

struct StreamInfo: Decodable {
  let bytes: Int
  let version: String
  var valid: Bool { bytes > 0 && version.utf8.count == 64 && version.allSatisfy { $0.isHexDigit } }
  func cacheKey(_ path: String, large: Bool) -> String {
    "poster:\(large ? 1 : 0):\(version):\(bytes):\(path)"
  }
}
struct PosterBudget {
  var remaining: Int
  mutating func take(_ bytes: Int) -> Bool {
    guard bytes > 0 && bytes <= remaining else { return false }
    remaining -= bytes
    return true
  }
}
struct PosterSlots {
  private var count = 0
  mutating func reserve() -> Bool {
    guard count < 2 else { return false }
    count += 1
    return true
  }
  mutating func release() { count = max(0, count - 1) }
}
