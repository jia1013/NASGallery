import XCTest

@testable import LumiDuo

final class GatewayTests: XCTestCase {
  func testBase() {
    XCTAssertNil(GatewayAddress.gallery("http://example.org"))
    XCTAssertNil(GatewayAddress.gallery("https://alice@example.org"))
    XCTAssertNil(GatewayAddress.gallery("https://example.org/?q=3"))
    XCTAssertNil(GatewayAddress.gallery("https://example.org:0"))
    XCTAssertEqual(
      GatewayAddress.gallery("https://example.org:5501/")?.absoluteString,
      "https://example.org:5501/app/nasgallery")
  }
}
