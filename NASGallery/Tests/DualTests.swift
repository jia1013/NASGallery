import XCTest

@testable import LumiDuo

final class DualTests: XCTestCase {
  func testStrictBinding() throws {
    let x = NASProof.Part(path: "a.heic", bytes: 42, sha256: String(repeating: "a", count: 64))
    let y = NASProof.Part(path: "b.mov", bytes: 42, sha256: String(repeating: "b", count: 64))
    let response = NASProof(version: 1, nonce: "challenge", files: [x, y], error: "")
    XCTAssertNoThrow(try response.check("challenge", [x, y]))
    XCTAssertThrowsError(try response.check("other", [x, y]))
    XCTAssertThrowsError(try response.check("challenge", [x]))
    XCTAssertThrowsError(try response.check("challenge", [y, x]))
    XCTAssertThrowsError(
      try response.check("challenge", [x, .init(path: "b.mov", bytes: 42, sha256: x.sha256)]))
    XCTAssertThrowsError(
      try response.check("challenge", [x, .init(path: "b.mov", bytes: 43, sha256: y.sha256)]))
  }
}
