import Foundation

enum PhotoSwipe: Equatable {
  case previous, next, close, stay
  static func end(_ x: CGFloat, _ y: CGFloat, _ projected: CGFloat, full: Bool) -> Self {
    if full && y > 65 && y > abs(x) * 1.15 { return .close }
    guard abs(x) > abs(y) * 1.15 else { return .stay }
    if x < -36 { return .next }
    if !full { return x > 36 ? .previous : .stay }
    return x >= 85 || (x >= 32 && projected > 145) ? .close : .stay
  }
}
