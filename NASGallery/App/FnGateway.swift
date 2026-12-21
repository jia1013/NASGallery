import SafariServices
import SwiftUI

private struct OfficialPortal: UIViewControllerRepresentable {
  let url: URL
  func makeUIViewController(context: Context) -> SFSafariViewController {
    SFSafariViewController(url: url)
  }
  func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
struct FnGateway: View {
  @AppStorage("gallery.trusted.origin") private var saved = ""
  @State private var input = ""
  @State private var show = false
  @State private var confirm = false
  var body: some View {
    NavigationStack {
      Form {
        Section {
          Label("飞牛账号 · 只读预览", systemImage: "lock.shield")
          Text("由飞牛登录页验证身份。此入口不会读取密码，也不会启动备份或删除照片。")
        }
        Section {
          TextField("https://你的飞牛域名:端口", text: $input).keyboardType(.URL)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
          Button("打开飞牛登录页") { confirm = true }.disabled(GatewayAddress.gallery(input) == nil)
          if !saved.isEmpty {
            Button("忘记此地址") {
              saved = ""
              input = ""
            }
          }
        } header: {
          Text("fnOS 的 HTTPS 地址")
        } footer: {
          Text("请输入证书有效的飞牛主页地址，不是 SMB 地址。请先在飞牛桌面授权备份目录。忘记地址不会退出飞牛账号。")
        }
        ImportLiveSection()
        Section { Text("旧版「照片」「备份」仍使用独立的文件夹授权。登录本页不会更改其设置。") }
      }.navigationTitle("飞牛图库")
    }.onAppear { if input.isEmpty { input = saved } }
      .alert("请核对飞牛服务器", isPresented: $confirm) {
        Button("取消", role: .cancel) {}
        Button("继续") {
          saved = input
          show = true
        }
      } message: {
        Text(GatewayAddress.gallery(input)?.absoluteString ?? "")
      }
      .sheet(isPresented: $show) {
        if let url = GatewayAddress.gallery(saved) { OfficialPortal(url: url).ignoresSafeArea() }
      }
  }
}