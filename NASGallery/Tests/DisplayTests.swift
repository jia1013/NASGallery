import XCTest
@testable import LumiDuo
final class DisplayTests:XCTestCase {
 func testCover(){var mode=DisplayMode();XCTAssertTrue(mode.hidden);XCTAssertFalse(mode.fill);mode.fill.toggle();XCTAssertTrue(mode.fill);mode.tap();XCTAssertFalse(mode.hidden);mode.tap();XCTAssertTrue(mode.hidden)}
 func testStreaming()throws {XCTAssertTrue(try NativeAPI.route(.info,"a.mov").contains("info=1"));XCTAssertEqual(DisplayMode.chunk(0,600000),262144);XCTAssertEqual(DisplayMode.chunk(599999,600000),1);XCTAssertEqual(DisplayMode.chunk(600000,600000),0)}
}