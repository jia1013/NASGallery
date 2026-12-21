import XCTest

@testable import LumiDuo

final class CopyTests: XCTestCase {
  func testLayout() {
    XCTAssertFalse(Layout.split(390))
    XCTAssertTrue(Layout.split(760))
  }
  func testNames() {
    XCTAssertNil(Archive.name("../other.jpg"))
    XCTAssertNil(Archive.name(".."))
    XCTAssertEqual(Archive.name("秋天 1.HEIC"), "秋天 1.HEIC")
  }
  func testCopy() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }
    let src = base.appendingPathComponent("source")
    let dest = base.appendingPathComponent("photo.jpg")
    try Data([1, 2, 3]).write(to: src)
    XCTAssertTrue(try Archive.store(src, dest))
    XCTAssertFalse(try Archive.store(src, dest))
    try Data([3, 2, 1]).write(to: src)
    XCTAssertThrowsError(try Archive.store(src, dest))
    XCTAssertEqual(try Data(contentsOf: dest), Data([1, 2, 3]))
  }
}
