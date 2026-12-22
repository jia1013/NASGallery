import Foundation

struct WallDay: Identifiable {
  let id: String
  var rows: [RemoteItem]
  var title: String {
    let pieces = id.split(separator: "-").compactMap { Int($0) }
    guard pieces.count == 3 else { return id }
    return "\(pieces[0])年\(pieces[1])月\(pieces[2])日"
  }
  static func append(_ group: [RemoteItem], to days: inout [WallDay]) {
    for item in group {
      guard let date = item.day else { continue }
      if days.last?.id == date { days[days.count - 1].rows.append(item) }
      else { days.append(WallDay(id: date, rows: [item])) }
    }
  }
}

struct WallPage {
  let snapshot: String, pending: Int?, rows: [RemoteItem], total: Int, next: Int?
  private struct Response: Decodable {
    let snapshot: String, pending: Bool?, count: Int?, rows: [RemoteItem]?, total: Int?, next: Int?, more: Bool?
  }
  static func token(_ value: String) -> Bool {
    (1...32).contains(value.utf8.count) && value.allSatisfy { $0.isASCII && $0.isHexDigit }
  }
  private static func isDay(_ value: String) -> Bool {
    let fields = value.split(separator: "-", omittingEmptySubsequences: false)
    guard fields.map({ $0.count }) == [4,2,2], fields.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
          let y = Int(fields[0]), let m = Int(fields[1]), let d = Int(fields[2]), y > 0 else { return false }
    let calendar = Calendar(identifier: .gregorian)
    return DateComponents(year:y,month:m,day:d).isValidDate(in: calendar)
  }
  static func decode(_ data: Data, start: Int, snapshot: String) throws -> WallPage {
    let p = try JSONDecoder().decode(Response.self, from: data)
    guard token(p.snapshot), snapshot.isEmpty ? start == 0 : snapshot == p.snapshot else { throw GalleryFault.unsafe }
    if p.pending == true {
      guard start == 0, let count = p.count, count >= 0, p.rows == nil else { throw GalleryFault.unsafe }
      return WallPage(snapshot: p.snapshot, pending: count, rows: [], total: 0, next: nil)
    }
    guard let rows = p.rows, let total = p.total, let next = p.next, let more = p.more,
          start >= 0, next >= start, next <= total, total <= 500000, next-start == rows.count,
          rows.count <= 48, more == (next < total), !more || !rows.isEmpty,
          Set(rows.map(\.path)).count == rows.count else { throw GalleryFault.unsafe }
    var previous = "9999-12-31"
    for item in rows {
      guard !item.folder, let day = item.day, isDay(day), previous >= day,
            NativeAPI.valid(item.path), item.path.split(separator:"/").last.map(String.init) == item.name else { throw GalleryFault.unsafe }
      previous = day
      if item.state == "LIVE" || !item.motion.isEmpty {
        guard item.live, NativeAPI.valid(item.motion),item.motion.lowercased().hasSuffix(".mov"),
              item.motion.split(separator:"/").dropLast().elementsEqual(item.path.split(separator:"/").dropLast()) else { throw GalleryFault.unsafe }
      }
    }
    return WallPage(snapshot:p.snapshot, pending:nil, rows:rows, total: total, next: more ? next : nil)
  }
}
enum WallStart {
  static func origin(_ saved: String, lan: String, remote: String) -> URL? {
    guard !saved.isEmpty, let url = GatewayAddress.home(saved),
      [lan, remote].compactMap(GatewayAddress.home).contains(url) else { return nil }
    return url
  }
}
