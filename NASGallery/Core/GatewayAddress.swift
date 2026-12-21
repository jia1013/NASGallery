import Foundation

enum GatewayAddress {
  static func gallery(_ text: String) -> URL? {
    guard var c = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
      c.scheme?.lowercased() == "https", let host = c.host, !host.isEmpty, c.user == nil,
      c.password == nil, c.query == nil, c.fragment == nil, c.path.isEmpty || c.path == "/",
      (1...65535).contains(c.port ?? 443)
    else { return nil }
    c.path = "/app/nasgallery"
    return c.url
  }
}
