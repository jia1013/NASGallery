import AVFoundation
import AVKit
import BackgroundTasks
import ImageIO
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

enum Schedule {
  static let identifier = "com.marcus.lumiduo.backup"
  static func update() {
    let s = BGTaskScheduler.shared
    s.cancel(taskRequestWithIdentifier: identifier)
    guard Target.prefs.bool(forKey: "automatic") else { return }
    let r = BGAppRefreshTaskRequest(identifier: identifier)
    r.earliestBeginDate = Date(timeIntervalSinceNow: 1800)
    do {
      try s.submit(r)
      Target.prefs.removeObject(forKey: "scheduleError")
    } catch { Target.prefs.set("后台刷新未安排，请打开应用备份。", forKey: "scheduleError") }
  }
  static func refresh() async {
    guard Target.prefs.bool(forKey: "automatic") else { return }
    update()
    _ = Link.shared
    do {
      try await Task.sleep(for: .seconds(1))
      try Link.shared.check()
      let root = try Target.resolve()
      guard root.startAccessingSecurityScopedResource() else { throw Issue.permission }
      defer { root.stopAccessingSecurityScopedResource() }
      let report = try await Sync.shared.run(root, ids: nil) { _, _ in }
      Target.prefs.set(report.summary, forKey: "lastBG")
    } catch { Target.prefs.set(error.localizedDescription, forKey: "lastBG") }
  }
}
@main struct Lumi: App {
  init() { _ = Link.shared }
  var body: some Scene {
    WindowGroup { Gallery().tint(Color(red: 0.12, green: 0.56, blue: 0.49)) }
      .backgroundTask(.appRefresh(Schedule.identifier)) { await Schedule.refresh() }
  }
}
struct Entry: Identifiable, Hashable {
  let stamp: Stamp
  let date: Date
  let video: Bool
  var id: URL { stamp.url }
  var key: String { keyFor("\(id.path)|\(stamp.modified.timeIntervalSince1970)|\(stamp.bytes)") }
}
actor Library {
  static let shared = Library()
  let disk = LocalCache(URL.cachesDirectory.appendingPathComponent("nas.thumbs"))
  var writes = 0
  func clear() { disk.trim(0) }
  func cachedTile(_ item: Entry) -> UIImage? {
    guard let bytes = disk.get(item.key + ".jpg") else { return nil }
    return UIImage(data: bytes)
  }
  func scan(_ root: URL) async throws -> [Entry] {
    let files = try Inventory(root)
    var result = [Entry]()
    for stamp in files.all.values {
      try Task.checkCancellation()
      guard let type = UTType(filenameExtension: stamp.url.pathExtension) else { continue }
      let video = type.conforms(to: .movie)
      guard video || type.conforms(to: .image) else { continue }
      var entry = Entry(stamp: stamp, date: stamp.modified, video: video)
      let k = entry.key + ".time"
      if let data = disk.get(k), let date = try? JSONDecoder().decode(Date.self, from: data) {
        entry = Entry(stamp: stamp, date: date, video: video)
      } else {
        var when = stamp.modified
        if video {
          let asset = AVURLAsset(url: stamp.url)
          if let creation = try? await asset.load(.creationDate),
            let date = try? await creation.load(.dateValue)
          {
            when = date
          }
        } else {
          when = Self.captured(stamp)
        }
        entry = Entry(stamp: stamp, date: when, video: video)
        try? disk.put(JSONEncoder().encode(when), k)
      }
      result.append(entry)
    }
    disk.trim(268_435_456)
    return result.sorted { $0.date == $1.date ? $0.id.path < $1.id.path : $0.date > $1.date }
  }
  static func captured(_ stamp: Stamp) -> Date {
    autoreleasepool {
      guard
        let src = CGImageSourceCreateWithURL(
          stamp.url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
        let meta = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any]
      else { return stamp.modified }
      let e = meta[kCGImagePropertyExifDictionary as String] as? [String: Any]
      return Capture.time(
        e?["DateTimeOriginal"] as? String, e?["OffsetTimeOriginal"] as? String,
        Capture.time(
          e?["DateTimeDigitized"] as? String, e?["OffsetTimeDigitized"] as? String, stamp.modified))
    }
  }
  func render(_ item: Entry, _ pixels: Int) async -> UIImage? {
    if Task.isCancelled { return nil }
    let key = item.key + ".jpg"
    if pixels == 360, let data = disk.get(key), let image = UIImage(data: data) { return image }
    var photo: UIImage?
    if item.video {
      let g = AVAssetImageGenerator(asset: AVURLAsset(url: item.id))
      g.appliesPreferredTrackTransform = true
      g.maximumSize = CGSize(width: CGFloat(pixels), height: CGFloat(pixels))
      if let pair = try? await g.image(at: .zero) { photo = UIImage(cgImage: pair.image) }
    } else {
      photo = autoreleasepool {
        guard let src = CGImageSourceCreateWithURL(item.id as CFURL, nil),
          let c = CGImageSourceCreateThumbnailAtIndex(
            src, 0,
            [
              kCGImageSourceCreateThumbnailFromImageAlways: true,
              kCGImageSourceCreateThumbnailWithTransform: true,
              kCGImageSourceThumbnailMaxPixelSize: pixels,
              kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary)
        else { return nil }
        return UIImage(cgImage: c)
      }
    }
    if pixels == 360, let data = photo?.jpegData(compressionQuality: 0.82) {
      try? disk.put(data, key)
      writes += 1
      if writes % 64 == 0 { disk.trim(268_435_456) }
    }
    return photo
  }
}
struct Movie: View {
  let url: URL
  @State private var player: AVPlayer?
  var body: some View {
    VideoPlayer(player: player).onAppear { player = AVPlayer(url: url) }.onDisappear {
      player?.pause()
      player = nil
    }
  }
}
struct Picture: View {
  let item: Entry
  var full = false
  @State private var photo: UIImage?
  @State private var failed = false
  var body: some View {
    GeometryReader { g in
      ZStack {
        full ? Color.black : Color.secondary.opacity(0.09)
        if let photo {
          Image(uiImage: photo).resizable().aspectRatio(contentMode: full ? .fit : .fill)
        } else if failed {
          Image(systemName: "exclamationmark.triangle")
        } else {
          ProgressView()
        }
        if item.video && !full {
          Image(systemName: "play.circle.fill").foregroundStyle(.white).shadow(radius: 3)
        }
      }.frame(width: g.size.width, height: g.size.height).clipped()
    }.task(id: item) {
      photo = nil
      failed = false
      if full, !item.video, let tile = await Library.shared.cachedTile(item), !Task.isCancelled { photo = tile }
      let loaded = await Library.shared.render(item, full ? 2600 : 360)
      if !Task.isCancelled {
        photo = loaded
        failed = loaded == nil
      }
    }
  }
}

struct Gallery: View {
  @StateObject private var session = NativeSession()
  @Environment(\.scenePhase) private var phase
  @State private var keyDraft = ""
  @State private var confirmKey = false
  @State private var pinned = ""
  @AppStorage("automatic") private var automatic = false
  @AppStorage("cell") private var cellular = false
  @AppStorage("lastBG") private var lastBG = ""
  @AppStorage("scheduleError") private var scheduleError = ""
  @State private var enable = false
  @State private var deleting = false
  @State private var nasConfirm = false
  @State private var reviewing = false
  @State private var cleanup = [Receipt]()
  @State private var both = false
  @State private var deletingConfirmed = false
  @State private var acknowledged = false
  @State private var running: Task<Void, Never>?
  @State private var root: URL?
  @State private var scoped = false
  @State private var importing = false
  @State private var items = [Entry]()
  @State private var immersive = false
  @State private var selected: Entry?
  @State private var backlog = [String]()
  @State private var retryPending = false
  @State private var picks = [PhotosPickerItem]()
  @State private var busy = false
  @State private var status = ""
  @AppStorage("gallery.showSMBTab") private var showSMBTab = false
  @State private var tab = 2
  @State private var dense = false
  @State private var done = 0
  @State private var total = 0
  @State private var failures = [String]()
  @State private var scanError = ""
  @State private var picking = false
  @State private var confirm = false
  var body: some View {
    contentTabs
  }
  var contentTabs: some View {
    actions
      .background {
        if session.connected, let web = session.web {
          OfficialLogin(view: web).id(ObjectIdentifier(web))
            .frame(width: 1, height: 1).opacity(0).allowsHitTesting(false).accessibilityHidden(true)
        }
      }
      .task {
        guard root == nil else { return }
        if let url = try? Target.resolve(), url.startAccessingSecurityScopedResource() {
          root = url
          keyDraft = ""
          pinned = Target.publicKey(url)?.base64EncodedString() ?? ""
          if pinned.isEmpty {
            automatic = false
            Schedule.update()
          }
          scoped = true
          if automatic { start(auto: true) } else { await reload() }
        } else if automatic {
          status = "请重新选择备份目录"
          automatic = false
          Schedule.update()
        }
      }
  }
  var screens: some View {
    TabView(selection: $tab) {
      FnGateway(session: session).tabItem { Label("图库", systemImage: "photo.stack") }.tag(2)
      if showSMBTab {
      GeometryReader { g in
        let wide = Layout.split(g.size.width)
        HStack(spacing: 0) {
          if wide || selected == nil {
            NavigationStack {
              grid.navigationTitle("nas图库").toolbar {
                ToolbarItem(placement: .topBarLeading) {
                  Button {
                    importing = true
                  } label: {
                    Image(systemName: "folder")
                  }.disabled(busy).accessibilityLabel("选择目录")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                  Button {
                    dense.toggle()
                  } label: {
                    Image(systemName: dense ? "square.grid.2x2" : "square.grid.3x3")
                  }.accessibilityLabel("切换密度")
                  Button {
                    tab = 1
                  } label: {
                    Image(systemName: "icloud.and.arrow.up")
                  }.accessibilityLabel("备份")
                }
              }
            }.frame(width: wide && selected != nil ? g.size.width * 0.43 : nil)
          }
          if let current = selected {
            VStack(spacing: 0) {
              HStack {
                Text(current.id.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button(role: .destructive) {
                  deleting = true
                } label: {
                  Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                }.disabled(busy).accessibilityLabel("整理这张照片")
                Button {
                  immersive = true
                } label: {
                  Image(systemName: "arrow.up.left.and.arrow.down.right").frame(
                    width: 44, height: 44)
                }.accessibilityLabel("全屏看图")
                Button("完成") { selected = nil }.frame(minHeight: 44)
              }.padding(.horizontal)
              viewer(current, expanded: false)
              HStack {
                Button {
                  step(-1)
                } label: {
                  Image(systemName: "chevron.left").frame(width: 48, height: 48)
                }.accessibilityLabel("上一张")
                Spacer()
                Text(current.date, style: .date).font(.caption)
                Spacer()
                Button {
                  step(1)
                } label: {
                  Image(systemName: "chevron.right").frame(width: 48, height: 48)
                }.accessibilityLabel("下一张")
              }.padding(.horizontal)
            }.foregroundStyle(.white).background(Color.black)
          }
        }
      }.tabItem { Label("文件夹", systemImage: "folder") }.tag(0)
      }
      NavigationStack {
        backupHome
      }.tabItem { Label("备份", systemImage: "icloud.and.arrow.up") }.tag(1)
    }
  }
  private var accountLabel: some View {
    HStack(spacing: 14) {
      Image(systemName: "icloud.and.arrow.up.fill").font(.title2)
        .foregroundStyle(.teal).frame(width: 54, height: 54).galleryGlass()
      VStack(alignment: .leading, spacing: 5) {
        Text("飞牛账号备份").font(.headline).foregroundStyle(.primary)
        Text(session.connected ? session.server : "登录飞牛账号")
          .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        Text(session.connected ? "选择照片和视频" : "前往图库登录").font(.callout.weight(.medium)).foregroundStyle(.tint)
      }
      Spacer(minLength: 0)
    }.padding(.vertical, 8).contentShape(Rectangle())
  }
  private var backupHome: some View {
    Form {
      Section {
        if session.connected {
          NavigationLink { AccountBackup(session: session) } label: { accountLabel }
        } else {
          Button { tab = 2 } label: { accountLabel }.buttonStyle(.plain)
        }
      } footer: {
        Text("前台手动上传原件到 NASGallery-Uploads，无需 SMB。")
      }
      Section {
        NavigationLink { smbForm } label: {
          Label("SMB 共享文件夹", systemImage: "externaldrive.connected.to.line.below")
          Spacer()
          Text(automatic ? "自动备份中" : "可选").font(.footnote).foregroundStyle(.secondary)
        }
        if automatic {
          Text("先在 SMB 设置关闭自动备份，再使用账号上传。").font(.footnote).foregroundStyle(.orange)
        }
        if busy { ProgressView(value: Double(done), total: Double(max(1,total))) }
        if !status.isEmpty { Text("SMB · " + status).font(.caption) }
      } header: { Text("其他备份方式") }
      Section {
        Toggle("允许蜂窝网络备份", isOn: $cellular)
      } footer: { Text("默认仅在非计费 Wi-Fi 下备份。iCloud 原件下载由系统控制。") }
      storageControls
      Section { Text("nas图库 · 0.12.0 (14)").font(.caption).foregroundStyle(.secondary) }
    }.navigationTitle("备份")
  }
  private var smbForm: some View {
    Form {
          Section {
            Label(root?.lastPathComponent ?? "未连接", systemImage: "externaldrive")
            if let root {
              Text(root.path(percentEncoded: false)).font(.caption).foregroundStyle(.secondary)
            }
            Button("选择飞牛共享文件夹") { importing = true }.disabled(busy)
          } header: {
            Text("SMB 备份到")
          } footer: {
            Text("先在系统「文件」中连接 SMB。请选择飞牛相册已索引的目录，避免误存到本机或 iCloud。")
          }
          Section { Toggle("在主导航显示文件夹", isOn: $showSMBTab) }
          if let root { auditSettings(root) }
          preferences
          Section {
            Button("选择照片和视频") { Task { await authorize() } }.disabled(
              root == nil || busy || pinned.isEmpty)
            if !picks.isEmpty && !busy { Button("核对并备份 \(picks.count) 项") { confirm = true } }
            if busy && total > 0 { ProgressView(value: Double(done), total: Double(total)) }
            if !status.isEmpty { Text(status) }
            ForEach(failures.indices, id: \.self) { i in Text(failures[i]).font(.caption) }
          } footer: {
            Text("自动范围：非隐藏个人图库（含连拍）。保存原始资源，不含编辑历史。只有收到并核对 NAS 签名回执才计入本次双端通过。请保留手机原件。")
          }
    }.navigationTitle("SMB 备份").navigationBarTitleDisplayMode(.inline)
  }
  var lifecycle: some View {
    screens
      .task(id: phase) {
        if phase == .background { session.clearPreviews(); Schedule.update() }
        guard phase == .active else { return }
        while !Task.isCancelled {
          try? await Task.sleep(for: .seconds(60))
          if !Task.isCancelled && automatic && !busy && !reviewing && !picking && !importing
            && !deleting && !nasConfirm && selected == nil && picks.isEmpty
          {
            start(auto: true)
          }
        }
      }
      .confirmationDialog(
        "备份所有非隐藏的个人照片和视频至 \(root?.lastPathComponent ?? "")？", isPresented: $enable,
        titleVisibility: .visible
      ) {
        Button("授权并开始") { Task { await activate() } }
      } message: {
        Text("请先确认目录确实在飞牛 NAS 上。将核对已有文件，并复制缺少的原件。")
      }
      .confirmationDialog(
        selected?.id.lastPathComponent ?? "整理", isPresented: $deleting, titleVisibility: .visible
      ) {
        Button("仅将这个文件移到 NAS 回收站", role: .destructive) { nasConfirm = true }
        Button("恢复已核验原件到系统相册") { Task { await recoverOriginal() } }
        Button("联删 · 等待 NAS 独立核验", role: .destructive) {}.disabled(true)
      }
      .alert("只移动 NAS 当前文件？", isPresented: $nasConfirm) {
        Button("取消", role: .cancel) {}
        Button("移至回收站", role: .destructive) { Task { await nasMove() } }
      } message: {
        Text("不会删除手机原件。暂停该备份记录的自动上传，手动重新备份可恢复。")
      }
      .sheet(isPresented: $reviewing) { reviewSheet }
  }
  var actions: some View {
    lifecycle
      .fullScreenCover(isPresented: $immersive) {
        ZStack {
          Color.black
          if let current = selected {
            viewer(current, expanded: true)
          } else {
            Button("退出全屏") { immersive = false }
          }
        }.ignoresSafeArea().statusBarHidden(true).persistentSystemOverlays(.hidden)
          .accessibilityAction(.escape) { immersive = false }
      }
      .fileImporter(isPresented: $importing, allowedContentTypes: [.folder]) { result in
        do {
          let url = try result.get()
          automatic = false
          Schedule.update()
          cleanup = []
          picks = []
          if scoped { root?.stopAccessingSecurityScopedResource() }
          scoped = url.startAccessingSecurityScopedResource()
          root = url
          keyDraft = ""
          pinned = Target.publicKey(url)?.base64EncodedString() ?? ""
          if pinned.isEmpty {
            automatic = false
            Schedule.update()
          }
          selected = nil
          items = []
          status = ""
          failures = []
          do { try Target.remember(url) } catch { status = "目录无法保存，只支持本次手动备份" }
          Task { await reload() }
        } catch {
          status = error.localizedDescription
          tab = 1
        }
      }
      .photosPicker(
        isPresented: $picking, selection: $picks, maxSelectionCount: 100,
        matching: .any(of: [.images, .videos]), photoLibrary: .shared()
      )

      .confirmationDialog(
        "复制 \(picks.count) 项至 \(root?.lastPathComponent ?? "")？", isPresented: $confirm,
        titleVisibility: .visible
      ) {
        Button("开始备份") { start(auto: false) }
        Button("取消", role: .cancel) { picks = [] }
      }
  }
  var grid: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        if let root {
          Text("\(root.lastPathComponent)  ·  \(items.count) 项  ·  按拍摄时间").font(.caption)
            .foregroundStyle(.secondary)
        }
        if busy { ProgressView() }
        if !scanError.isEmpty { Text(scanError).foregroundStyle(.orange) }
        if items.isEmpty && !busy {
          ContentUnavailableView {
            Label(root == nil ? "打开飞牛相册" : "没有可显示的照片", systemImage: "photo.stack")
          } description: {
            Text("在系统「文件」中连接飞牛 SMB，再选择照片目录。")
          } actions: {
            Button("选择文件夹") { importing = true }.buttonStyle(.borderedProminent)
          }
        } else {
          let groups = Dictionary(grouping: items) { Calendar.current.startOfDay(for: $0.date) }
          LazyVStack(alignment: .leading, spacing: 14) {
            ForEach(groups.keys.sorted(by: >), id: \.self) { date in
              Text(date, format: .dateTime.year().month().day()).font(.headline)
              LazyVGrid(
                columns: [GridItem(.adaptive(minimum: dense ? 68 : 96), spacing: 4)], spacing: 4
              ) {
                ForEach(groups[date] ?? []) { entry in
                  Button {
                    selected = entry
                  } label: {
                    Picture(item: entry).aspectRatio(1, contentMode: .fit).clipShape(
                      RoundedRectangle(cornerRadius: 7)
                    ).overlay {
                      if selected == entry {
                        RoundedRectangle(cornerRadius: 7).strokeBorder(
                          Color.accentColor, lineWidth: 3)
                      }
                    }
                  }.buttonStyle(.plain).accessibilityLabel(entry.id.lastPathComponent)
                }
              }
            }
          }
        }
      }.padding(.horizontal, 12)
    }.refreshable { if !busy { await reload() } }
  }
  @ViewBuilder func viewer(_ current: Entry, expanded: Bool) -> some View {
    if current.video {
      Movie(url: current.id).id(current.id).overlay(alignment: .topTrailing) {
        if expanded {
          Button("完成") { immersive = false }.buttonStyle(.borderedProminent).padding(.top, 60)
            .padding(.trailing)
        }
      }
    } else {
      Picture(item: current, full: true).contentShape(Rectangle())
        .onTapGesture { immersive = !expanded }
        .gesture(
          DragGesture(minimumDistance: 25).onEnded { v in
            let t = v.translation
            switch PhotoSwipe.end(t.width, t.height, v.predictedEndTranslation.width, full: expanded) {
            case .next: step(1)
            case .previous: step(-1)
            case .close: immersive = false
            case .stay: break
            }
          }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(current.id.lastPathComponent))
        .accessibilityHint(Text(expanded ? "轻点退出全屏" : "轻点全屏看图"))
        .accessibilityAction { immersive = !expanded }
        .accessibilityAction(named: Text("下一张")) { step(1) }
        .accessibilityAction(named: Text("上一张")) { step(-1) }
    }
  }
  @MainActor func recoverOriginal() async {
    guard !busy, let root, let focus = selected else { return }
    busy = true
    tab = 1
    status = "下载并校验原始资源…"
    defer { busy = false }
    do {
      try await Sync.shared.restore(root, focus.stamp)
      status = "系统已接收原件，请到照片中核对。"
    } catch { status = "恢复未完成：" + error.localizedDescription }
  }
  func step(_ offset: Int) {
    if let selected, let i = items.firstIndex(of: selected), items.indices.contains(i + offset) {
      self.selected = items[i + offset]
    }
  }
  @MainActor func reload() async {
    guard let root else { return }
    busy = true
    scanError = ""
    total = 0
    defer { busy = false }
    do {
      items = try await Library.shared.scan(root)
      if let selected, !items.contains(selected) { self.selected = nil }
    } catch { scanError = "读取未完成：" + error.localizedDescription }
  }
  @MainActor func authorize() async {
    let p = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    guard p == .authorized || p == .limited else {
      status = "请在系统设置中允许读取照片。"
      return
    }
    picks = []
    picking = true
  }

  func auditSettings(_ url: URL) -> some View {
    Section {
      if !pinned.isEmpty {
        Label(
          "已绑定 · " + String(pinned.prefix(7)) + "…" + String(pinned.suffix(6)),
          systemImage: "checkmark.shield")
      }
      TextField("从飞牛「双端校验」复制公钥", text: $keyDraft).textInputAutocapitalization(.never)
        .autocorrectionDisabled().disabled(busy)
      Button(pinned.isEmpty ? "绑定 NAS 公钥" : "更换公钥") { confirmKey = true }.disabled(
        busy || keyDraft.isEmpty)
    } header: {
      Text("双端校验 · SHA-256")
    } footer: {
      Text("请在飞牛和这里选择同一个备份根目录。核对公钥后再绑定；绑定会关闭自动备份。回执通过 NASGallery-Verify 子目录传递。")
    }
    .alert("确认与飞牛页面的完整公钥一致？", isPresented: $confirmKey) {
      Button("取消", role: .cancel) {}
      Button("确认绑定") {
        guard !busy, root == url else { return }
        do {
          try Target.bind(keyDraft, url)
          pinned = Target.publicKey(url)?.base64EncodedString() ?? ""
          keyDraft = ""
          automatic = false
          Schedule.update()
          status = "已绑定，请手动备份一项验证"
        } catch { status = error.localizedDescription }
      }
    } message: {
      Text(keyDraft)
    }
  }
  @ViewBuilder var preferences: some View {
    Section {
      Toggle(
        "自动增量备份",
        isOn: Binding(
          get: { automatic },
          set: { v in
            if v {
              enable = true
            } else {
              automatic = false
              running?.cancel()
              Schedule.update()
            }
          })
      ).disabled(root == nil || pinned.isEmpty || (busy && !automatic))
      if busy && running != nil { Button("停止本次备份") { running?.cancel() } }
      Button("查看待核对清单") {
        Task {
          guard let root else { return }
          do {
            backlog = try await Sync.shared.pendingIDs(root)
            retryPending = true
          } catch { status = error.localizedDescription }
        }
      }.disabled(busy || root == nil || !picks.isEmpty)
        .alert("待核对 \(backlog.count) 项", isPresented: $retryPending) {
          Button("关闭", role: .cancel) {}
          if !backlog.isEmpty { Button("重试可见原件") { start(auto: false, retry: backlog) } }
        } message: {
          Text("仅反映已登记任务，不代表全库已备份。重试会重新读取对应照片和视频，并写入当前备份目录。")
        }
      if automatic { Button("立即核对") { start(auto: true) }.disabled(busy) }
      if !lastBG.isEmpty { Text("上次后台：" + lastBG).font(.footnote) }
      if !scheduleError.isEmpty { Text(scheduleError).font(.footnote) }
    } header: {
      Text("同步")
    } footer: {
      Text("默认仅非计费 Wi-Fi。前台定期检查，后台由 iOS 调度。浏览、系统文件提供器和 iCloud 正在传输的流量不受此开关完全控制。")
    }
    }
  @ViewBuilder private var storageControls: some View {
    Section {
      Button {
        Task { await review(linked: false) }
      } label: {
        Label("一键清理手机空间", systemImage: "iphone.gen3")
      }.disabled(true)
      Button("清除本机缩略图与日期缓存") {
        Task {
          session.clearPreviews()
          await Library.shared.clear()
          status = "缓存已清理"
        }
      }
    } footer: {
      Text("本版暂不开放手机清理与联删。待 NAS 和手机真机恢复验证后再开启。")
    }
  }
  var reviewSheet: some View {
    NavigationStack {
      List {
        Section {
          Text(both ? "NAS 原件将移至 nas图库回收站，同时删除系统相册对应项目。" : "仅删除系统相册原件，保留 NAS 文件。")
          Text("开启 iCloud 照片后，删除会同步至 iCloud 和其他设备。系统「最近删除」仍可能占用空间。文件提供器可能返回本地缓存。").foregroundStyle(
            .orange)
          Text(
            "原件总大小："
              + ByteCountFormatter.string(
                fromByteCount: cleanup.reduce(Int64(0)) { $0 + $1.size }, countStyle: .file)
              + "（非预计释放量）")
        }
        Section("已核对 \(cleanup.count) 项") {
          ForEach(cleanup) { row in
            VStack(alignment: .leading) {
              ForEach(row.files, id: \.url) { f in Text(f.url.lastPathComponent).font(.callout) }
            }
          }.onDelete { offsets in if !both { cleanup.remove(atOffsets: offsets) } }
        }
        Toggle("已在 NAS 端独立确认备份，并了解删除范围", isOn: $acknowledged)
        Button(both ? "同时移除两端原片" : "仅清理系统相册", role: .destructive) { deletingConfirmed = true }
          .disabled(!acknowledged || cleanup.isEmpty)
      }.navigationTitle(both ? "联删核对" : "清理手机空间").navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("取消") { reviewing = false } }
        }
        .alert("确认删除系统相册中的 \(cleanup.count) 项？", isPresented: $deletingConfirmed) {
          Button("取消", role: .cancel) {}
          Button("继续", role: .destructive) {
            reviewing = false
            Task { await commitRemoval() }
          }
        } message: {
          Text(both ? "NAS 文件也会移入回收站。" : "NAS 文件不变。iCloud 照片同步删除。")
        }
    }
  }

  @MainActor func activate() async {
    guard !busy, let root else { return }
    guard (try? Target.resolve().path) == root.path else {
      status = "请重新选择可保存的文件夹"
      return
    }
    guard await PHPhotoLibrary.requestAuthorization(for: .readWrite) == .authorized else {
      status = "自动备份需要完整照片权限"
      return
    }
    automatic = true
    Schedule.update()
    start(auto: true)
  }
  @MainActor func start(auto: Bool, retry: [String]? = nil) {
    guard !busy, let root, !reviewing else { return }
    let ids = retry ?? picks.compactMap(\.itemIdentifier)
    if !auto && retry == nil && (ids.isEmpty || ids.count != picks.count) {
      status = "部分照片没有读取权限"
      return
    }
    busy = true
    failures = []
    done = 0
    total = 0
    status = "核对目录和原件…"
    running = Task {
      defer {
        busy = false
        running = nil
      }
      do {
        let report = try await Sync.shared.run(root, ids: auto ? nil : ids) { n, count in
          done = n
          total = count
          status = "已检查 \(n) / \(count)"
        }
        status = report.summary
        failures = report.errors
        if !auto { picks = [] }
        if report.added > 0 || items.isEmpty { await reload() }
      } catch is CancellationError { status = "已停止，未完成任务留待复核" } catch {
        status = error.localizedDescription
      }
    }
  }
  @MainActor func review(linked: Bool) async {
    guard let root, !busy else { return }
    let focus = linked ? selected?.stamp : nil
    if linked && focus == nil { return }
    tab = 1
    busy = true
    defer { busy = false }
    both = linked
    acknowledged = false
    cleanup = []
    status = "正在逐字节核验，请保持连接…"
    do {
      cleanup = try await Sync.shared.candidates(root, selected: focus)
      guard !cleanup.isEmpty, !linked || cleanup.count == 1 else {
        status = "没有可安全处理的记录，请先完成备份核对。"
        return
      }
      status = "已核验 \(cleanup.count) 项"
      reviewing = true
    } catch { status = error.localizedDescription }
  }
  @MainActor func commitRemoval() async {
    guard !busy, let root, acknowledged else { return }
    busy = true
    status = "再次核验原件…"
    defer {
      busy = false
      cleanup = []
      acknowledged = false
    }
    do {
      try await Sync.shared.remove(root, cleanup, both: both)
      status = both ? "已移入 NAS 回收站，系统相册已删除" : "已向系统删除 \(cleanup.count) 项，NAS 不变"
    } catch { status = "操作未完成：" + error.localizedDescription }
    if both {
      selected = nil
      await reload()
    }
  }
  @MainActor func nasMove() async {
    guard !busy, let root, let selected else { return }
    busy = true
    tab = 1
    defer { busy = false }
    do {
      try await Sync.shared.nasOnly(root, selected.stamp)
      status = "已移入 nas图库回收站"
      self.selected = nil
      await reload()
    } catch { status = error.localizedDescription }
  }
}