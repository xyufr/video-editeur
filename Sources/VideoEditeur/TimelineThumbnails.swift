import AppKit
import AVFoundation
import SubtitleCore

struct ClipMediaKey: Hashable {
    let path: String
    let sourceStart: Int64
    let sourceEnd: Int64
    /// Speed changes move pictures and peaks along the timeline.
    let speed: Double?
    let speedRamp: [SpeedPoint]?
    init(_ clip: VideoClip) {
        path = clip.path
        sourceStart = clip.sourceStart
        sourceEnd = clip.sourceEnd
        speed = clip.speed
        speedRamp = clip.speedRamp
    }
}

final class TimelineThumbnailJob {
    private let lock=NSLock()
    private var stopped=false
    private var activeGenerator: AVAssetImageGenerator?
    func cancel() {
        lock.lock()
        stopped=true
        let generator=activeGenerator
        activeGenerator=nil
        lock.unlock()
        generator?.cancelAllCGImageGeneration()
    }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
    private func setActiveGenerator(_ generator: AVAssetImageGenerator?) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if stopped { activeGenerator=nil; return false }
        activeGenerator=generator
        return true
    }
    func generateWaveforms(clips: [(key: ClipMediaKey, clip: VideoClip)], update: @escaping (ClipMediaKey,[Float])->Void) {
        var scratch: [Int16]=[]
        for entry in clips {
            guard !isCancelled else { return }
            let clip=entry.clip
            autoreleasepool {
                let asset=AVURLAsset(url:URL(fileURLWithPath:clip.path))
                guard let track=asset.tracks(withMediaType:.audio).first,
                      let reader=try? AVAssetReader(asset:asset) else { return }
                let output=AVAssetReaderTrackOutput(track:track,outputSettings:[
                    AVFormatIDKey:kAudioFormatLinearPCM, AVLinearPCMBitDepthKey:16,
                    AVLinearPCMIsFloatKey:false, AVLinearPCMIsBigEndianKey:false,
                    AVLinearPCMIsNonInterleaved:false
                ])
                output.alwaysCopiesSampleData=false
                guard reader.canAdd(output) else { return }; reader.add(output)
                reader.timeRange=CMTimeRange(start:CMTime(value:clip.sourceStart,timescale:1000),duration:CMTime(value:clip.sourceLength,timescale:1000))
                guard reader.startReading() else { return }
                // Peaks are collected in source time, then placed on the timeline below.
                let durationSec=Double(clip.sourceLength)/1000
                guard durationSec>0 else { return }
                let count=min(12000,max(1,Int(ceil(Double(clip.sourceLength)/20))))
                let scale=Double(count)/durationSec
                var peakInts=[Int32](repeating:0,count:count)
                while !isCancelled,let buffer=output.copyNextSampleBuffer() {
                    autoreleasepool {
                        guard let block=CMSampleBufferGetDataBuffer(buffer),
                              let format=CMSampleBufferGetFormatDescription(buffer),
                              let description=CMAudioFormatDescriptionGetStreamBasicDescription(format) else { return }
                        let rate=description.pointee.mSampleRate,channels=Int(description.pointee.mChannelsPerFrame)
                        guard rate>0,channels>0 else { return }
                        let bytes=CMBlockBufferGetDataLength(block)
                        let sampleCount=bytes/2
                        guard sampleCount>=channels else { return }
                        let start=CMSampleBufferGetPresentationTimeStamp(buffer).seconds-Double(clip.sourceStart)/1000
                        guard start.isFinite else { return }
                        let frameCount=sampleCount/channels
                        let firstFrame=max(0,Int(ceil(-start*rate)))
                        let lastFrame=min(frameCount,Int(ceil((durationSec-start)*rate)))
                        guard firstFrame<lastFrame else { return }
                        func accumulate(_ ptr: UnsafePointer<Int16>) {
                            var binPos=(start+Double(firstFrame)/rate)*scale
                            let binStep=scale/rate
                            for frame in firstFrame..<lastFrame {
                                var bin=Int(binPos)
                                if bin<0 { bin=0 } else if bin>=count { bin=count-1 }
                                binPos+=binStep
                                let base=frame*channels
                                var best=peakInts[bin]
                                for channel in 0..<channels {
                                    let s=Int32(ptr[base+channel])
                                    let v=s<0 ? -s : s
                                    if v>best { best=v }
                                }
                                peakInts[bin]=best
                            }
                        }
                        var lengthAtOffset=0, totalLength=0
                        var rawPointer: UnsafeMutablePointer<Int8>?
                        if CMBlockBufferGetDataPointer(block,atOffset:0,lengthAtOffsetOut:&lengthAtOffset,totalLengthOut:&totalLength,dataPointerOut:&rawPointer) == kCMBlockBufferNoErr,
                           let rawPointer, lengthAtOffset >= bytes {
                            rawPointer.withMemoryRebound(to:Int16.self,capacity:sampleCount) { accumulate($0) }
                        } else {
                            if scratch.count<sampleCount { scratch=[Int16](repeating:0,count:sampleCount) }
                            let status=scratch.withUnsafeMutableBytes { data in
                                CMBlockBufferCopyDataBytes(block,atOffset:0,dataLength:bytes,destination:data.baseAddress!)
                            }
                            guard status == kCMBlockBufferNoErr else { return }
                            scratch.withUnsafeBufferPointer { if let base=$0.baseAddress { accumulate(base) } }
                        }
                    }
                }
                if isCancelled { reader.cancelReading(); return }
                if reader.status == .completed {
                    let inv: Float=1/32768
                    var peaks=peakInts.map { Float($0)*inv }
                    if clip.hasSpeedChange {
                        let segments=clip.speedSegments
                        let totalDuration=clip.duration
                        let bins=min(12000,max(1,Int(ceil(Double(totalDuration)/20))))
                        if !segments.isEmpty && totalDuration>0 {
                            var remapped=[Float](repeating:0,count:bins)
                            var segIdx=0
                            var segElapsed: Int64=0
                            let binStep=Double(totalDuration)/Double(bins)
                            func sourceOffset(at timelineOffset: Int64) -> Int64 {
                                while segIdx+1<segments.count && timelineOffset>=segElapsed+segments[segIdx].duration {
                                    segElapsed+=segments[segIdx].duration; segIdx+=1
                                }
                                let s=segments[segIdx]
                                if timelineOffset>=segElapsed+s.duration { return clip.sourceEnd-clip.sourceStart }
                                let inside=Double(max(0,timelineOffset-segElapsed))*Double(s.sourceEnd-s.sourceStart)/Double(s.duration)
                                return min(s.sourceEnd,s.sourceStart+Int64(inside.rounded()))-clip.sourceStart
                            }
                            var prevSource=sourceOffset(at:0)
                            let msScale=scale/1000
                            for j in 0..<bins {
                                let nextSource=sourceOffset(at:Int64(Double(j+1)*binStep))
                                let lo=min(count-1,max(0,Int(Double(prevSource)*msScale)))
                                let hi=min(count-1,max(lo,Int(Double(nextSource)*msScale)-1))
                                var best: Float=0
                                for idx in lo...hi { let v=peaks[idx]; if v>best { best=v } }
                                remapped[j]=best
                                prevSource=nextSource
                            }
                            peaks=remapped
                        }
                    }
                    update(entry.key,peaks)
                }
            }
        }
    }
    func generate(clips: [(key: ClipMediaKey, clip: VideoClip)], update: @escaping (ClipMediaKey,[NSImage?],Bool)->Void) {
        for entry in clips {
            guard !isCancelled else { return }
            let clip=entry.clip
            let generator=AVAssetImageGenerator(asset:AVURLAsset(url:URL(fileURLWithPath:clip.path)))
            generator.appliesPreferredTrackTransform=true
            generator.maximumSize=CGSize(width:180,height:110)
            generator.requestedTimeToleranceBefore=CMTime(value:100,timescale:1000)
            generator.requestedTimeToleranceAfter=CMTime(value:100,timescale:1000)
            guard setActiveGenerator(generator) else { return }
            let count=min(160,max(1,Int(ceil(Double(clip.duration)/1400))))
            var times: [NSValue]=[]
            times.reserveCapacity(count)
            var indexByTime: [Int64:Int]=Dictionary(minimumCapacity:count)
            for i in 0..<count {
                // Sample inside the retained source range, including after a split or trim.
                let offset=min(clip.duration-1,Int64((Double(i)+0.5)*Double(clip.duration)/Double(count)))
                let time=CMTime(value:clip.sourceTime(atOffset:offset),timescale:1000)
                indexByTime[time.value]=i
                times.append(NSValue(time:time))
            }
            let indexMap=indexByTime
            var images=[NSImage?](repeating:nil,count:count)
            let stateLock=NSLock()
            var completed=0
            let semaphore=DispatchSemaphore(value:0)
            generator.generateCGImagesAsynchronously(forTimes:times) { [weak self] requested,cg,_,_,_ in
                guard let self else { semaphore.signal(); return }
                stateLock.lock()
                if let cg,!self.isCancelled,let index=indexMap[requested.value] {
                    images[index]=NSImage(cgImage:cg,size:NSSize(width:cg.width,height:cg.height))
                }
                completed+=1
                let finished=completed>=count
                let shouldEmit = !self.isCancelled && (completed == 1 || completed%4 == 0 || finished)
                let snapshot=shouldEmit ? images : nil
                stateLock.unlock()
                if let snapshot { update(entry.key,snapshot,finished) }
                if finished { semaphore.signal() }
            }
            semaphore.wait()
            _ = setActiveGenerator(nil)
        }
    }
}
extension EditorController {
    func loadTimelineThumbnails(for clips: [VideoClip]) {
        thumbnailJob?.cancel()
        thumbnailJob=nil
        var nextThumbnails: [UUID:[NSImage?]]=[:]
        var nextWaveforms: [UUID:[Float]]=[:]
        var keyToClipIDs: [ClipMediaKey:[UUID]]=[:]
        var missingThumbs: [(key: ClipMediaKey, clip: VideoClip)]=[]
        var missingWaves: [(key: ClipMediaKey, clip: VideoClip)]=[]
        var queuedThumbKeys=Set<ClipMediaKey>()
        var queuedWaveKeys=Set<ClipMediaKey>()
        let activeKeys=Set(clips.map(ClipMediaKey.init))
        for clip in clips {
            let key=ClipMediaKey(clip)
            keyToClipIDs[key,default:[]].append(clip.id)
            if let cached=thumbnailCache[key] {
                nextThumbnails[clip.id]=cached
            } else if queuedThumbKeys.insert(key).inserted {
                missingThumbs.append((key,clip))
            }
            if let cached=waveformCache[key] {
                nextWaveforms[clip.id]=cached
            } else if queuedWaveKeys.insert(key).inserted {
                missingWaves.append((key,clip))
            }
        }
        // Keep recently used entries for fast undo, but cap cache size to avoid unbounded growth.
        if thumbnailCache.count>64 {
            for key in Array(thumbnailCache.keys) where !activeKeys.contains(key) { thumbnailCache.removeValue(forKey:key) }
        }
        if waveformCache.count>64 {
            for key in Array(waveformCache.keys) where !activeKeys.contains(key) { waveformCache.removeValue(forKey:key) }
        }
        timeline.clipThumbnails=nextThumbnails
        timeline.clipWaveforms=nextWaveforms
        timeline.needsDisplay=true
        for clip in clips {
            if let image=nextThumbnails[clip.id]?.first(where:{ $0 != nil }) ?? nil {
                applyClipThumbnail(image,for:clip.id)
            }
        }
        guard !missingThumbs.isEmpty || !missingWaves.isEmpty else { return }
        let job=TimelineThumbnailJob(); thumbnailJob=job
        if !missingWaves.isEmpty {
            DispatchQueue.global(qos:.utility).async { [weak self] in
                job.generateWaveforms(clips:missingWaves) { key,peaks in
                    DispatchQueue.main.async {
                        guard let self,self.thumbnailJob === job,!job.isCancelled else { return }
                        self.waveformCache[key]=peaks
                        for id in keyToClipIDs[key] ?? [] { self.timeline.clipWaveforms[id]=peaks }
                        self.timeline.needsDisplay=true
                    }
                }
            }
        }
        if !missingThumbs.isEmpty {
            DispatchQueue.global(qos:.utility).async { [weak self] in
                job.generate(clips:missingThumbs) { key,images,finished in
                    DispatchQueue.main.async {
                        guard let self,self.thumbnailJob === job,!job.isCancelled else { return }
                        if finished { self.thumbnailCache[key]=images }
                        let firstImage=images.first(where:{ $0 != nil }) ?? nil
                        for id in keyToClipIDs[key] ?? [] {
                            self.timeline.clipThumbnails[id]=images
                            if let firstImage { self.applyClipThumbnail(firstImage,for:id) }
                        }
                        self.timeline.needsDisplay=true
                    }
                }
            }
        }
    }
    private func applyClipThumbnail(_ image: NSImage, for id: UUID) {
        let idString=id.uuidString
        if let card=mediaGrid.cards.first(where:{ $0.identifier?.rawValue == idString }),card.thumbnail == nil {
            card.thumbnail=image
        }
        if !showsGrid,
           let row=libraryEntries.firstIndex(where:{ $0.clipID == id }),
           let cell=table.view(atColumn:0,row:row,makeIfNecessary:false),
           let thumbnail=cell.subviews.first(where:{ $0.identifier?.rawValue == "mediaThumbnail" }) as? NSImageView,
           thumbnail.image == nil {
            thumbnail.image=image
        }
    }
}

private var musicWaveformsLoading=Set<String>()
extension EditorController {
    /// Reads a music file's peaks once in the background; the timeline asks again only for paths it lacks.
    func loadMusicWaveform(_ music: BackgroundMusic) {
        let path=music.path
        guard timeline.musicWaveforms[path] == nil,music.sourceDuration>0,musicWaveformsLoading.insert(path).inserted else { return }
        let whole=VideoClip(path:path,duration:music.sourceDuration)
        let job=TimelineThumbnailJob()
        DispatchQueue.global(qos:.utility).async { [weak self] in
            var result: [Float]=[]
            job.generateWaveforms(clips:[(ClipMediaKey(whole),whole)]) { _,peaks in result=peaks }
            DispatchQueue.main.async {
                guard let self else { return }
                // An empty result (unreadable file) is kept so drawing does not retry on every frame.
                if musicWaveformsLoading.remove(path) != nil { self.timeline.musicWaveforms[path]=result; self.timeline.needsDisplay=true }
            }
        }
    }
    func resetMusicWaveforms() { musicWaveformsLoading.removeAll(); timeline.musicWaveforms=[:] }
}
