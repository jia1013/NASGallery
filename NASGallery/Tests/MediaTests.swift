import XCTest

@testable import LumiDuo

final class MediaTests: XCTestCase {
  func testPlans() {
    XCTAssertTrue(OriginalPlan.valid([.photo, .pairedVideo], live: true))
    XCTAssertFalse(OriginalPlan.valid([.photo], live: true))
    XCTAssertFalse(OriginalPlan.valid([.photo, .pairedVideo], live: false))
    XCTAssertTrue(OriginalPlan.valid([.photo, .alternate], live: false))
    XCTAssertTrue(OriginalPlan.valid([.photo, .alternate, .pairedVideo], live: true))
    XCTAssertTrue(OriginalPlan.valid([.video], live: false))
    XCTAssertFalse(OriginalPlan.valid([.alternate], live: false))
    XCTAssertFalse(OriginalPlan.valid([.photo, .photo], live: false))
  }
  func testHistory() {
    let key = UUID().uuidString
    XCTAssertTrue(HistoryID.matches(key, [key.lowercased()]))
    XCTAssertFalse(HistoryID.matches(key, []))
    XCTAssertFalse(HistoryID.matches(key, [UUID().uuidString]))
    XCTAssertFalse(HistoryID.matches(key, [key, key]))
    XCTAssertFalse(HistoryID.matches("", [""]))
  }
}
