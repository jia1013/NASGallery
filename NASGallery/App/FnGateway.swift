import SwiftUI

struct FnGateway: View {
  @ObservedObject var session: NativeSession
  @AppStorage("gallery.trusted.origin") private var remote = ""
  @AppStorage("gallery.trusted.homeLAN") private var lan = ""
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
      if session.connected {
        gallery.background(Color(uiColor: .systemBackground))
      } else if !session.login {
        setup
      }
    }.onAppear {
      if input.isEmpty {
        input = lan.isEmpty ? remote : lan
        local = !lan.isEmpty || remote.isEmpty
      }
    }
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
          Button("连接飞牛图库") { confirm = true }.disabled(GatewayAddress.home(input) == nil)
          if !session.message.isEmpty {
            Text(session.message).font(.footnote).foregroundStyle(.secondary)
          }
        } header: {
          Text("飞牛账号")
        } footer: {
          Text("首次请在应用内的飞牛官方页面登录。登录后点「进入图库」。仅支持授权给 nas图库 的目录，不自动切换服务器。")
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
            ? "\nHTTP 不验证服务器身份，请仅在可信家庭网络或经确认的 Tailscale 连接中登录。" : ""))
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
  func browser(wide: Bool) -> some View {
    NavigationStack {
      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 10) {
            HStack {
              Text(session.server).lineLimit(1)
              Spacer()
              Text("\(session.rows.count) 项")
            }.font(.caption).foregroundStyle(.secondary).id("top")
            if session.listing && !session.appending { ProgressView() }
            if !session.message.isEmpty { Text(session.message).font(.footnote) }
            if session.rows.isEmpty && !session.listing {
              ContentUnavailableView("这里还没有照片", systemImage: "photo.stack")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 94), spacing: 4)], spacing: 4) {
              ForEach(session.rows) { item in
                Button {
                  if item.folder {
                    Task { await session.load(item.path, 0) }
                  } else {
                    session.selected = item
                    if !wide { returnToGrid = true; expanded = true }
                  }
                } label: {
                  NativeTile(session: session, item: item).aspectRatio(1, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 8)).overlay {
                      if session.selected == item {
                        RoundedRectangle(cornerRadius: 8).strokeBorder(
                          Color.accentColor, lineWidth: 3)
                      }
                    }
                }.buttonStyle(.plain).accessibilityLabel(item.name)
              }
            }
            if let next = session.next {
              let ticket = GalleryPaging(folder: session.folder, offset: next)
              Group {
                if session.pageFailed {
                  Button("加载失败，轻点重试") { Task { await session.appendPage(ticket, retry: true) } }
                } else if session.appending {
                  ProgressView("正在加载…").controlSize(.small)
                } else { Color.clear }
              }.frame(maxWidth: .infinity).frame(height: 44)
            }
          }.padding(.horizontal, 10)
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
        .refreshable { await session.load(session.folder, 0) }
      }.navigationTitle(
        session.folder.isEmpty ? "nas图库" : (session.folder as NSString).lastPathComponent
      ).navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .topBarLeading) {
            if !session.folder.isEmpty {
              Button {
                let p = session.folder.split(separator: "/").dropLast().joined(separator: "/")
                Task { await session.load(p, 0) }
              } label: {
                Image(systemName: "chevron.left")
              }.accessibilityLabel("上一级")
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