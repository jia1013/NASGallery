import AVFoundation
import UniformTypeIdentifiers
import UIKit
@MainActor final class GalleryStream:NSObject,@preconcurrency AVAssetResourceLoaderDelegate {
 let session:NativeSession
 let path:String
 let info:StreamInfo
 let generation:UUID
 var tasks=[ObjectIdentifier:Task<Void,Never>]()
 init(session:NativeSession,path:String,info:StreamInfo){self.session=session;self.path=path;self.info=info;self.generation=session.generation;super.init()}
 private var posterBudget: PosterBudget?
 private var generator: AVAssetImageGenerator?
 private func makeAsset() -> AVURLAsset {
  let ext=(path as NSString).pathExtension.lowercased()
  let asset=AVURLAsset(url:URL(string:"nas-preview://media/" + UUID().uuidString + "." + ext)!)
  asset.resourceLoader.setDelegate(self,queue:.main)
  return asset
 }
 func makePlayer()->AVPlayer{
  let item=AVPlayerItem(asset:makeAsset());item.preferredForwardBufferDuration=3
  return AVPlayer(playerItem:item)
 }
 func poster(large: Bool) async throws -> UIImage {
  posterBudget = PosterBudget(remaining: (large ? 12 : 5) * 1_048_576)
  let source = AVAssetImageGenerator(asset: makeAsset())
  generator = source
  source.appliesPreferredTrackTransform = true
  let size: CGFloat = large ? 1280 : 384
  source.maximumSize = CGSize(width: size, height: size)
  let timeout = Task { @MainActor [weak self] in
    do { try await Task.sleep(for: .seconds(18)) } catch { return }
    self?.cancelAll()
  }
  defer { timeout.cancel(); generator = nil; cancelAll() }
  return try await withTaskCancellationHandler {
    try Task.checkCancellation()
    let frame = try await source.image(at: .zero)
    try Task.checkCancellation()
    return UIImage(cgImage: frame.image)
  } onCancel: {
    Task { @MainActor [weak self] in self?.cancelAll() }
  }
 }
 func cancelAll(){generator?.cancelAllCGImageGeneration();for task in tasks.values{task.cancel()};tasks.removeAll()}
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
      if self.posterBudget?.take(count) == false { throw GalleryFault.media }
      let bytes=try await self.session.data(.original,self.path,offset:cursor,size:count,total:total,version:self.info.version)
      try Task.checkCancellation();guard bytes.count==count else{throw GalleryFault.media};req.respond(with:bytes);cursor+=count
     }
    }
    if !request.isCancelled{request.finishLoading()}
   }catch{if !request.isCancelled{request.finishLoading(with:error)}}
  };return true
 }
}