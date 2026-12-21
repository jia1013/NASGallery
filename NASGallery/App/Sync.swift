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
  var nasProof: Data? = nil
  var proofTime: Date? = nil
  var proofKey: Data? = nil
  let roles: [OriginalPlan.Role]?
  let hashes: [String]?
  let names: [String]?
  var size: Int64 { files.reduce(0) { $0 + Int64($1.bytes) } }
}
struct Report {
  var added = 0, skipped = 0, errors = [String]()
  var verified = 0, paused = 0, pending = 0
  var summary: String {
    "本次双端通过 \(added+verified)（新增 \(added)）· 沿用记录 \(skipped) · 暂停 \(paused) · 失败 \(errors.count) · 待核对 \(pending)"
  }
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
  static func pinID(_ root: URL) -> String {
    "nas.signer.v1." + keyFor(root.standardizedFileURL.path)
  }
  static func publicKey(_ root: URL) -> Data? { prefs.data(forKey: pinID(root)) }
  static func bind(_ input: String, _ root: URL) throws {
    guard let data = Data(base64Encoded: input.trimmingCharacters(in: .whitespacesAndNewlines)),
      data.count == 32
    else { throw AuditFailure.key }
    _ = try Curve25519.Signing.PublicKey(rawRepresentation: data)
    prefs.set(data, forKey: pinID(root))
  }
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
  func pendingIDs(_ root: URL) throws -> [String] { Array(try PendingStore(ledger(root).root).ids) }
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
  func role(_ part: PHAssetResource) throws -> OriginalPlan.Role {
    switch part.type {
    case .photo: return .photo
    case .video: return .video
    case .alternatePhoto: return .alternate
    case .pairedVideo: return .pairedVideo
    default: throw Issue.invalid
    }
  }
  func originals(_ asset: PHAsset) throws -> [PHAssetResource] {
    let all = PHAssetResource.assetResources(for: asset)
    let list: [PHAssetResourceType] = [.photo, .alternatePhoto, .pairedVideo, .video]
    let parts = list.flatMap { kind in all.filter { $0.type == kind } }
    let roles = try parts.map { try role($0) }
    guard OriginalPlan.valid(roles, live: asset.mediaSubtypes.contains(.photoLive)),
      (asset.mediaType == .video) == (roles == [.video])
    else { throw Issue.invalid }
    return parts
  }
  func digest(_ url: URL) throws -> String {
    let h = try FileHandle(forReadingFrom: url)
    defer { try? h.close() }
    var hash = SHA256()
    while let data = try h.read(upToCount: 1_048_576), !data.isEmpty {
      try Link.shared.check()
      hash.update(data: data)
    }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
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
    guard let signer = Target.publicKey(root) else { throw AuditFailure.key }
    func check() throws {
      try Link.shared.check()
      guard signer == Target.publicKey(root) else { throw AuditFailure.key }
      if auto
        && (!Target.prefs.bool(forKey: "automatic") || Target.prefs.data(forKey: "folder") == nil)
      {
        throw CancellationError()
      }
    }
    let auth = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    guard auth == .authorized || (!auto && auth == .limited) else { throw Issue.permission }
    if auto { guard try Target.resolve().path == root.path else { throw Issue.permission } }
    let options = PHFetchOptions()
    options.includeAllBurstAssets = true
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
    let book = ledger(root)
    let records = try receipts(root)
    var pending = try PendingStore(book.root)
    let outstanding = pending.ids
    let available = (0..<assets.count).map { assets.object(at: $0).localIdentifier }
    if auto { try check() }
    let candidates = ids ?? available.filter { records[$0] == nil }
    try pending.begin(candidates)
    defer { try? pending.flush() }
    try check()
    let inv = try Inventory(root, check: check)
    var report = Report()
    if let ids, ids.count != assets.count { report.errors.append("部分原件无权限或已不可见，保留待核对记录。") }
    for i in 0..<assets.count {
      try check()
      if i % 100 == 0 { try pending.flush() }
      if i % 25 == 0 { await progress(i, assets.count) }
      let asset = assets.object(at: i)
      let id = asset.localIdentifier
      let token = keyFor(id)
      if auto && book.get(token + ".paused") != nil {
        report.paused += 1
        pending.finished(id)
        continue
      }
      do {
        let parts = try originals(asset)
        let roles = try parts.map { try role($0) }
        let names = parts.map(\.originalFilename)
        if auto, !outstanding.contains(id), let prev = records[id], prev.proofKey == signer,
          prev.nasProof != nil, prev.proofTime != nil, prev.roles == roles,
          prev.names == names,
          FullGroup.valid(
            roles, live: asset.mediaSubtypes.contains(.photoLive), hashes: prev.hashes ?? [],
            paths: prev.files.map { $0.url.path }),
          prev.modified == asset.modificationDate,
          prev.files.count == parts.count, prev.files.allSatisfy({ inv.all[$0.url] == $0 })
        {
          pending.finished(id)
          report.skipped += 1
          continue
        }
        if !pending.ids.contains(id) { try pending.begin([id]) }
        var files = [Stamp]()
        var hashes = [String]()
        var added = false
        for part in parts {
          try check()
          guard let name = Archive.name(part.originalFilename) else { throw Issue.invalid }
          let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
          defer { try? FileManager.default.removeItem(at: tmp) }
          try await export(part, into: tmp, network: true)
          try check()
          let expected = try digest(tmp)
          let target = root.appendingPathComponent(name)
          let result: (url: URL, added: Bool)
          do { result = try inv.save(tmp, target, check: check) } catch Archive.Fault.different {
            let alternate =
              target.deletingPathExtension().lastPathComponent + "-" + String(token.prefix(12))
              + "." + target.pathExtension
            result = try inv.save(tmp, root.appendingPathComponent(alternate), check: check)
          }
          guard try digest(result.url) == expected else { throw Archive.Fault.verification }
          hashes.append(expected)
          added = added || result.added
          files.append(try Stamp(result.url))
        }
        try check()
        guard
          FullGroup.valid(
            roles, live: asset.mediaSubtypes.contains(.photoLive), hashes: hashes,
            paths: files.map { $0.url.path }),
          let current = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject,
          current.modificationDate == asset.modificationDate,
          current.mediaSubtypes == asset.mediaSubtypes,
          files.allSatisfy({ $0.valid(in: root) })
        else { throw Issue.invalid }
        let base = root.standardizedFileURL.path + "/"
        let partsToCheck = try files.enumerated().map { index, file -> NASProof.Part in
          let path = file.url.standardizedFileURL.path
          guard path.hasPrefix(base) else { throw AuditFailure.stale }
          return NASProof.Part(
            path: String(path.dropFirst(base.count)), bytes: file.bytes, sha256: hashes[index])
        }
        let proof = try await NASProof.exchange(
          root: root, publicKey: signer, parts: partsToCheck, check: check)
        try check()
        guard files.allSatisfy({ $0.valid(in: root) }),
          let final = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject,
          final.modificationDate == asset.modificationDate,
          final.mediaSubtypes == asset.mediaSubtypes
        else { throw AuditFailure.stale }
        var record = Receipt(
          id: id, modified: asset.modificationDate, files: files,
          roles: try parts.map { try role($0) }, hashes: hashes,
          names: parts.map(\.originalFilename))
        record.nasProof = proof
        record.proofKey = signer
        record.proofTime = Date()
        try book.put(JSONEncoder().encode(record), token + ".json")
        if !auto {
          try? FileManager.default.removeItem(
            at: book.root.appendingPathComponent(token + ".paused"))
        }
        pending.finished(id)
        if added { report.added += 1 } else { report.verified += 1 }
      } catch {
        try check()
        if !pending.ids.contains(id) { try pending.begin([id]) }
        let name =
          PHAssetResource.assetResources(for: asset).first?.originalFilename ?? "第 \(i+1) 项"
        report.errors.append(name + "：" + error.localizedDescription)
        if let fault = error as? AuditFailure,
          fault == .wait || fault == .signature || fault == .key
        {
          throw fault
        }
      }
    }
    try pending.flush()
    report.pending = pending.ids.count
    let unavailable = outstanding.subtracting(available)
    if auto && !unavailable.isEmpty {
      report.errors.append("有 \(unavailable.count) 项待处理原件当前不可见，不能确认已备份。")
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

extension Sync {
  func restore(_ root: URL, _ focus: Stamp) async throws {
    try acquire()
    defer { locked = false }
    try Link.shared.check()
    let matches = try receipts(root).values.filter { $0.files.contains(focus) }
    guard matches.count == 1, let row = matches.first, let roles = row.roles,
      let hashes = row.hashes, let names = row.names,
      OriginalPlan.valid(roles, live: roles.contains(.pairedVideo)), roles.count == row.files.count,
      names.count == roles.count, hashes.count == roles.count
    else { throw Issue.invalid }
    guard await PHPhotoLibrary.requestAuthorization(for: .readWrite) == .authorized else {
      throw Issue.permission
    }
    guard PHAsset.fetchAssets(withLocalIdentifiers: [row.id], options: nil).count == 0 else {
      throw RestoreIssue.present
    }
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: folder) }
    var staged = [URL]()
    for i in row.files.indices {
      let f = row.files[i]
      try Link.shared.check()
      guard f.valid(in: root), let name = Archive.name(names[i]) else { throw Issue.invalid }
      let url = folder.appendingPathComponent("\(i)-" + name)
      try fm.copyItem(at: f.url, to: url)
      guard try digest(url) == hashes[i], f.valid(in: root) else {
        throw Archive.Fault.verification
      }
      staged.append(url)
    }
    let prepared = staged
    try await PHPhotoLibrary.shared().performChanges {
      let request = PHAssetCreationRequest.forAsset()
      for i in roles.indices {
        let kind: PHAssetResourceType
        switch roles[i] {
        case .photo: kind = .photo
        case .alternate: kind = .alternatePhoto
        case .pairedVideo: kind = .pairedVideo
        case .video: kind = .video
        }
        let options = PHAssetResourceCreationOptions()
        options.originalFilename = names[i]
        options.shouldMoveFile = false
        request.addResource(with: kind, fileURL: prepared[i], options: options)
      }
    }
  }
}
enum RestoreIssue: LocalizedError {
  case present
  var errorDescription: String? { "系统相册仍有该项目，已停止重复导入。" }
}
