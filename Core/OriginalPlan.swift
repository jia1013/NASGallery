import Foundation

enum OriginalPlan {
  enum Role: String, Codable { case photo, alternate, pairedVideo, video }
  static func valid(_ roles: [Role], live: Bool) -> Bool {
    if roles == [.video] { return !live }
    return roles == [.photo] + (roles.contains(.alternate) ? [.alternate] : [])
      + (live ? [.pairedVideo] : [])
  }
}
enum HistoryID {
  static func matches(_ still: String, _ movies: [String]) -> Bool {
    guard movies.count == 1, let left = UUID(uuidString: still),
      let right = UUID(uuidString: movies[0])
    else { return false }
    return left == right
  }
}
