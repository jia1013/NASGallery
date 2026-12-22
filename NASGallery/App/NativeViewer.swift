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
  @State private var action: Task<Void, Never>?
  @State private var label = ""
  @State private var loading = true
  @State private var exporting = false
  @State private var restore = false
  @State private var held = false
  @State private var mode=DisplayMode()
  private var hidden:Bool {full && mode.hidden}
  @State private var stream:GalleryStream?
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
              VideoPlayer(player: player).onReceive(NotificationCenter.default.publisher(for:.AVPlayerItemDidPlayToEndTime,object:player.currentItem)){_ in stop()}
            } else if let photo {
              Image(uiImage: photo).resizable().aspectRatio(contentMode:full && mode.fill ? .fill:.fit).scaleEffect(scale).frame(
                width: g.size.width, height: g.size.height
              ).clipped()
            } else if loading {
              ProgressView().tint(.white)
            } else if item.video {
              Button {
                play()
              } label: {
                Label("播放视频", systemImage: "play.circle.fill")
              }.disabled(action != nil)
            } else {
              Image(systemName: "photo")
            }
          }.frame(width: g.size.width, height: g.size.height).contentShape(Rectangle())
            .onTapGesture(count: 2) { if player == nil { scale = scale > 1 ? 1 : 2 } }
            .onTapGesture { if player == nil { if full { mode.tap() } else { expand() } } }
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
    }.ignoresSafeArea(.container,edges:hidden && player==nil && action==nil ? .all:[])
    .persistentSystemOverlays(hidden ? .hidden:.automatic)
    .accessibilityAction(.escape){if full {expand()}else{session.selected=nil}}
    .foregroundStyle(.white).tint(.white)
      .task(id: item) {
        defer { loading = false }
        if !item.video {
          photo=nil
          do {photo=try await session.image(item,large:true)}catch{if !Task.isCancelled {label="大图加载失败，可下载原件。";mode.hidden=false}}

        }
      }
      .onDisappear {
        stop()
        for u in files {
          try? FileManager.default.removeItem(at: u.deletingLastPathComponent())
        }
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
      if full && !item.video {
        Button(mode.fill ? "完整":"铺满"){mode.fill.toggle();scale=1}.frame(minHeight:44)
      }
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
    stream?.cancelAll();stream=nil
    action?.cancel()
    action = nil
    progress = 0
    label = ""
  }
  func play() {
    guard action == nil else { return }
    if item.video {mode.hidden=false}
    label="正在连接视频…"
    action=Task {
     do{
      let path=item.live ? item.motion:item.path
      let info=try JSONDecoder().decode(StreamInfo.self,from:await session.data(.info,path))
      guard info.bytes>0, info.version.count==64,info.version.allSatisfy({$0.isHexDigit}) else {throw GalleryFault.media}
      try Task.checkCancellation()
      let loader=GalleryStream(session:session,path:path,info:info);stream=loader
      let p=loader.makePlayer();player=p;label="";p.play()
     } catch {if !Task.isCancelled { label="播放失败，请检查飞牛端是否已更新。";mode.hidden=false }}
     if !Task.isCancelled{action=nil}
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