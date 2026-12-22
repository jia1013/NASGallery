import AVKit
import CryptoKit
import SwiftUI
import UIKit

struct NativeViewer: View {
  @ObservedObject var session: NativeSession
  let item: RemoteItem
  let full: Bool
  let expand: () -> Void
  @State private var photo: UIImage?
  @State private var player: AVPlayer?
  @State private var files = [URL]()
  @State private var movie: URL?
  @State private var action: Task<Void, Never>?
  @State private var label = ""
  @State private var loading = true
  @State private var exporting = false
  @State private var restore = false
  @State private var held = false
  @State private var hidden = false
  @State private var scale: CGFloat = 1
  @State private var progress = 0.0
  var body: some View {
    ZStack {
      Color.black
      VStack(spacing: 0) {
        if !hidden { header }
        GeometryReader { g in
          ZStack {
            Color.black
            if let player {
              VideoPlayer(player: player)
            } else if let photo {
              Image(uiImage: photo).resizable().scaledToFit().scaleEffect(scale).frame(
                width: g.size.width, height: g.size.height
              ).clipped()
            } else if loading {
              ProgressView().tint(.white)
            } else if item.video {
              Button {
                play()
              } label: {
                Label("下载校验后播放", systemImage: "play.circle.fill")
              }.disabled(action != nil)
            } else {
              Image(systemName: "photo")
            }
          }.frame(width: g.size.width, height: g.size.height).contentShape(Rectangle())
            .onTapGesture(count: 2) { if player == nil { scale = scale > 1 ? 1 : 2 } }
            .onTapGesture { if player == nil { if full { hidden.toggle() } else { expand() } } }
            .simultaneousGesture(
              DragGesture(minimumDistance: 30).onEnded { v in
                if player == nil && action == nil && !held {
                  let t = v.translation
                  if abs(t.width) > abs(t.height) {
                    step(t.width < 0 ? 1 : -1)
                  } else if full && t.height > 60 {
                    expand()
                  }
                }
              }
            )
            .onLongPressGesture(
              minimumDuration: 0.30, maximumDistance: 18,
              perform: {
                if item.live && player == nil && action == nil {
                  held = true
                  play()
                }
              },
              onPressingChanged: { press in
                if !press && held {
                  held = false
                  stop()
                }
              })
        }
        if !label.isEmpty { Text(label).font(.caption).lineLimit(3).padding(.horizontal) }
        if action != nil { ProgressView(value: progress).padding(8) }
        if !hidden { controls }
      }
    }.foregroundStyle(.white).tint(.white)
      .task(id: item) {
        defer { loading = false }
        if !item.video {
          do { photo = try await session.image(item, large: true) } catch { label = "无法预览，可下载原件。" }
        }
      }
      .onDisappear {
        stop()
        for u in files + [movie].compactMap({ $0 }) {
          try? FileManager.default.removeItem(at: u.deletingLastPathComponent())
        }
        movie = nil
        files = []
      }
      .sheet(isPresented: $exporting) { OriginalShare(urls: files) }
      .alert("将实况照片加入系统相册？", isPresented: $restore) {
        Button("取消", role: .cancel) {}
        Button("核对并添加") { download(true) }
      } message: {
        Text("会同时下载并核对静态原件和 MOV。重复导入会产生副本，可能同步到 iCloud。")
      }
  }
  var header: some View {
    HStack {
      Button {
        if full { expand() } else { session.selected = nil }
      } label: {
        Image(systemName: "xmark").frame(width: 44, height: 44)
      }.accessibilityLabel("关闭")
      Spacer()
      Text(item.name).font(.caption).lineLimit(1).truncationMode(.middle)
      Spacer()
      if !full {
        Button(action: expand) {
          Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 44, height: 44)
        }.accessibilityLabel("全屏")
      }
    }
  }
  var controls: some View {
    HStack {
      Button {
        step(-1)
      } label: {
        Image(systemName: "chevron.left").frame(width: 44, height: 44)
      }.disabled(action != nil).accessibilityLabel("上一张")
      Spacer()
      if action != nil {
        Button("停止") { stop() }
      } else {
        if item.video || item.live {
          Button {
            if player == nil { play() } else { stop() }
          } label: {
            Label(
              player != nil ? "停止" : (item.live ? "LIVE" : "播放"),
              systemImage: player != nil ? "stop.fill" : "play.fill"
            ).font(.caption.bold()).frame(minHeight: 44)
          }
        }
        Menu {
          Button(item.live ? "导出两份原件" : "导出原件") { download(false) }
          if item.live { Button("恢复到系统相册") { restore = true } }
        } label: {
          Image(systemName: "square.and.arrow.down").frame(width: 44, height: 44)
        }.accessibilityLabel("下载原件")
      }
      Spacer()
      Button {
        step(1)
      } label: {
        Image(systemName: "chevron.right").frame(width: 44, height: 44)
      }.disabled(action != nil).accessibilityLabel("下一张")
    }
  }
  func step(_ delta: Int) {
    let items = session.pictures
    guard let i = items.firstIndex(of: item), items.indices.contains(i + delta) else { return }
    session.selected = items[i + delta]
  }
  func stop() {
    player?.pause()
    player = nil
    action?.cancel()
    action = nil
    progress = 0
    label = ""
  }
  func play() {
    guard action == nil else { return }
    if let movie {
      player = AVPlayer(url: movie)
      player?.play()
      return
    }
    if hidden { hidden = false }
    label = "正在下载并校验视频…"
    progress = 0
    action = Task {
      do {
        let url = try await session.local(item.live ? item.motion : item.path) { progress = $0 }
        try Task.checkCancellation()
        movie = url
        label = ""
        player = AVPlayer(url: url)
        player?.play()
      } catch { if !Task.isCancelled { label = error.localizedDescription } }
      if !Task.isCancelled { action = nil }
    }
  }
  func download(_ save: Bool) {
    guard action == nil else { return }
    stop()
    let paths = item.live ? [item.path, item.motion] : [item.path]
    action = Task {
      do {
        if files.count != paths.count {
          for old in files {
            try? FileManager.default.removeItem(at: old.deletingLastPathComponent())
          }
          files = []
          for (i, p) in paths.enumerated() {
            label = "下载并校验 \(i+1) / \(paths.count)"
            let url = try await session.local(p) {
              progress = (Double(i) + $0) / Double(paths.count)
            }
            try Task.checkCancellation()
            files.append(url)
          }
        }
        if save {
          label = "核对苹果实况配对…"
          try await LiveReader().save(files)
          label = "已提交系统相册，请检查实况播放。"
        } else {
          label = "已核对 SHA-256"
          exporting = true
        }
      } catch { if !Task.isCancelled { label = error.localizedDescription } }
      if !Task.isCancelled { action = nil }
    }
  }
}
private struct OriginalShare: UIViewControllerRepresentable {
  let urls: [URL]
  func makeUIViewController(context: Context) -> UIActivityViewController {
    UIActivityViewController(activityItems: urls, applicationActivities: nil)
  }
  func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
