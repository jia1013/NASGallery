import Foundation

enum AccountWire {
 static let target="NASGallery-Uploads"
 static func filename(_ name:String,_ hash:String)throws->String {
  guard Archive.name(name) != nil, hash.utf8.count==64,hash.allSatisfy({$0.isHexDigit}) else {throw AuditFailure.mismatch}
  let ext=(name as NSString).pathExtension.lowercased()
  guard ["jpg","jpeg","png","gif","webp","heic","heif","mov","mp4","m4v","dng","arw","orf","rw2","pef","raw","nef","cr2","cr3","tif","tiff","raf"].contains(ext) else{throw AuditFailure.denied}
  let stem=String((name as NSString).deletingPathExtension.prefix(60).map{ c in c.isASCII && (c.isLetter || c.isNumber || c=="_" || c=="-") ? c:Character("_") })
  return (stem.isEmpty ? "file":stem)+"-"+hash+"."+ext
 }
 static func validNext(_ n:Int,_ start:Int,_ count:Int,_ total:Int)->Bool{
  start>=0 && count>0 && start<total && count<=total-start && (n==start+count || (start==0 && n==total))
 }
 struct Next:Decodable{let next:Int}
 static func cancel(_ nonce:String,_ key:String)->Job { Job(key:key,op:"cancel",nonce:nonce) }
 struct Job:Encodable {
  let key:String,op:String,nonce:String
  var name:String?=nil,offset:Int?=nil,total:Int?=nil,data:Data?=nil,paths:[String]?=nil
 }
 static let script = #"""
 const c=new AbortController(),timer=setTimeout(()=>c.abort(),120000);
 try {
 const res=await fetch('/app/nasgallery/backup',{method:'POST',mode:'same-origin',credentials:'same-origin',redirect:'error',cache:'no-store',signal:c.signal,headers:{'Content-Type':'application/json','X-NasGallery':'1'},body:payload});
 if(!res.ok)return 'error:'+res.status;
 if(!(res.headers.get('content-type')||'').startsWith('application/json'))return 'error:401';
 const text=await res.text();return text.length<65536?text:'error:500';
 }finally{clearTimeout(timer)}
 """#
}
