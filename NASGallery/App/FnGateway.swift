import SwiftUI

struct FnGateway: View {
  @ObservedObject var session: NativeSession
  @AppStorage("gallery.trusted.origin") private var remote = ""
  @AppStorage("gallery.trusted.homeLAN") private var lan = ""
  @AppStorage("gallery.wall.resume") private var resume = true
  @State private var local = true
  @State private var input = ""
  @State private var confirm = false
  @State private var expanded = false
  @State private var nearEnd = false
  @State private var returnToGrid = false
  @State private var settings = false
  @AppStorage("nas.dual.preview") private var sidePreview=false
  var body: some View {
    ZStack {
      if !session.connected, let web = session.web {
        OfficialLogin(view: web).id(ObjectIdentifier(web)).opacity(session.login ? 1 : 0)
          .allowsHitTesting(session.login).accessibilityHidden(!session.login)
          .safeAreaInset(edge: .top) { if session.login { loginBar } }
      }
      if session.resuming {
        ZStack {
          Color(uiColor: .systemBackground).ignoresSafeArea()
          VStack(spacing: 14) {
            ProgressView("正在打开照片…")
            Button("取消连接") { session.disconnect(false) }.font(.callout)
          }
        }
      }
      if session.connected {
        gallery.background(Color(uiColor: .systemBackground))
      } else if !session.login {
        setup
      }
    }.onAppear {
      session.resumeOnce(lan: lan, remote: remote)
      if input.isEmpty {
        input = lan.isEmpty ? remote : lan
        local = !lan.isEmpty || remote.isEmpty
      }
    }
    .onChange(of: session.selected) { _, item in if item == nil { expanded = false } }
    .onChange(of: session.connected) { _, v in
      if !v {
        expanded = false
        returnToGrid = false
        settings = false
      }
    }
    .sheet(isPresented: $settings) {
      NavigationStack {
        Form {
          Section("已连接") {
            Text(session.server)
            Button("切换服务器") { session.disconnect(false) }
            Button("忘记此设备登录", role: .destructive) { session.disconnect(true) }
          }
          Toggle("启动时连接上次使用的飞牛", isOn: $resume)
          Toggle("展开时先分栏预览",isOn:$sidePreview)
          NavigationLink("账号备份 · 手动选择原件") { AccountBackup(session: session) }
          ImportLiveSection()
        }.navigationTitle("图库设置").toolbar { Button("完成") { settings = false } }
      }
    }
    .fullScreenCover(isPresented: $expanded,onDismiss:{if returnToGrid || !sidePreview {session.selected=nil}; returnToGrid=false}) {
      if session.connected, let current = session.selected {
        NativeViewer(session: session, item: current, full: true, expand: { expanded = false }).id(
          current.id
        ).background(Color.black.ignoresSafeArea()).statusBarHidden(true)
      }
    }
  }
  var setup: some View {
    NavigationStack {
      Form {
        Section {
          Picker("连接方式", selection: $local) {
            Text("局域网").tag(true)
            Text("远程").tag(false)
          }.pickerStyle(.segmented)
            .onChange(of: local) { _, v in input = v ? lan : remote }
          TextField("http://内网IP:5666 或 https://域名", text: $input).keyboardType(.URL)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
          Toggle("启动时连接上次使用的飞牛", isOn: $resume)
          Button("连接飞牛图库") { confirm = true }.disabled(GatewayAddress.home(input) == nil)
          if !session.message.isEmpty {
            Text(session.message).font(.footnote).foregroundStyle(.secondary)
          }
        } header: {
          Text("飞牛账号")
        } footer: {
          Text("首次请在飞牛官方页面登录。会话有效时直接打开照片墙；不会自动切换服务器。")
        }
        ImportLiveSection()
        Section { Text("登录后，点云朵「备份」可直接选原件上传，无需连接 SMB。") }
      }.navigationTitle("nas图库")
    }.alert("确认连接这台飞牛？", isPresented: $confirm) {
      Button("取消", role: .cancel) {}
      Button("连接") {
        guard let url = GatewayAddress.home(input) else { return }
        if local { lan = input } else { remote = input }
        session.start(url)
      }
    } message: {
      Text(
        input
          + (GatewayAddress.home(input)?.scheme == "http"
            ? "\nHTTP 不加密且不验证服务器身份。仅在可信网络使用；开启自动连接后，启动时会访问此地址。" : ""))
    }
  }
  var loginBar: some View {
    VStack(spacing: 4) {
      HStack {
        Button("返回") { session.disconnect(false) }
        Spacer()
        Text(session.server).lineLimit(1).font(.caption)
        Spacer()
        Button("进入图库") { Task { await session.enter() } }.disabled(
          session.connecting || session.listing)
      }.frame(minHeight: 44)
      if !session.message.isEmpty { Text(session.message).font(.caption).lineLimit(3) }
    }.padding(.horizontal).padding(.bottom, 6).background(.regularMaterial)
  }
  var gallery: some View {
    GeometryReader { geo in
      let wide = sidePreview && Layout.split(geo.size.width)
      HStack(spacing: 0) {
        if wide || session.selected == nil || expanded || returnToGrid {
          browser(wide: wide).frame(width: wide && session.selected != nil ? geo.size.width * 0.41 : nil)
        }
        if !expanded, !returnToGrid, let item = session.selected {
          NativeViewer(session: session, item: item, full: false, expand: { returnToGrid = !wide; expanded = true }).id(
            item.id)
        }
      }
    }
  }
  private func tile(_ item: RemoteItem, wide: Bool) -> some View {
    Button {
      session.selected = item
      if !wide { returnToGrid = true; expanded = true }
    } label: {
      NativeTile(session: session, item: item).aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay {
          if session.selected == item {
            RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor, lineWidth: 3)
          }
        }
    }.buttonStyle(.plain).accessibilityLabel(item.name)
  }
  private var wallStatus: some View {
    VStack(spacing: 10) {
      if let count = session.indexing {
        ProgressView()
        Text("正在整理时间轴 · 已找到 \(count) 项").font(.subheadline)
        Text("首次整理可能需要一点时间").font(.caption).foregroundStyle(.secondary)
      } else if session.listing && !session.appending {
        ProgressView("正在打开照片墙…")
      } else if session.firstPageFailed {
        Text(session.message).font(.callout)
        Button("刷新时间轴") { Task { await session.loadWall(reload: true) } }
      } else if session.rows.isEmpty {
        ContentUnavailableView("还没有照片", systemImage: "photo.on.rectangle.angled",
          description: Text("检查飞牛照片目录授权，或下拉刷新。"))
      }
    }.multilineTextAlignment(.center).padding(.horizontal)
  }
  @ViewBuilder private var more: some View {
    if let next = session.next {
      let ticket = GalleryPaging(folder: session.folder, offset: next)
      Group {
        if session.pageFailed {
          Button("加载失败，轻点重试") { Task { await session.appendPage(ticket, retry: true) } }
        } else if session.appending { ProgressView().controlSize(.small) }
        else { Color.clear }
      }.frame(maxWidth: .infinity).frame(height: 44)
    }
  }
  func browser(wide: Bool) -> some View {
    NavigationStack {
      ScrollViewReader { proxy in
        ScrollView {
          VStack(spacing: 0) {
            Color.clear.frame(height: 1).id("top")
            if session.rows.isEmpty { wallStatus.padding(.top, 40) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 94), spacing: 3)], spacing: 3,
                      pinnedViews: [.sectionHeaders]) {
              ForEach(session.wallDays) { day in
                Section {
                  ForEach(day.rows) { item in tile(item, wide: wide) }
                } header: {
                  HStack {
                    Text(day.title).font(.headline)
                    Spacer()
                    Image(systemName: "calendar").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                  }.padding(.horizontal, 10).padding(.vertical, 9)
                    .background(.regularMaterial).accessibilityAddTraits(.isHeader)
                }
              }
            }.padding(.horizontal, 3)
            more
          }
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
          geometry.containerSize.height > 0 && geometry.contentSize.height > 0 &&
            GalleryPaging.nearEnd(remaining: geometry.contentSize.height - geometry.visibleRect.maxY)
        } action: { _, close in nearEnd = close }
        .task(id: nearEnd && !expanded ? session.pageRequest : nil) {
          guard nearEnd, !expanded, let page = session.pageRequest else { return }
          do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
          guard nearEnd, !expanded, !Task.isCancelled else { return }
          Task { await session.appendPage(page) }
        }
        .onChange(of: session.folder) { _, _ in proxy.scrollTo("top", anchor: .top) }
        .refreshable { await session.loadWall(reload: true) }
      }.navigationTitle("照片")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
          ToolbarItem(placement: .topBarLeading) {
            if session.wallTotal > 0 {
              Text("共 \(session.wallTotal) 项").font(.caption).foregroundStyle(.secondary)
            }
          }
          ToolbarItem(placement: .topBarTrailing) {
            Button {
              settings = true
            } label: {
              Image(systemName: "person.crop.circle")
            }.accessibilityLabel("图库设置")
          }
        }
    }
  }
}
struct NativeTile: View {
  @ObservedObject var session: NativeSession
  let item: RemoteItem
  @State private var photo: UIImage?
  @State private var failed = false
  var body: some View {
    GeometryReader { g in
      ZStack {
        Color.secondary.opacity(0.12)
        if item.folder || (item.video && failed) {
          VStack {
            Image(systemName: item.folder ? "folder.fill" : "play.circle").font(.title2)
              .foregroundStyle(Color.accentColor)
            Text(item.name).font(.caption2).lineLimit(2).multilineTextAlignment(.center)
          }.padding(5)
        } else if let photo {
          Image(uiImage: photo).resizable().scaledToFill().frame(
            width: g.size.width, height: g.size.height
          ).clipped()
        } else if failed {
          Image(systemName: "photo.badge.exclamationmark")
        } else {
          ProgressView()
        }
      }.frame(width: g.size.width, height: g.size.height)
      .overlay(alignment: .bottomLeading) {
        if item.video && photo != nil {
          Image(systemName: "play.fill").font(.caption2.bold()).foregroundStyle(.white)
            .frame(width: 24, height: 24).background(.black.opacity(0.52), in: Circle()).padding(5)
        }
      }.overlay(alignment: .topLeading) {
        if !item.state.isEmpty {
          Text(item.live ? "◎ LIVE" : "配对待核对").font(.caption2.bold()).padding(4).background(
            .black.opacity(0.65), in: Capsule()
          ).foregroundStyle(.white).padding(4)
        }
      }
    }.task(id: session.previewEpoch.uuidString + item.path) {
      failed = false; photo = nil
      guard !item.folder else { return }
      do { photo = try await session.image(item, large: false) } catch {
        if !Task.isCancelled { failed = true }
      }
    }
  }
}