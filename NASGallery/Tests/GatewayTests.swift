import XCTest

@testable import LumiDuo

final class GatewayTests: XCTestCase {
  func testTailnetOnly() {
    for host in ["100.64.0.1", "100.127.255.254"] {
      XCTAssertEqual(
        GatewayAddress.gallery("http://\(host):5666/")?.absoluteString,
        "http://\(host):5666/app/nasgallery")
    }
    for host in [
      "100.63.255.255", "100.128.0.0", "100.65.256.1", "100.065.0.1", "100.65.0.1.example.com",
      "127.0.0.1", "user@100.65.0.1",
    ] {
      XCTAssertNil(GatewayAddress.gallery("http://\(host):5666"))
    }
    for suffix in ["", ":80", ":5666/?q", ":5666/path", ":5666#test", ":5666@evil.org"] {
      XCTAssertNil(GatewayAddress.gallery("http://100.65.0.1" + suffix))
    }
  }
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
