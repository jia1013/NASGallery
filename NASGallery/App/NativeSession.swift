import CryptoKit
import Foundation
import SwiftUI
import WebKit

@MainActor final class NativeSession: NSObject, ObservableObject, WKNavigationDelegate {
  @Published var web: WKWebView?
  @Published var login = false
  @Published var connected = false
  @Published var connecting = false
  @Published var message = ""
  @Published var listing = false
  @Published var folder = ""
  @Published var rows = [RemoteItem]()
  @Published var next: Int?
  @Published var selected: RemoteItem?
  private(set) var root: URL?
  private(set) var generation = UUID()
  private var ready = false
  private var storeID: UUID?
  private let memory = NSCache<NSString, UIImage>()
  private(set) var scratch = FileManager.default.temporaryDirectory.appendingPathComponent(
    UUID().uuidString)
  var server: String { root?.host ?? "" }
  var pictures: [RemoteItem] { rows.filter { !$0.folder } }
  func start(_ origin: URL) {
    disconnect(false)
    let key = "native.store." + keyFor(origin.absoluteString)
    let id = UserDefaults.standard.string(forKey: key).flatMap { UUID(uuidString: $0) } ?? UUID()
    UserDefaults.standard.set(id.uuidString, forKey: key)
    storeID = id
    let config = WKWebViewConfiguration()
    config.websiteDataStore = WKWebsiteDataStore(forIdentifier: id)
    let view = WKWebView(frame: .zero, configuration: config)
    view.navigationDelegate = self
    memory.totalCostLimit = 48 * 1024 * 1024
    root = origin
    web = view
    login = true
    connecting = true
    message = "连接飞牛…"
    view.load(URLRequest(url: origin))
  }
  func disconnect(_ forget: Bool) {
    generation = UUID()
    web?.stopLoading()
    web?.navigationDelegate = nil
    web = nil
    if forget, let root, let storeID {
      UserDefaults.standard.removeObject(forKey: "native.store." + keyFor(root.absoluteString))
      Task { @MainActor [weak self] in
        try? await Task.sleep(for: .milliseconds(450))
        WKWebsiteDataStore.remove(forIdentifier: storeID) { error in
          if error != nil { self?.message = "已断开，旧登录数据未能完全清除，请在飞牛端退出该设备。" }
        }
      }
    }
    storeID = nil
    root = nil
    connected = false
    login = false
    ready = false
    connecting = false
    listing = false
    message = ""
    selected = nil
    next = nil
    rows = []
    folder = ""
    clearPreviews()
    try? FileManager.default.removeItem(at: scratch)
    scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  }
  func webView(
    _ view: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    guard view === web, let root, let url = action.request.url, let frame = action.targetFrame
    else {
      decisionHandler(.cancel)
      return
    }
    if frame.isMainFrame && !NativeAPI.same(root, url) {
      message = "登录页地址发生变化，请直接输入目标服务器的可信地址。"
      connecting = false
      decisionHandler(.cancel)
      return
    }
    if frame.isMainFrame && connected {
      decisionHandler(.cancel)
      return
    }
    decisionHandler(.allow)
  }
  func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
    guard view === web, let root, let url = view.url, NativeAPI.same(root, url) else { return }
    ready = true
    connecting = false
    if login && !listing { Task { await enter() } }
  }
  func webView(
    _ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
    withError error: Error
  ) { fail(view, error) }
  func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    fail(view, error)
  }
  func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
    if web === view {
      disconnect(false)
      message = "连接已释放，请重新连接。"
    }
  }
  func fail(_ view: WKWebView, _ error: Error) {
    if view === web && (error as NSError).code != NSURLErrorCancelled {
      connecting = false
      message = error.localizedDescription
    }
  }
  func enter() async {
    guard !listing else { return }
    if !ready {
      if let root {
        connecting = true
        web?.load(URLRequest(url: root))
      }
      return
    }
    await load("", 0)
  }
  func load(_ path: String, _ offset: Int) async {
    guard !listing, let view = web else { return }
    listing = true
    message = "核对图库权限…"
    let gen = generation
    defer { if gen == generation { listing = false } }
    do {
      let bytes = try await data(.list, path, start: offset)
      let page = try NativeAPI.decode(bytes, folder: path, offset: offset)
      guard view === web, gen == generation else { return }
      if offset == 0 {
        rows = page.rows
        selected = nil
        clearPreviews()
      } else {
        let known = Set(rows.map(\.id))
        rows.append(contentsOf: page.rows.filter { !known.contains($0.id) })
      }
      folder = path
      next = page.more ? page.next : nil
      connected = true
      login = false
      message = ""
    } catch {
      if gen == generation {
        message =
          (error as? GalleryFault)?.localizedDescription ?? GalleryFault.server.localizedDescription
      }
    }
  }
  func data(
    _ kind: NativeAPI.Request, _ path: String, start: Int = 0, offset: Int = -1, size: Int = 0,
    total: Int = 0, version:String?=nil
  ) async throws -> Data {
    try Task.checkCancellation()
    guard let view = web, let root, let u = view.url, NativeAPI.same(root, u) else {
      throw GalleryFault.login
    }
    let args: [String: Any] = [
      "path": (try NativeAPI.route(kind, path, start)) + (version.map { "&version=" + $0 } ?? ""),
      "offset": offset, "size": size, "total": total,
      "want": kind == .list || kind == .digest || kind == .info || kind == .audit ? "application/json" : "image/jpeg",
    ]
    let response: String = try await withCheckedThrowingContinuation { c in
      view.callAsyncJavaScript(NativeAPI.fetchScript, arguments: args, in: nil, in: .defaultClient)
      { result in
        switch result {
        case .success(let value):
          if let text = value as? String {
            c.resume(returning: text)
          } else {
            c.resume(throwing: GalleryFault.unsafe)
          }
        case .failure(let e): c.resume(throwing: e)
        }
      }
    }
    try Task.checkCancellation()
    let reply = response
    guard view === web, let end = view.url, NativeAPI.same(root, end) else {
      throw GalleryFault.unsafe
    }
    if reply.hasPrefix("error:") {
      if reply == "error:401" || reply == "error:403" { throw GalleryFault.login }
      if reply == "error:409" { throw AuditFailure.mismatch }
      throw GalleryFault.server
    }
    if reply == "login" {
      if connected {
        disconnect(false)
        message = GalleryFault.login.localizedDescription
      }
      throw GalleryFault.login
    }
    if reply == "verify" { throw GalleryFault.verify }
    guard reply.hasPrefix("ok:"), let bytes = Data(base64Encoded: String(reply.dropFirst(3))) else {
      throw GalleryFault.media
    }
    return bytes
  }
  @Published private(set) var previewEpoch = UUID()
  func clearPreviews() {
    previewEpoch = UUID()
    memory.removeAllObjects()
  }
  private func previewKey(_ entry: RemoteItem, _ large: Bool) -> NSString {
    (generation.uuidString + (large ? ":L:" : ":S:") + entry.path) as NSString
  }
  func cachedPreview(_ entry: RemoteItem) -> UIImage? {
    guard connected, rows.contains(entry) else { return nil }
    return memory.object(forKey: previewKey(entry, true)) ?? memory.object(forKey: previewKey(entry, false))
  }
  func image(_ entry: RemoteItem, large: Bool) async throws -> UIImage {
    let epoch = previewEpoch, gen = generation
    let key = previewKey(entry, large)
    guard connected else { throw GalleryFault.login }
    let bytes = try await data(large ? .large : .small, entry.path)
    try Task.checkCancellation()
    guard epoch == previewEpoch, gen == generation, connected else { throw CancellationError() }
    guard let image = UIImage(data: bytes) else { throw GalleryFault.media }
    let pixels = image.size.width * image.size.height * image.scale * image.scale
    memory.setObject(image, forKey: key, cost: Int(pixels) * 4)
    return image
  }
  struct Fingerprint: Decodable {
    let bytes: Int
    let sha256: String
  }
  func local(_ path: String, progress: (Double) -> Void) async throws -> URL {
    let info = try JSONDecoder().decode(Fingerprint.self, from: await data(.digest, path))
    guard info.bytes > 0, info.sha256.count == 64,
      let name = Archive.name((path as NSString).lastPathComponent)
    else { throw GalleryFault.verify }
    let fm = FileManager.default
    let dir = scratch.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    var keep = false
    defer { if !keep { try? fm.removeItem(at: dir) } }
    let url = dir.appendingPathComponent(name)
    try Data().write(to: url, options: .withoutOverwriting)
    let file = try FileHandle(forWritingTo: url)
    defer { try? file.close() }
    var sha = SHA256()
    var position = 0
    while position < info.bytes {
      let n = min(512 * 1024, info.bytes - position)
      let bytes = try await data(.original, path, offset: position, size: n, total: info.bytes)
      guard bytes.count == n else { throw GalleryFault.verify }
      try file.write(contentsOf: bytes)
      sha.update(data: bytes)
      position += n
      progress(Double(position) / Double(info.bytes))
    }
    try file.close()
    guard sha.finalize().map({ String(format: "%02x", $0) }).joined() == info.sha256 else {
      throw GalleryFault.verify
    }
    keep = true
    return url
  }
}
struct OfficialLogin: UIViewRepresentable {
  let view: WKWebView
  func makeUIView(context: Context) -> WKWebView { view }
  func updateUIView(_ uiView: WKWebView, context: Context) {}
}