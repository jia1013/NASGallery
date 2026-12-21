import Foundation

struct Stamp: Codable, Hashable {
  let url: URL
  let bytes: Int
  let modified: Date
  init(_ file: URL) throws {
    url = URL(fileURLWithPath: file.path)
    let v = try url.resourceValues(forKeys: [
      .fileSizeKey, .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey,
    ])
    guard v.isRegularFile == true, v.isSymbolicLink != true, let size = v.fileSize,
      let time = v.contentModificationDate
    else { throw Archive.Fault.verification }
    bytes = size
    modified = time
  }
  func valid(in root: URL) -> Bool {
    url.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/")
      && (try? Stamp(url)) == self
  }
}
final class Inventory {
  let root: URL
  var sizes = [Int: [URL]]()
  var all = [URL: Stamp]()
  init(_ root: URL, check: () throws -> Void = {}) throws {
    self.root = root
    var fault: Error?
    guard
      let list = FileManager.default.enumerator(
        at: root,
        includingPropertiesForKeys: [
          .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey,
        ], options: [.skipsHiddenFiles, .skipsPackageDescendants],
        errorHandler: { _, e in
          fault = e
          return false
        })
    else { throw CocoaError(.fileReadUnknown) }
    for case let u as URL in list {
      try check()
      try Task.checkCancellation()
      if u.lastPathComponent == "NASGallery-Verify" || u.lastPathComponent == "nas图库回收站"
        || u.lastPathComponent == "#recycle"
      {
        list.skipDescendants()
        continue
      }
      let info = try u.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
      if info.isRegularFile == true && info.isSymbolicLink != true && u.pathExtension != "partial" {
        add(try Stamp(u))
      }
    }
    if let fault { throw fault }
  }
  private func add(_ stamp: Stamp) {
    if all[stamp.url] == nil { sizes[stamp.bytes, default: []].append(stamp.url) }
    all[stamp.url] = stamp
  }
  func save(_ source: URL, _ target: URL, check: () throws -> Void = {}) throws -> (
    url: URL, added: Bool
  ) {
    try check()
    let src = try Stamp(source)
    guard src.bytes > 0,
      target.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path
    else { throw Archive.Fault.empty }
    for u in sizes[src.bytes] ?? [] {
      try check()
      if try Archive.same(source, u, check: check) { return (u, false) }
    }
    let added = try Archive.store(source, target, check: check)
    add(try Stamp(target))
    return (target, added)
  }
}
