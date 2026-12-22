import XCTest
@testable import LumiDuo
final class AccountTests:XCTestCase {
 func testStatusRoute() throws { XCTAssertEqual(try NativeAPI.route(.audit,""),"/app/nasgallery/audit") }
 func testNoTraversal()throws{
 let h=String(repeating:"a",count:64)
 XCTAssertEqual(try AccountWire.filename("IMG_0123.HEIC",h),"IMG_0123-"+h+".heic")
 XCTAssertThrowsError(try AccountWire.filename("../secret.heic",h));XCTAssertThrowsError(try AccountWire.filename("x.heic","bad"));XCTAssertThrowsError(try AccountWire.filename("x.exe",h))
 }
 func testOffsets(){XCTAssertTrue(AccountWire.validNext(42,0,42,80));XCTAssertTrue(AccountWire.validNext(80,0,42,80));XCTAssertFalse(AccountWire.validNext(30,0,42,80));XCTAssertFalse(AccountWire.validNext(82,42,38,80))}
}
