import AVFoundation
import ImageIO
import Photos
import SwiftUI
import UniformTypeIdentifiers

struct ImportLiveSection: View {
  @State private var selecting = false
  @State private var chosen = [URL]()
  @State private var approve = false
  @State private var working = false
  @State private var message = ""
  var body: some View {
    Section {
      Button {
        selecting = true
      } label: {
        Label("从两份原件恢复实况", systemImage: "livephoto")
      }.disabled(working)
      if working { ProgressView("核对配对信息…") }
      if !message.isEmpty { Text(message).font(.footnote) }
    } header: {
      Text("历史 Live Photo")
    } footer: {
      Text("先在文件 App 解压整组 ZIP，再同时选一张 HEIC/JPEG 和一段 MOV。导入会新建照片，可能同步到 iCloud。不会修改 NAS 文件。")
    }
    .fileImporter(
      isPresented: $selecting, allowedContentTypes: [.image, .quickTimeMovie],
      allowsMultipleSelection: true
    ) { result in
      do {
        let files = try result.get()
        guard files.count == 2 else {
          message = "请同时选择两份原件。"
          return
        }
        chosen = files
        approve = true
      } catch { message = error.localizedDescription }
    }
    .confirmationDialog("核对后添加到系统照片？重复导入会产生副本。", isPresented: $approve, titleVisibility: .visible) {
      Button("核对并添加") {
        working = true
        message = ""
        let files = chosen
        Task {
          do {
            try await LiveReader().save(files)
            message = "系统已接收，请在照片中检查 LIVE 标识并长按播放。"
          } catch { message = "未完成：" + error.localizedDescription }
          working = false
          chosen = []
        }
      }
      Button("取消", role: .cancel) { chosen = [] }
    } message: {
      Text(chosen.map(\.lastPathComponent).joined(separator: "\n"))
    }
  }
}
private actor LiveReader {
  enum Fault: LocalizedError {
    case invalid, permissions
    var errorDescription: String? { self == .invalid ? "无法确认静态原图和 MOV 的实况配对，未导入。" : "需要添加照片权限。" }
  }
  func save(_ urls: [URL]) async throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: folder) }
    guard urls.count == 2,
      let image = urls.first(where: {
        ["heic", "heif", "jpeg", "jpg"].contains($0.pathExtension.lowercased())
      }), let movie = urls.first(where: { $0.pathExtension.lowercased() == "mov" })
    else { throw Fault.invalid }
    func stage(_ input: URL) throws -> URL {
      let access = input.startAccessingSecurityScopedResource()
      defer { if access { input.stopAccessingSecurityScopedResource() } }
      guard let name = Archive.name(input.lastPathComponent) else { throw Fault.invalid }
      let dst = folder.appendingPathComponent(name)
      _ = try Archive.store(input, dst)
      return dst
    }
    let still = try stage(image)
    let clip = try stage(movie)
    guard let src = CGImageSourceCreateWithURL(still as CFURL, nil),
      let meta = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any],
      let apple = meta[kCGImagePropertyMakerAppleDictionary as String] as? NSDictionary,
      let id = (apple["17"] ?? apple[NSNumber(value: 17)]) as? String,
      CGImageSourceCreateThumbnailAtIndex(
        src, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceThumbnailMaxPixelSize: 256,
        ] as CFDictionary) != nil
    else { throw Fault.invalid }
    let asset = AVURLAsset(url: clip)
    let metadata = try await asset.loadMetadata(for: .quickTimeMetadata)
    let ids = AVMetadataItem.metadataItems(
      from: metadata, filteredByIdentifier: .quickTimeMetadataContentIdentifier)
    guard ids.count == 1, let v = try await ids[0].load(.stringValue), HistoryID.matches(id, [v]),
      try await asset.load(.isPlayable)
    else { throw Fault.invalid }
    let valid = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
      _ = PHLivePhoto.request(
        withResourceFileURLs: [still, clip], placeholderImage: nil,
        targetSize: CGSize(width: 320, height: 320), contentMode: .aspectFit
      ) { live, info in
        if (info[PHLivePhotoInfoIsDegradedKey] as? NSNumber)?.boolValue == true { return }
        c.resume(returning: live != nil && info[PHLivePhotoInfoErrorKey] == nil)
      }
    }
    guard valid else { throw Fault.invalid }
    guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else {
      throw Fault.permissions
    }
    try await PHPhotoLibrary.shared().performChanges {
      let request = PHAssetCreationRequest.forAsset()
      request.addResource(with: .photo, fileURL: still, options: nil)
      request.addResource(with: .pairedVideo, fileURL: clip, options: nil)
    }
  }
}
