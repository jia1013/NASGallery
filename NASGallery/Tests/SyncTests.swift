import Foundation
import XCTest

@testable import LumiDuo

final class SyncTests: XCTestCase {
  func testOldAlbum() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let root = base.appendingPathComponent("NAS")
    let album = root.appendingPathComponent("2024/暑假")
    try fm.createDirectory(at: album, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: base) }
    let old = album.appendingPathComponent("old.JPG")
    let src = base.appendingPathComponent("input")
    let dst = root.appendingPathComponent("new.JPG")
    try Data([1, 2, 3]).write(to: old)
    try fm.copyItem(at: old, to: src)
    let alias = base.appendingPathComponent("alias")
    try fm.createSymbolicLink(at: alias, withDestinationURL: root)
    let index = try Inventory(root)
    let expected = alias.appendingPathComponent("2024/暑假/old.JPG")
    let match = try index.save(src, dst)
    XCTAssertFalse(match.added)
    XCTAssertEqual(match.url.resolvingSymlinksInPath().path, expected.resolvingSymlinksInPath().path)
    XCTAssertFalse(fm.fileExists(atPath: dst.path))
    try Data([3, 2, 1]).write(to: src)
    XCTAssertTrue(try index.save(src, dst).added)
    XCTAssertFalse(try index.save(src, root.appendingPathComponent("other.jpg")).added)
    let receipt = try Stamp(dst)
    XCTAssertTrue(receipt.valid(in: root))
    XCTAssertFalse(receipt.valid(in: album))
    try fm.removeItem(at: dst)
    XCTAssertFalse(receipt.valid(in: root))
  }
  func testPolicy() {
    XCTAssertFalse(Policy.allow(false, true, false, false, true))
    XCTAssertFalse(Policy.allow(true, false, true, false, false))
    XCTAssertFalse(Policy.allow(true, true, false, true, false))
    XCTAssertTrue(Policy.allow(true, true, false, false, false))
    XCTAssertTrue(Policy.allow(true, false, true, true, true))
    XCTAssertFalse(Policy.allow(true, false, false, false, true))
  }
  func testExif() {
    let fallback = Date.distantPast
    XCTAssertEqual(
      Capture.time("2024:06:04 21:00:00", "+08:00", fallback),
      ISO8601DateFormatter().date(from: "2024-06-04T13:00:00Z"))
    XCTAssertEqual(Capture.time("2024:02:31 00:00:00", nil, fallback), fallback)
    XCTAssertEqual(Capture.time(nil, nil, fallback), fallback)
  }
  func testInterrupt() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let src = root.appendingPathComponent("source")
    let dst = root.appendingPathComponent("movie.mov")
    try Data(repeating: 42, count: 1_300_000).write(to: src)
    var n = 0
    XCTAssertThrowsError(
      try Archive.store(src, dst) {
        n += 1
        if n == 3 { throw CancellationError() }
      })
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["source"])
    XCTAssertTrue(try Archive.store(src, dst))
  }
  func testCache() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let cache = LocalCache(root)
    try cache.put(Data([1, 2, 3]), "a")
    XCTAssertEqual(cache.get("a"), Data([1, 2, 3]))
    XCTAssertNil(cache.get("b"))
    cache.trim(0)
    XCTAssertNil(cache.get("a"))
  }
  func testRecycleRollback() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let still = root.appendingPathComponent("A.heic")
    let video = root.appendingPathComponent("A.mov")
    try Data([1]).write(to: still)
    try Data([2]).write(to: video)
    let pair = try [Stamp(still), Stamp(video)]
    XCTAssertThrowsError(try Bin.move(pair, root, proof: [still: video, video: still]))
    XCTAssertThrowsError(try Bin.move(pair, root, proof: [still: still]))
    let staged = try Bin.move(pair, root, proof: nil)
    XCTAssertFalse(fm.fileExists(atPath: still.path))
    XCTAssertEqual(try Inventory(root).all.count, 0)
    try staged.restore()
    XCTAssertEqual(try Data(contentsOf: video), Data([2]))
    try Data([1, 3]).write(to: still)
    XCTAssertThrowsError(try Bin.move(pair, root, proof: nil))
    XCTAssertTrue(fm.fileExists(atPath: video.path))
  }
  func testCleanupGate() throws {
    let fm = FileManager.default
    let r = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: r, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: r) }
    let a = r.appendingPathComponent("a")
    let b = r.appendingPathComponent("b")
    try Data([7, 8]).write(to: a)
    try Data([7, 8]).write(to: b)
    let original = try Stamp(a)
    XCTAssertNoThrow(try Safety.verify([original], r, [a: b]))
    try Data([7, 9]).write(to: b)
    XCTAssertThrowsError(try Safety.verify([original], r, [a: b]))
    XCTAssertThrowsError(try Safety.verify([original], r, [a: a]))
    XCTAssertFalse(Safety.eligible(false, false, false, false, false))
    XCTAssertFalse(Safety.eligible(true, true, false, false, false))
    XCTAssertFalse(Safety.eligible(true, false, true, false, false))
    XCTAssertFalse(Safety.eligible(true, false, false, true, false))
    XCTAssertFalse(Safety.eligible(true, false, false, false, true))
    XCTAssertTrue(Safety.eligible(true, false, false, false, false))
  }
  func testAmbiguousOrPartialRecord() throws {
    let a = URL(fileURLWithPath: "/A")
    let b = URL(fileURLWithPath: "/B")
    XCTAssertFalse(Safety.unique([a], in: Safety.Owners([[a], [a, b]])))
    XCTAssertFalse(Safety.unique([a, b], in: Safety.Owners([[a], [b]])))
    XCTAssertFalse(Safety.unique([a, a], in: Safety.Owners([[a, a]])))
    XCTAssertTrue(Safety.unique([a, b], in: Safety.Owners([[a, b]])))
  }
}
