import Foundation

enum GatewayAddress {
  static func gallery(_ text: String) -> URL? {
    guard var c = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
      let host = c.host, !host.isEmpty, c.user == nil,
      c.password == nil, c.query == nil, c.fragment == nil, c.path.isEmpty || c.path == "/",
      (1...65535).contains(c.port ?? 443)
    else { return nil }
    if c.scheme?.lowercased() != "https" {
      let octets = host.split(separator: ".", omittingEmptySubsequences: false)
      let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
      let origin = "http://\(host):5666"
      guard raw == origin || raw == origin + "/", c.port == 5666,
        octets.count == 4, octets[0] == "100", let subnet = Int(octets[1]),
        (64...127).contains(subnet),
        octets.allSatisfy({ s in
          guard let n = UInt8(s) else { return false }
          return String(n) == String(s)
        })
      else { return nil }
    }
    c.path = "/app/nasgallery"
    return c.url
  }
}
