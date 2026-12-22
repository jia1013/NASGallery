import Foundation
import XCTest

@testable import LumiDuo

final class NativeGalleryTests: XCTestCase {
  func testOriginAndEncoding() throws {
    let root = URL(string: "http://192.168.1.2:5666/")!
    XCTAssertTrue(NativeAPI.same(root, root.appendingPathComponent("app/nasgallery")))
    for s in [
      "http://192.168.1.2/", "https://192.168.1.2:5666/", "http://192.168.1.2.example.com:5666/",
    ] { XCTAssertFalse(NativeAPI.same(root, URL(string: s)!)) }
    XCTAssertThrowsError(try NativeAPI.route(.large, "../file.jpg"))
    let q = try NativeAPI.route(.small, "2026/暑假 +&#.heic")
    XCTAssertTrue(q.contains("%2B"))
    XCTAssertTrue(q.contains("preview=small"))
    XCTAssertFalse(q.contains("#"))
  }
  func testRejectLoginAndBadPages() {
    for raw in [
      "invalid token", "<html></html>", #"{"rows":[],"more":true,"next":0}"#,
      #"{"rows":[{"Path":"../file","Name":"file","Folder":false}],"more":false,"next":1}"#,
    ] { XCTAssertThrowsError(try NativeAPI.decode(Data(raw.utf8), folder: "", offset: 0)) }
  }
  func testGoPage() throws {
    let real =
      #"{"more":false,"next":6,"rows":[{"Name":"tall.png","Path":"tall.png","Folder":false,"Motion":"","State":""},{"Name":"still.heic","Path":"still.heic","Folder":false,"Motion":"motion.mov","State":"LIVE"},{"Name":"demo.tiff","Path":"demo.tiff","Folder":false,"Motion":"","State":""},{"Name":"demo.mov","Path":"demo.mov","Folder":false,"Motion":"","State":""},{"Name":"demo.jpg","Path":"demo.jpg","Folder":false,"Motion":"","State":""},{"Name":"demo.heic","Path":"demo.heic","Folder":false,"Motion":"","State":""}]}"#
    let page = try NativeAPI.decode(Data(real.utf8), folder: "", offset: 0)
    XCTAssertTrue(page.rows.contains { $0.live })
    XCTAssertTrue(page.rows.contains { $0.video })
    XCTAssertTrue(page.rows.contains { $0.name == "demo.jpg" })
  }
}
