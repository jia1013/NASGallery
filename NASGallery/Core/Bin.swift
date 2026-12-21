import Foundation

struct Bin {
  var moved = [(URL, URL)]()
  func restore() throws {
    var error: Error?
    for (src, dst) in moved.reversed() {
      do { try FileManager.default.moveItem(at: dst, to: src) } catch let problem {
        error = problem
      }
    }
    if let error { throw error }
  }
  static func move(_ files: [Stamp], _ root: URL, proof: [URL: URL]?) throws -> Bin {
    guard !files.isEmpty, Set(files).count == files.count, files.allSatisfy({ $0.valid(in: root) })
    else { throw Archive.Fault.verification }
    if let proof { try Safety.verify(files, root, proof) }
    let fm = FileManager.default
    let dir = root.appendingPathComponent("nas图库回收站").appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    guard dir.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/")
    else { throw Archive.Fault.verification }
    var bin = Bin()
    do {
      for f in files {
        guard f.valid(in: root) else { throw Archive.Fault.verification }
        let dest = dir.appendingPathComponent(f.url.lastPathComponent)
        try fm.moveItem(at: f.url, to: dest)
        bin.moved.append((f.url, dest))
        if let original = proof?[f.url], try !Archive.same(original, dest) {
          throw Archive.Fault.verification
        }
      }
      return bin
    } catch {
      try bin.restore()
      throw error
    }
  }
}
enum Safety {
  struct Owners {
    let groups: Set<[URL]>
    let counts: [URL: Int]
    init(_ rows: [[URL]]) {
      groups = Set(rows)
      counts = Dictionary(grouping: rows.joined(), by: { $0 }).mapValues { $0.count }
    }
  }
  static func unique(_ files: [URL], in owners: Owners) -> Bool {
    !files.isEmpty && owners.groups.contains(files) && files.allSatisfy { owners.counts[$0] == 1 }
  }

  static func eligible(
    _ full: Bool, _ favorite: Bool, _ hidden: Bool, _ edited: Bool, _ shared: Bool
  ) -> Bool {
    full && !favorite && !hidden && !edited && !shared
  }
  static func verify(_ files: [Stamp], _ root: URL, _ proof: [URL: URL]) throws {
    guard !files.isEmpty, files.count == proof.count, Set(proof.values).count == files.count else {
      throw Archive.Fault.verification
    }
    for f in files {
      guard let source = proof[f.url], source != f.url, f.bytes > 0, f.valid(in: root),
        try Archive.same(source, f.url), f.valid(in: root)
      else { throw Archive.Fault.verification }
    }
  }
}
