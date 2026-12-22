import XCTest
@testable import LumiDuo
final class VideoPosterTests: XCTestCase {
  func testQueueLimitsAndReleases() {
    var slots = PosterSlots()
    XCTAssertTrue(slots.reserve())
    XCTAssertTrue(slots.reserve())
    XCTAssertFalse(slots.reserve())
    slots.release()
    XCTAssertTrue(slots.reserve())
  }
  func testBoundedReads() {
    var budget = PosterBudget(remaining: 300000)
    XCTAssertTrue(budget.take(262144))
    XCTAssertFalse(budget.take(40000))
    XCTAssertTrue(budget.take(37856))
    XCTAssertFalse(budget.take(1))
    XCTAssertFalse(budget.take(-1))
  }
  func testVersionAndSize() throws {
    let rev = String(repeating: "e", count: 64)
    let info = StreamInfo(bytes: 12000, version: rev)
    XCTAssertTrue(info.valid)
    XCTAssertFalse(StreamInfo(bytes: 0, version: rev).valid)
    XCTAssertFalse(StreamInfo(bytes: 1, version: "v1").valid)
    XCTAssertNotEqual(info.cacheKey("a.mov", large: true), info.cacheKey("a.mov", large: false))
    XCTAssertNotEqual(info.cacheKey("a.mov", large: false), StreamInfo(bytes: 12000,version: String(repeating: "f",count:64)).cacheKey("a.mov",large:false))
  }
}
