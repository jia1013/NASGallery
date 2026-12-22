import Foundation

struct GalleryPaging: Equatable {
  let folder: String
  let offset: Int
  static func nearEnd(remaining: CGFloat) -> Bool { remaining <= 260 }
  func accepts(_ current: String, next: Int?, busy: Bool, failed: Bool) -> Bool {
    offset > 0 && folder == current && next == offset && !busy && !failed
  }
}
