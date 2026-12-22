import SwiftUI
import PhotosUI
import Photos
import CryptoKit
import WebKit
import UIKit

struct AccountBackup:View {
 @ObservedObject var session:NativeSession
 @State private var pin=""
 @State private var draft=""
 @State private var confirm=false
 @State private var confirmKey=false
 @State private var picking=false
 @State private var picks=[PhotosPickerItem]()
 @State private var status=""
 @State private var running:Task<Void,Never>?
 @State private var progress=0.0
 @State private var backlog=[String]()
 @State private var requested=[String]()
 @State private var serverStatus=""
 @Environment(\.scenePhase) private var phase
 @AppStorage("automatic") private var smb=false
 var pinID:String{"direct.verify."+keyFor(session.root?.absoluteString ?? "")}
 var body:some View {
  Form {
   Section("当前飞牛账号 · 手动备份"){
    Text(session.root?.absoluteString ?? "未连接")
    Label(AccountWire.target,systemImage:"folder")
    Text("请先在已授权的照片根目录内新建这个子目录，仅给该子目录读写权限。请保持前台。不会扫描旧目录去重，同一原名和内容在这里不会重复写入。")
    if smb {Text("请先关闭「备份 → SMB 共享文件夹」里的自动备份，避免两条通道同时运行。").foregroundStyle(.orange)}
   }
   Section("绑定 NAS 校验公钥") {
    Text("打开飞牛桌面「nas图库 → 双端校验」，逐字核对完整公钥后再绑定。").font(.footnote).foregroundStyle(.secondary)
    if !serverStatus.isEmpty {Text(serverStatus).font(.caption)}
    Button("检查 NAS 账号备份目录与校验公钥") { Task { await inspect() } }.disabled(!session.connected || running != nil)
    if !pin.isEmpty {Text("当前公钥："+pin).font(.caption.monospaced())}
    TextField("粘贴飞牛端双端校验公钥",text:$draft).textInputAutocapitalization(.never).autocorrectionDisabled()
    Button("核对并绑定"){confirmKey=true}.disabled(running != nil || Data(base64Encoded:draft.trimmingCharacters(in:.whitespacesAndNewlines))?.count != 32)
   }
   Section {
    Button("选择照片或视频") {Task{let p=await PHPhotoLibrary.requestAuthorization(for:.readWrite);if p == .authorized || p == .limited {picking=true}else{status="请授权读取原件"}}}
    if !picks.isEmpty {Button("核对并上传 \(picks.count) 项") {let ids=picks.compactMap(\.itemIdentifier);guard ids.count==picks.count else {status="部分项目未授权，请重新选择。";return};requested=ids;confirm=true}}
    if !backlog.isEmpty {Button("重试未完成的 \(backlog.count) 项"){requested=backlog;confirm=true}}
   }.disabled(running != nil || smb || pin.isEmpty || !session.connected)
   if running != nil{ProgressView(value:progress);Button("停止本次备份"){running?.cancel()}}
   if !status.isEmpty {Text(status)}
  }.navigationTitle("账号备份").navigationBarTitleDisplayMode(.inline)
   .onAppear{pin=UserDefaults.standard.string(forKey:pinID) ?? "";refresh();Task{await inspect()}}
   .onDisappear{running?.cancel()}
   .onChange(of: phase) { _, value in if value == .background { running?.cancel() } }
   .photosPicker(isPresented:$picking,selection:$picks,maxSelectionCount:20,matching:.any(of:[.images,.videos]),photoLibrary:.shared())
   .alert("与飞牛桌面上显示的完整公钥一致？",isPresented:$confirmKey){Button("取消",role:.cancel){};Button("绑定"){pin=draft.trimmingCharacters(in:.whitespacesAndNewlines);UserDefaults.standard.set(pin,forKey:pinID);draft="";picks=[];refresh()}}message:{Text(draft)}
   .confirmationDialog("上传 \(requested.count) 项原件到 \(session.server) / \(AccountWire.target)？",isPresented:$confirm,titleVisibility:.visible){Button("确认上传"){start()};Button("取消",role:.cancel){}}message:{Text("请确认设备与网络可信。HTTP 不加密原件。备份会占用 NAS 空间，不删除手机照片。")}
 }
 func refresh(){guard let origin=session.root,!pin.isEmpty else{backlog=[];return};do{backlog=Array(try PendingStore(AccountBackup.folder(origin,pin)).ids)}catch{status="待处理清单读取失败"}}
 func inspect() async {
  do {
   let gen = session.generation
   let raw=try await session.data(.audit,"")
   guard gen == session.generation, session.connected, running == nil else { return }
   let d=try JSONDecoder().decode(Diagnostic.self,from:raw)
   guard let fresh=Data(base64Encoded:d.key),fresh.count==32 else {serverStatus="NAS 校验密钥未就绪："+d.status;return}
   let old=pin.isEmpty ? nil : Data(base64Encoded:pin)
   if old != nil && old != fresh {pin="";UserDefaults.standard.removeObject(forKey:pinID);serverStatus="NAS 公钥已变化。请核对新公钥后重新绑定。"}
   else {serverStatus="NAS 校验密钥可用："+d.status;draft=d.key}
  } catch {serverStatus="无法读取 NAS 账号备份状态："+error.localizedDescription}
 }
 nonisolated static func folder(_ origin:URL,_ pin:String)->URL{URL.applicationSupportDirectory.appendingPathComponent("GatewayBackup/"+keyFor(origin.absoluteString+"|"+pin))}
 func start(){
  guard !smb,running==nil,let origin=session.root,let key=Data(base64Encoded:pin),key.count==32 else{return}
  let gen=session.generation,ids=requested;let dir=Self.folder(origin,pin);progress=0;status="准备原件…"
  running=Task{
   defer{running=nil;refresh()}
   do{
    let count=try await Sync.shared.sendAccount(ids,dir,key,{job in try await session.post(job,gen)}, {i,f in status="正在上传或复核 \(i+1)/\(ids.count)";progress=(Double(i)+f)/Double(ids.count)})
    status="双端通过 \(count)/\(ids.count) 项" + (count == ids.count ? " · NASGallery-Uploads" : " · 未授权或原件不完整的项目仍在待处理清单")
    progress=Double(count)/Double(max(1,ids.count));picks=[]
   }catch is CancellationError{status="已停止，未完成项目可重试。"}catch{status="未全部完成："+error.localizedDescription+"。已写入部分原件时，可重新核对。"}
  }
 }
}
extension NativeSession {
 func post(_ job:AccountWire.Job,_ gen:UUID)async throws->Data {
  guard connected,gen==generation,let view=web,let root,let page=view.url,NativeAPI.same(root,page),UIApplication.shared.applicationState == .active else{throw GalleryFault.login}
  try Link.shared.check()
  let encoded=String(decoding:try JSONEncoder().encode(job),as:UTF8.self)
  let text:String=try await withCheckedThrowingContinuation{c in
   view.callAsyncJavaScript(AccountWire.script,arguments:["payload":encoded],in:nil,in:.defaultClient){r in
    switch r {case .success(let value): c.resume(returning:value as? String ?? "error:500");case .failure(let e):c.resume(throwing:e)}
   }
  }
  try Task.checkCancellation()
  guard connected, UIApplication.shared.applicationState == .active,gen==generation,view===web,let end=view.url,NativeAPI.same(root,end) else{throw GalleryFault.login}
  if text=="error:401" { disconnect(false);throw GalleryFault.login }
  if text=="error:403"{throw AuditFailure.denied};if text=="error:409"{throw AuditFailure.mismatch};if text.hasPrefix("error:"){throw GalleryFault.server}
  return Data(text.utf8)
 }
}
extension Sync {
 func sendAccount(_ ids:[String],_ folder:URL,_ key:Data,_ send:@escaping @MainActor(AccountWire.Job)async throws->Data,_ advance:@escaping @MainActor(Int,Double)->Void) async throws->Int {
  try acquire();defer{locked=false}
  func check()throws{try Link.shared.check();if Target.prefs.bool(forKey:"automatic"){throw CancellationError()}}
  let pin=key.base64EncodedString();var queue=try PendingStore(folder);try queue.begin(ids)
  var verified = 0
  for (i,id) in ids.enumerated(){
   try check();await advance(i,0)
   guard let asset=PHAsset.fetchAssets(withLocalIdentifiers:[id],options:nil).firstObject,
         let parts=try? originals(asset) else { continue }
   var proofs=[NASProof.Part]()
   for (idx,part) in parts.enumerated(){
    let temp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString);defer{try? FileManager.default.removeItem(at:temp)}
    try check();try await export(part,into:temp,network:true);let sha=try digest(temp),n=try Stamp(temp).bytes
    let name=try AccountWire.filename(part.originalFilename,sha)
    guard n>0 else{throw AuditFailure.mismatch}
    let handle=try FileHandle(forReadingFrom:temp);defer{try? handle.close()};let uploadID=UUID().uuidString.lowercased();var at=0
    var completed=false
    defer { if !completed { Task { try? await send(AccountWire.cancel(uploadID,pin)) } } }
    while at<n {
     try check()
     let checkpoint=at
     guard let chunk=try handle.read(upToCount:min(262144,n-at)),!chunk.isEmpty else{throw AuditFailure.mismatch}
     let job=AccountWire.Job(key:pin,op:"chunk",nonce:uploadID,name:name,offset:checkpoint,total:n,data:chunk)
     let result = try await send(job)
     let next=try JSONDecoder().decode(AccountWire.Next.self,from:result).next
     guard AccountWire.validNext(next,checkpoint,chunk.count,n) else{throw AuditFailure.mismatch};at=next
     await advance(i,(Double(idx)+Double(at)/Double(n))*0.98/Double(parts.count))
    }
    completed=true
    proofs.append(.init(path:AccountWire.target+"/"+name,bytes:n,sha256:sha))
   }
   try check();let challenge=UUID().uuidString.lowercased()
   let receipt=try await send(AccountWire.Job(key:pin,op:"verify",nonce:challenge,paths:proofs.map(\.path)))
   try NASProof.validate(receipt,publicKey:key,challenge:challenge,expected:proofs)
   try check();guard let now=PHAsset.fetchAssets(withLocalIdentifiers:[id],options:nil).firstObject,now.modificationDate==asset.modificationDate,now.mediaSubtypes==asset.mediaSubtypes else{throw AuditFailure.stale}
   let record=DirectRecord(version:1,id:id,time:Date(),roles:try parts.map{try role($0)},names:parts.map(\.originalFilename),types:parts.map(\.uniformTypeIdentifier),resources:proofs,key:key,signature:receipt)
   try check()
   try LocalCache(folder).put(JSONEncoder().encode(record),keyFor(id)+".verified")
   queue.finished(id);try queue.flush();verified += 1
  };return verified
 }
}
private struct Diagnostic: Decodable { let key:String; let status:String }
private struct DirectRecord:Codable {
 let version:Int,id:String,time:Date,roles:[OriginalPlan.Role],names:[String],types:[String],resources:[NASProof.Part],key:Data,signature:Data
}