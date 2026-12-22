import Foundation
import XCTest
@testable import LumiDuo
final class WallTests: XCTestCase {
 func page(_ path:String="A/1.heic",_ motion:String="A/1.mov",_ day:String="2026-01-02")throws -> WallPage {
   let raw = #"{"snapshot":"ab12","more":false,"next":1,"total":1,"rows":[{"Path":"\#(path)","Name":"1.heic","Motion":"\#(motion)","State":"LIVE","Folder":false,"Day":"\#(day)"}]}"#
   return try WallPage.decode(Data(raw.utf8), start:0, snapshot:"")
 }
 func testNestedLivePhotoAndDate()throws {
   let result=try page(); XCTAssertEqual(result.rows.first?.live,true);XCTAssertEqual(result.rows.first?.day,"2026-01-02")
   XCTAssertThrowsError(try page("../1.heic"));XCTAssertThrowsError(try page("A/1.heic","B/1.mov"));XCTAssertThrowsError(try page("A/1.heic","A/1.mov","2025-02-29"))
 }
 func testWallPendingAndToken()throws {
   let raw=Data(#"{"snapshot":"aa","pending":true,"count":65}"#.utf8)
   XCTAssertEqual(try WallPage.decode(raw,start:0,snapshot:"aa").pending,65)
   XCTAssertThrowsError(try WallPage.decode(raw,start:0,snapshot:"bb"))
   XCTAssertThrowsError(try NativeAPI.route(.timeline,"bad&name=1"))
   XCTAssertEqual(try NativeAPI.route(.timeline,"ab12",48),"/app/nasgallery/timeline?start=48&snapshot=ab12")
 }
 func testResumeOnlyExplicitOrigin() {
   let one = "https://photos.example.org/"
   XCTAssertEqual(WallStart.origin(one, lan: "", remote: one)?.absoluteString, one)
   XCTAssertNil(WallStart.origin("", lan: "", remote: one))
   XCTAssertNil(WallStart.origin(one, lan: "", remote: "https://other.example.org"))
   XCTAssertNil(WallStart.origin("http://example.org/", lan: "http://example.org/", remote: ""))
 }
 func testContinuousDays()throws {
   var days=[WallDay]();WallDay.append(try page().rows,to:&days);WallDay.append(try page("B/1.heic","B/1.mov").rows,to:&days);WallDay.append(try page("D/1.heic","D/1.mov","2025-01-12").rows,to:&days)
   XCTAssertEqual(days.map{$0.rows.count},[2,1]);XCTAssertEqual(days.map{$0.id},["2026-01-02","2025-01-12"])
 }
}