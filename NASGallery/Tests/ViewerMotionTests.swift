import XCTest
@testable import LumiDuo
final class ViewerMotionTests: XCTestCase {
  func testRightSwipeClosesFullScreen() {
    XCTAssertEqual(PhotoSwipe.end(130, 8, 135, full: true), .close)
    XCTAssertEqual(PhotoSwipe.end(40, 3, 220, full: true), .close)
    XCTAssertEqual(PhotoSwipe.end(130, 8, 135, full: false), .previous)
  }
  func testCancelAndNext() {
    XCTAssertEqual(PhotoSwipe.end(26, 1, 28, full: true), .stay)
    XCTAssertEqual(PhotoSwipe.end(-80, 2, -100, full: true), .next)
    XCTAssertEqual(PhotoSwipe.end(60, -112, 180, full: true), .stay)
    XCTAssertEqual(PhotoSwipe.end(1, 96, 4, full: true), .close)
  }
}
