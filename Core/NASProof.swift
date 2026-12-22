import Foundation

#if canImport(CryptoKit)
  import CryptoKit
#elseif canImport(Crypto)
  import Crypto
#endif

enum AuditFailure: String, LocalizedError {
  case key = "未绑定校验公钥，请从飞牛端复制后绑定。"
  case wait = "NAS 回执超时，保留待核对；请检查服务、目录和回执权限。"
  case signature = "NAS 回执签名不符，已停止核验。"
  case mismatch = "两端路径、大小或 SHA-256 不一致，保留原件并检查 NAS。"
  case denied = "NAS 未完整读到原件，可能是权限不足或文件变化。"
  case stale = "原件或回执已变化，需重查。"
  var errorDescription: String? { rawValue }
}
struct NASProof: Codable {
  struct Part: Codable, Equatable {
    let path: String
    let bytes: Int
    let sha256: String
  }
  struct Query: Codable {
    let version: Int
    let nonce: String
    let paths: [String]
  }
  struct Envelope: Codable {
    let body: Data
    let signature: Data
  }
  let version: Int
  let nonce: String
  let files: [Part]
  let error: String
  func check(_ challenge: String, _ expected: [Part]) throws {
    guard version == 1, nonce == challenge else { throw AuditFailure.stale }
    guard error.isEmpty else { throw AuditFailure.denied }
    guard (1...3).contains(expected.count), Set(expected.map(\.path)).count == expected.count,
      files == expected,
      files.allSatisfy({
        $0.bytes > 0 && $0.sha256.utf8.count == 64 && $0.sha256.allSatisfy { $0.isHexDigit }
      })
    else { throw AuditFailure.mismatch }
  }
  #if canImport(CryptoKit) || canImport(Crypto)
    static func validate(_ data: Data, publicKey: Data, challenge: String, expected: [Part]) throws
    {
      let e = try JSONDecoder().decode(Envelope.self, from: data)
      let key = try Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
      guard key.isValidSignature(e.signature, for: e.body) else { throw AuditFailure.signature }
      try JSONDecoder().decode(NASProof.self, from: e.body).check(challenge, expected)
    }
    static func exchange(
      root: URL, publicKey: Data, parts: [Part], timeout: TimeInterval = 90,
      check: () throws -> Void
    ) async throws -> Data {
      try check()
      let fm = FileManager.default
      let box = root.appendingPathComponent("NASGallery-Verify", isDirectory: true)
      try fm.createDirectory(at: box, withIntermediateDirectories: true)
      let info = try box.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
      guard info.isDirectory == true, info.isSymbolicLink != true else { throw AuditFailure.denied }
      let nonce = UUID().uuidString.lowercased()
      let job = box.appendingPathComponent(nonce + ".job")
      var reply = box.appendingPathComponent(nonce + ".reply")
      let temp = box.appendingPathComponent(nonce + ".partial")
      let bytes = try JSONEncoder().encode(
        Query(version: 1, nonce: nonce, paths: parts.map(\.path)))
      try bytes.write(to: temp, options: .withoutOverwriting)
      defer { try? fm.removeItem(at: temp) }
      try fm.moveItem(at: temp, to: job)
      defer {
        try? fm.removeItem(at: job)
        try? fm.removeItem(at: reply)
      }
      let start = ProcessInfo.processInfo.systemUptime
      while ProcessInfo.processInfo.systemUptime - start < timeout {
        try check()
        reply.removeAllCachedResourceValues()
        if let v = try? reply.resourceValues(forKeys: [
          .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey,
        ]), v.isRegularFile == true, v.isSymbolicLink != true, let size = v.fileSize, size > 0,
          size < 65536, let data = try? Data(contentsOf: reply), data.count == size,
          (try? JSONDecoder().decode(Envelope.self, from: data)) != nil
        {
          try validate(data, publicKey: publicKey, challenge: nonce, expected: parts)
          try check()
          return data
        }
        try await Task.sleep(nanoseconds: 400_000_000)
      }
      throw AuditFailure.wait
    }
  #endif
}