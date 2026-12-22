import XCTest
@testable import LumiDuo
final class GalleryPagingTests: XCTestCase {
  func testNearBottomAndShortPage() {
    XCTAssertFalse(GalleryPaging.nearEnd(remaining: 401))
    XCTAssertTrue(GalleryPaging.nearEnd(remaining: 180))
    XCTAssertTrue(GalleryPaging.nearEnd(remaining: -60))
  }
  func testRequestGate() {
    let p = GalleryPaging(folder: "12", offset: 48)
    XCTAssertTrue(p.accepts("12", next: 48, busy: false, failed: false))
    XCTAssertFalse(p.accepts("12", next: 48, busy: true, failed: false))
    XCTAssertFalse(p.accepts("12", next: 48, busy: false, failed: true))
    XCTAssertFalse(p.accepts("11", next: 48, busy: false, failed: false))
    XCTAssertFalse(p.accepts("12", next: 96, busy: false, failed: false))
    XCTAssertFalse(p.accepts("12", next: nil, busy: false, failed: false))
  }
}
