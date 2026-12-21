import BackgroundTasks
import CryptoKit
import Network
import Photos
import SwiftUI

func keyFor(_ text: String) -> String {
  SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
}
struct Receipt: Codable, Identifiable, Equatable {
  let id: String
  let modified: Date?
  let files: [Stamp]
  var size: Int64 { files.reduce(0) { $0 + Int64($1.bytes) } }
}
struct Report {
  var added = 0, skipped = 0, errors = [String]()
  var summary: String { "新增 \(added) · 已记录或跳过 \(skipped) · 失败 \(errors.count)" }
}
enum Issue: String, LocalizedError {
  case network = "等待允许的网络（默认仅非计费 Wi-Fi）"
  case invalid = "没有唯一完整的备份记录，或原片已变化。请先核对备份。"
  case busy = "其他任务正在运行，请稍后再试。"
  case permission = "请检查照片权限和文件夹授权。"
  case rollback = "恢复未完成，请检查 nas图库回收站及系统相册。"
  var errorDescription: String? { rawValue }
}
final class Link: @unchecked Sendable {
  static let shared = Link()
  let monitor = NWPathMonitor()
  init() {
    monitor.pathUpdateHandler = { _ in }
    monitor.start(queue: DispatchQueue(label: "nas.network"))
  }
  func check() throws {
    try Task.checkCancellation()
    let p = monitor.currentPath
    guard
      Policy.allow(
        p.status == .satisfied, p.usesInterfaceType(.wifi), p.usesInterfaceType(.cellular),
        p.isExpensive, UserDefaults.standard.bool(forKey: "cell"))
    else { throw Issue.network }
  }
}
enum Target {
  static var prefs: UserDefaults { .standard }
  static func remember(_ url: URL) throws {
    prefs.set(false, forKey: "automatic")
    prefs.removeObject(forKey: "folder")
    let data = try url.bookmarkData(
      options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
    prefs.set(data, forKey: "folder")
  }
  static func resolve() throws -> URL {
    guard let data = prefs.data(forKey: "folder") else { throw Issue.permission }
    var stale = false
    let url = try URL(
      resolvingBookmarkData: data, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &stale
    )
    guard !stale else { throw Issue.permission }
    return url
  }
}
actor Sync {
  static let shared = Sync()
  var locked = false
  func acquire() throws {
    guard !locked else { throw Issue.busy }
    locked = true
  }
  func ledger(_ root: URL) -> LocalCache {
    LocalCache(
      URL.applicationSupportDirectory.appendingPathComponent("Records/" + keyFor(root.path)))
  }
  func receipts(_ root: URL) throws -> [String: Receipt] {
    let folder = ledger(root).root
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var map = [String: Receipt]()
    for url in try FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: nil) where url.pathExtension == "json"
    {
      let r = try JSONDecoder().decode(Receipt.self, from: Data(contentsOf: url))
      map[r.id] = r
    }
    return map
  }
  func originals(_ asset: PHAsset) throws -> [PHAssetResource] {
    let resources = PHAssetResource.assetResources(for: asset)
    let kind: PHAssetResourceType = asset.mediaType == .video ? .video : .photo
    guard let first = resources.first(where: { $0.type == kind }) else { throw Issue.invalid }
    if asset.mediaSubtypes.contains(.photoLive) {
      guard let pair = resources.first(where: { $0.type == .pairedVideo }) else {
        throw Issue.invalid
      }
      return [first, pair]
    }
    return [first]
  }
  func export(_ item: PHAssetResource, into tmp: URL, network: Bool) async throws {
    let opts = PHAssetResourceRequestOptions()
    opts.isNetworkAccessAllowed = network
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
      PHAssetResourceManager.default().writeData(for: item, toFile: tmp, options: opts) { e in
        if let e { c.resume(throwing: e) } else { c.resume() }
      }
    }
  }
  func run(_ root: URL, ids: [String]?, progress: @escaping @MainActor (Int, Int) -> Void)
    async throws -> Report
  {
    try acquire()
    defer { locked = false }
    let auto = ids == nil
    func check() throws {
      try Link.shared.check()
      if auto
        && (!Target.prefs.bool(forKey: "automatic") || Target.prefs.data(forKey: "folder") == nil)
      {
        throw CancellationError()
      }
    }
    try check()
    let auth = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    guard auth == .authorized || (!auto && auth == .limited) else { throw Issue.permission }
    if auto { guard try Target.resolve().path == root.path else { throw Issue.permission } }
    let options = PHFetchOptions()
    options.includeHiddenAssets = false
    options.includeAssetSourceTypes = [.typeUserLibrary]
    options.predicate = NSPredicate(
      format: "mediaType == %d OR mediaType == %d", PHAssetMediaType.image.rawValue,
      PHAssetMediaType.video.rawValue)
    options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
    let assets: PHFetchResult<PHAsset>
    if let ids {
      assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
    } else {
      assets = PHAsset.fetchAssets(with: options)
    }
    let inv = try Inventory(root, check: check)
    let book = ledger(root)
    let records = try receipts(root)
    var report = Report()
    if let ids, ids.count != assets.count { throw Issue.permission }
    for i in 0..<assets.count {
      try check()
      if i % 25 == 0 { await progress(i, assets.count) }
      let asset = assets.object(at: i)
      let id = asset.localIdentifier
      let token = keyFor(id)
      if auto && book.get(token + ".paused") != nil {
        report.skipped += 1
        continue
      }
      do {
        let parts = try originals(asset)
        if let prev = records[id], prev.modified == asset.modificationDate,
          prev.files.count == parts.count, prev.files.allSatisfy({ inv.all[$0.url] == $0 })
        {
          report.skipped += 1
          continue
        }
        var files = [Stamp]()
        var added = false
        for part in parts {
          try check()
          guard let name = Archive.name(part.originalFilename) else { throw Issue.invalid }
          let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
          defer { try? FileManager.default.removeItem(at: tmp) }
          try await export(part, into: tmp, network: true)
          try check()
          let target = root.appendingPathComponent(name)
          let result: (url: URL, added: Bool)
          do { result = try inv.save(tmp, target, check: check) } catch Archive.Fault.different {
            let alternate =
              target.deletingPathExtension().lastPathComponent + "-" + String(token.prefix(12))
              + "." + target.pathExtension
            result = try inv.save(tmp, root.appendingPathComponent(alternate), check: check)
          }
          added = added || result.added
          files.append(try Stamp(result.url))
        }
        try check()
        let record = Receipt(id: id, modified: asset.modificationDate, files: files)
        try book.put(JSONEncoder().encode(record), token + ".json")
        if !auto {
          try? FileManager.default.removeItem(
            at: book.root.appendingPathComponent(token + ".paused"))
        }
        if added { report.added += 1 } else { report.skipped += 1 }
      } catch {
        try check()
        report.errors.append("第 \(i+1) 项：" + error.localizedDescription)
      }
    }
    await progress(assets.count, assets.count)
    return report
  }
  func safeAsset(_ r: Receipt) throws -> PHAsset {
    guard let a = PHAsset.fetchAssets(withLocalIdentifiers: [r.id], options: nil).firstObject,
      a.modificationDate == r.modified, a.canPerform(.delete), a.burstIdentifier == nil
    else { throw Issue.invalid }
    let resources = PHAssetResource.assetResources(for: a)
    guard
      Safety.eligible(
        PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized, a.isFavorite,
        a.isHidden,
        resources.count != r.files.count
          || resources.contains(where: { $0.type == .adjustmentData }),
        a.sourceType != .typeUserLibrary), try originals(a).count == r.files.count
    else { throw Issue.invalid }
    return a
  }
  func verify(_ r: Receipt, _ root: URL, stage: Bool) async throws -> Bin? {
    let asset = try safeAsset(r)
    let parts = try originals(asset)
    var proof = [URL: URL]()
    defer { for u in proof.values { try? FileManager.default.removeItem(at: u) } }
    for (item, f) in zip(parts, r.files) {
      try Link.shared.check()
      let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      proof[f.url] = tmp
      try await export(item, into: tmp, network: false)
    }
    try Link.shared.check()
    _ = try safeAsset(r)
    if stage { return try Bin.move(r.files, root, proof: proof) }
    try Safety.verify(r.files, root, proof)
    return nil
  }
  func unique(_ root: URL) throws -> [Receipt] {
    let all = try receipts(root).values
    let owners = Safety.Owners(all.map { $0.files.map(\.url) })
    return all.filter { r in
      Safety.unique(r.files.map(\.url), in: owners)
        && ledger(root).get(keyFor(r.id) + ".paused") == nil
    }
  }
  func candidates(_ root: URL, selected: Stamp?) async throws -> [Receipt] {
    try acquire()
    defer { locked = false }
    try Link.shared.check()
    guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else {
      throw Issue.permission
    }
    var rows = [Receipt]()
    for r in try unique(root) {
      if let selected, !r.files.contains(selected) { continue }
      try Link.shared.check()
      do {
        _ = try await verify(r, root, stage: false)
        rows.append(r)
      } catch {
        try Link.shared.check()
        continue
      }
      if rows.count >= 50 { break }
    }
    return rows
  }
  func nasOnly(_ root: URL, _ stamp: Stamp) throws {
    try acquire()
    defer { locked = false }
    try Link.shared.check()
    let records = try receipts(root).values.filter {
      $0.files.contains(where: { $0.url == stamp.url })
    }
    guard records.allSatisfy({ $0.files.count == 1 }) else { throw Issue.invalid }
    for record in records { try ledger(root).put(Data([1]), keyFor(record.id) + ".paused") }
    _ = try Bin.move([stamp], root, proof: nil)
  }
  func remove(_ root: URL, _ rows: [Receipt], both: Bool) async throws {
    try acquire()
    defer { locked = false }
    guard !rows.isEmpty, rows.count <= 50, !both || rows.count == 1 else { throw Issue.invalid }
    let valid = try unique(root)
    var staged: Bin?
    do {
      for row in rows {
        guard valid.contains(row) else { throw Issue.invalid }
        staged = try await verify(row, root, stage: both)
      }
      try Link.shared.check()
      if !both {
        guard rows.allSatisfy({ $0.files.allSatisfy { $0.valid(in: root) } }) else {
          throw Issue.invalid
        }
      }
      let assets = try rows.map { try safeAsset($0) }
      try await PHPhotoLibrary.shared().performChanges {
        PHAssetChangeRequest.deleteAssets(assets as NSArray)
      }
    } catch {
      do { try staged?.restore() } catch { throw Issue.rollback }
      throw error
    }
  }
}
