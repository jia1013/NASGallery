import AVFoundation
import UniformTypeIdentifiers
struct StreamInfo: Decodable {let bytes:Int;let version:String}
@MainActor final class GalleryStream:NSObject,@preconcurrency AVAssetResourceLoaderDelegate {
 let session:NativeSession
 let path:String
 let info:StreamInfo
 let generation:UUID
 var tasks=[ObjectIdentifier:Task<Void,Never>]()
 init(session:NativeSession,path:String,info:StreamInfo){self.session=session;self.path=path;self.info=info;self.generation=session.generation;super.init()}
 func makePlayer()->AVPlayer{
  let ext=(path as NSString).pathExtension.lowercased()
  let asset=AVURLAsset(url:URL(string:"nas-preview://media/video."+ext)!)
  asset.resourceLoader.setDelegate(self,queue:.main)
  let item=AVPlayerItem(asset:asset);item.preferredForwardBufferDuration=3
  return AVPlayer(playerItem:item)
 }
 func cancelAll(){for task in tasks.values{task.cancel()};tasks.removeAll()}
 func resourceLoader(_ loader:AVAssetResourceLoader,didCancel request:AVAssetResourceLoadingRequest){tasks.removeValue(forKey:ObjectIdentifier(request))?.cancel()}
 func resourceLoader(_ loader:AVAssetResourceLoader,shouldWaitForLoadingOfRequestedResource request:AVAssetResourceLoadingRequest)->Bool {
  let id=ObjectIdentifier(request)
  tasks[id]=Task{[weak self] in
   guard let self else{return};defer{self.tasks[id]=nil}
   if let meta=request.contentInformationRequest{meta.contentType=UTType(filenameExtension:(self.path as NSString).pathExtension)?.identifier ?? UTType.movie.identifier;meta.contentLength=Int64(self.info.bytes);meta.isByteRangeAccessSupported=true}
   do{
    if let req=request.dataRequest{
     let first=Int(req.requestedOffset),total=self.info.bytes
     guard first>=0,first<=total,req.requestedLength>=0 else{throw GalleryFault.media}
     let end=req.requestsAllDataToEndOfResource ? total:first+min(total-first,req.requestedLength)
     var cursor=max(first,Int(req.currentOffset))
     while cursor<end{
      try Task.checkCancellation();guard self.generation==self.session.generation else{throw GalleryFault.login}
      let count=DisplayMode.chunk(cursor,end)
      let bytes=try await self.session.data(.original,self.path,offset:cursor,size:count,total:total,version:self.info.version)
      try Task.checkCancellation();guard bytes.count==count else{throw GalleryFault.media};req.respond(with:bytes);cursor+=count
     }
    }
    if !request.isCancelled{request.finishLoading()}
   }catch{if !request.isCancelled{request.finishLoading(with:error)}}
  };return true
 }
}
