import XCTest

@testable import LumiDuo

final class PendingTests: XCTestCase {
  func testCrashRetryAndMissingSource() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    var q = try PendingStore(root)
    try q.begin(["A", "B", "C", "B"])
    q.finished("A")
    try q.flush()
    var next = try PendingStore(root)
    XCTAssertEqual(next.ids, ["B", "C"])
    try next.begin(["B", "D"])
    next.finished("B")
    try next.flush()
    XCTAssertEqual(try PendingStore(root).ids, ["C", "D"])
  }
  func testCorruptQueue() {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    XCTAssertNoThrow(try PendingStore(root))
    XCTAssertNoThrow(try Data([1]).write(to: root.appendingPathComponent("pending.v1")))
    XCTAssertThrowsError(try PendingStore(root))
  }
  func testCompleteGroup() {
    XCTAssertFalse(
      FullGroup.valid(
        [.photo, .pairedVideo], live: true, hashes: [String(repeating: "a", count: 64)],
        paths: ["x", "y"]))
    XCTAssertFalse(
      FullGroup.valid(
        [.photo], live: true, hashes: [String(repeating: "a", count: 64)], paths: ["x"]))
    XCTAssertTrue(
      FullGroup.valid(
        [.photo, .pairedVideo], live: true,
        hashes: [String(repeating: "a", count: 64), String(repeating: "b", count: 64)],
        paths: ["x", "y"]))
  }
}
