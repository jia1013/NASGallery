import Foundation

struct PendingStore {
  private let file: URL
  private(set) var ids: Set<String>
  init(_ folder: URL) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    file = folder.appendingPathComponent("pending.v1")
    do { ids = try JSONDecoder().decode(Set<String>.self, from: Data(contentsOf: file)) } catch let
      e as CocoaError where e.code == .fileReadNoSuchFile
    { ids = [] }
  }
  mutating func begin(_ keys: [String]) throws {
    ids.formUnion(keys)
    try flush()
  }
  mutating func finished(_ key: String) { ids.remove(key) }
  func flush() throws { try JSONEncoder().encode(ids).write(to: file, options: .atomic) }
}
enum FullGroup {
  static func valid(_ roles: [OriginalPlan.Role], live: Bool, hashes: [String], paths: [String])
    -> Bool
  {
    OriginalPlan.valid(roles, live: live) && roles.count == paths.count
      && Set(paths).count == paths.count && roles.count == hashes.count
      && hashes.allSatisfy { $0.utf8.count == 64 && $0.allSatisfy { $0.isHexDigit } }
  }
}
