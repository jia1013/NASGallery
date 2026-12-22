import Foundation

struct RemoteItem: Decodable, Identifiable, Hashable {
  let name: String, path: String, folder: Bool, motion: String, state: String
  var day: String? = nil
  enum CodingKeys: String, CodingKey {
    case day = "Day"
    case name = "Name"
    case path = "Path"
    case folder = "Folder"
    case motion = "Motion"
    case state = "State"
  }
  var id: String { path }
  var video: Bool {
    !folder && ["mov", "mp4", "m4v"].contains((name as NSString).pathExtension.lowercased())
  }
  var live: Bool { !folder && !video && !motion.isEmpty && state == "LIVE" }
}
struct RemotePage: Decodable {
  let rows: [RemoteItem]
  let more: Bool
  let next: Int
}
enum GalleryFault: String, LocalizedError {
  case login = "登录未生效或目录尚未授权，请在飞牛首页登录后重试。"
  case server = "无法读取飞牛图库。请检查地址、网络和 NAS 配套应用。"
  case media = "无法预览，可尝试下载原件。"
  case verify = "下载不完整或校验不符，已停止导出。"
  case unsafe = "地址变化或返回数据无效，请重新连接。"
  var errorDescription: String? { rawValue }
}
enum NativeAPI {
  enum Request: String { case list, small, large, original, digest, info, audit, timeline }
  static func same(_ base: URL, _ url: URL) -> Bool {
    func port(_ u: URL) -> Int { u.port ?? (u.scheme == "https" ? 443 : 80) }
    return url.user == nil && url.password == nil && base.scheme == url.scheme
      && base.host?.lowercased() == url.host?.lowercased() && port(base) == port(url)
  }
  static func valid(_ s: String) -> Bool {
    !s.isEmpty && !s.contains("\\") && !s.contains("\0")
      && s.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
        !$0.isEmpty && !$0.hasPrefix(".")
      }
  }
  static func route(_ op: Request, _ path: String, _ offset: Int = 0) throws -> String {
    if op == .timeline {
      guard offset >= 0, offset <= 500000, (path.isEmpty && offset == 0) || WallPage.token(path) else { throw GalleryFault.unsafe }
      return "/app/nasgallery/timeline?start=\(offset)" + (path.isEmpty ? "" : "&snapshot=" + path)
    }
    if op == .audit { guard path.isEmpty && offset == 0 else {throw GalleryFault.unsafe}; return "/app/nasgallery/audit" }
    guard offset >= 0, valid(path) || (path.isEmpty && op == .list) else {
      throw GalleryFault.unsafe
    }
    var u = URLComponents()
    u.path = "/app/nasgallery/" + (op == .list ? "list" : "photo")
    var q = [URLQueryItem(name: "p", value: path)]
    switch op {
    case .audit, .timeline: throw GalleryFault.unsafe
    case .list: q.append(.init(name: "start", value: String(offset)))
    case .large, .small: q.append(.init(name: "preview", value: op.rawValue))
    case .original: q.append(.init(name: "download", value: "1"))
    case .info: q.append(.init(name:"info",value:"1"))
    case .digest: q.append(.init(name: "digest", value: "1"))
    }
    u.queryItems = q
    guard let url = u.string else { throw GalleryFault.unsafe }
    return url.replacingOccurrences(of: "+", with: "%2B")
  }
  static func decode(_ data: Data, folder: String, offset: Int) throws -> RemotePage {
    let parent = folder.isEmpty ? "" : folder + "/"
    guard let p = try? JSONDecoder().decode(RemotePage.self, from: data), offset >= 0,
      p.next >= offset, p.next - offset == p.rows.count, p.rows.count <= 48,
      !p.more || !p.rows.isEmpty, Set(p.rows.map(\.id)).count == p.rows.count
    else { throw GalleryFault.unsafe }
    for item in p.rows {
      guard valid(item.path), !item.name.contains("/"), item.path == parent + item.name else {
        throw GalleryFault.unsafe
      }
      if !item.motion.isEmpty {
        guard item.live, valid(item.motion), item.motion.lowercased().hasSuffix(".mov"),
          item.motion == parent + (item.motion as NSString).lastPathComponent
        else { throw GalleryFault.unsafe }
      }
    }
    return p
  }
  // Runs in WebKit's isolated content world. No access to cookies, login fields or page JS.
  static let fetchScript = #"""
    const u=new URL(path,location.origin);
    if(u.origin!==location.origin||!['/app/nasgallery/list','/app/nasgallery/photo','/app/nasgallery/audit','/app/nasgallery/timeline'].includes(u.pathname))return 'unsafe';
    const controller=new AbortController(),timer=setTimeout(()=>controller.abort(),60000);
    try {
    const headers=offset>=0?{Range:`bytes=${offset}-${offset+size-1}`} : {};
    const res=await fetch(u.href,{credentials:'same-origin',mode:'same-origin',redirect:'error',cache:'no-store',headers,signal:controller.signal});
    const type=(res.headers.get('content-type')||'').toLowerCase();
    if(res.status===409 && u.pathname==='/app/nasgallery/timeline')return 'expired';
    if([401,403].includes(res.status)||type.startsWith('text/'))return 'login';
    if(!res.ok)return 'media';
    if(offset>=0 && (res.status!==206||res.headers.get('content-range')!==`bytes ${offset}-${offset+size-1}/${total}`)){if(res.body)await res.body.cancel();return 'verify'}
    if(offset<0 && !type.startsWith(want))return 'unsafe';
    const limit=offset<0?8388608:size;if(Number(res.headers.get('content-length'))>limit)return 'verify';
    const reader=res.body.getReader();let count=0,txt='';
    while(true){const {done,value}=await reader.read();if(done)break;count+=value.length;if(count>limit){await reader.cancel();return 'verify'}for(let i=0;i<value.length;i+=8192)txt+=String.fromCharCode(...value.subarray(i,i+8192))}
    if(!count||(offset>=0&&count!==size))return 'verify';return 'ok:'+btoa(txt);
    }finally{clearTimeout(timer)}
    """#
}
struct DisplayMode {
 var hidden=true
 var fill=false
 mutating func tap(){hidden.toggle()}
 static func chunk(_ offset:Int,_ end:Int)->Int{offset>=0 && end>offset ? min(262144,end-offset):0}
}