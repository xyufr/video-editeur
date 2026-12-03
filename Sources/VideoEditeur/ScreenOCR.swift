import AppKit
import AVFoundation
import Vision
import SubtitleCore

/// Burned-in subtitles read on this Mac with Apple Vision text recognition. The main track is rendered through
/// the same composition as the preview (trims, speed, gaps), without extra tracks, text removal, looks or
/// subtitles, sampled three times a second; the chosen region is cropped, scaled and read with two inks.
enum ScreenOCR {
    struct Scan { var cues: [Cue]; var textTop: Double? }

    /// The project's main track as the source picture, with nothing drawn over or removed from it.
    static func sourceProject(_ project: Project) throws -> Project {
        var p=project
        p.cues=[]; p.videoLayers=nil; p.cover=nil; p.hideVideoTrack=nil
        var clips=p.clips
        for i in clips.indices { clips[i].eraseRegions=nil; clips[i].look=nil; clips[i].effects=ClipEffects() }
        return try p.replacingClips(clips)
    }

    static func recognitionLanguages(_ language: Language) -> [String] {
        switch language { case .fr: return ["fr-FR"]; case .en: return ["en-US"]; case .zh: return ["zh-Hans"] }
    }

    /// Lines in a gray image (dark text on light), each box normalized to the image with y downwards.
    static func read(_ image: CGImage,_ language: Language) -> [OCRLine] {
        let request=VNRecognizeTextRequest(); request.recognitionLevel = .accurate
        request.recognitionLanguages=recognitionLanguages(language); request.usesLanguageCorrection=true
        try? VNImageRequestHandler(cgImage:image,options:[:]).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let text=observation.topCandidates(1).first?.string else { return nil }
            let box=observation.boundingBox
            return OCRLine(text:text,left:box.minX,top:1-box.maxY,right:box.maxX,bottom:1-box.minY)
        }
    }

    /// Reads `region` of the main track over the whole project. `isCancelled` is polled between samples.
    static func recognise(project: Project, language: Language, region: PictureRegion, isCancelled: @escaping () -> Bool, status: @escaping (String) -> Void) throws -> Scan {
        let source=try sourceProject(project)
        let edited=try EditedAsset(project:source,color:.sdr,subtitles:false)
        let generator=AVAssetImageGenerator(asset:edited.asset); generator.videoComposition=edited.video
        // Avoid rendering 4K frames when the cropped region alone exceeds the OCR width cap.
        let regionWidth=edited.size.width*region.width
        if regionWidth > ScreenSubtitles.maxWidth {
            let scale=ScreenSubtitles.maxWidth/regionWidth
            generator.maximumSize=CGSize(width:ceil(edited.size.width*scale),height:ceil(edited.size.height*scale))
        }
        let tolerance=CMTime(value:60,timescale:1000)
        generator.requestedTimeToleranceBefore=tolerance; generator.requestedTimeToleranceAfter=tolerance
        let duration=project.duration
        let placements=project.placements
        // Only times where the main track shows a clip (gaps are black).
        let times=stride(from:Int64(0),to:duration,by:Int(ScreenSubtitles.interval)).filter { t in placements.contains { $0.start <= t && t < $0.end } }
        guard !times.isEmpty else { return Scan(cues:[],textTop:nil) }
        let size=ScreenSubtitles.frameSize(videoWidth:edited.size.width,videoHeight:edited.size.height,region:region)
        let (width,height)=size
        let rgbaCount=width*height*4
        let bufA=UnsafeMutablePointer<UInt8>.allocate(capacity:rgbaCount)
        let bufB=UnsafeMutablePointer<UInt8>.allocate(capacity:rgbaCount)
        defer { bufA.deallocate(); bufB.deallocate() }
        let rgbSpace=CGColorSpace(name:CGColorSpace.sRGB)!, graySpace=CGColorSpaceCreateDeviceGray()
        guard let ctxA=CGContext(data:bufA,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,space:rgbSpace,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue),
              let ctxB=CGContext(data:bufB,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,space:rgbSpace,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else {
            return Scan(cues:[],textTop:nil)
        }
        ctxA.interpolationQuality = .high; ctxB.interpolationQuality = .high
        var curBuf=bufA, prevBuf=bufB
        var curCtx=ctxA, prevCtx=ctxB
        var hasPrevious=false, previousText=""
        var gray=[UInt8](repeating:0,count:width*height)
        let inks=ScreenSubtitles.InkChoice()
        var samples: [(time: Int64, text: String)]=[]; samples.reserveCapacity(times.count)
        var tops: [Double]=[]
        func readInk(_ ink: ScreenSubtitles.Ink) -> (text: String, top: Double?) {
            gray.withUnsafeMutableBufferPointer { dst in
                ScreenSubtitles.prepare(curBuf,count:width*height,into:dst.baseAddress!,ink:ink)
            }
            guard let provider=CGDataProvider(data:Data(gray) as CFData),
                  let image=CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:8,bytesPerRow:width,space:graySpace,bitmapInfo:CGBitmapInfo(rawValue:0),
                                    provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent) else { return ("",nil) }
            let cleaned=ScreenSubtitles.clean(read(image,language),language,edges:region.filtersEdges)
            return (cleaned.text,cleaned.top)
        }
        let drawRect=CGRect(x:0,y:0,width:width,height:height)
        for (index,time) in times.enumerated() {
            if isCancelled() { throw SubtitleError.invalid(L("任务已取消")) }
            autoreleasepool {
                guard let frame=try? generator.copyCGImage(at:CMTime(value:time,timescale:1000),actualTime:nil) else { samples.append((time,"")); return }
                // Crop the region of the rendered picture and scale it into the OCR buffer.
                let fw=Double(frame.width), fh=Double(frame.height)
                let crop=CGRect(x:region.x*fw,y:region.y*fh,width:region.width*fw,height:region.height*fh).integral
                guard let cropped=frame.cropping(to:crop) else { samples.append((time,"")); return }
                curCtx.draw(cropped,in:drawRect)
                // A region that has not changed keeps the previous text without another OCR pass.
                let text: String
                if hasPrevious, same(prevBuf,curBuf,count:rgbaCount) { text=previousText }
                else {
                    let reading=inks.read(language,readInk)
                    text=reading.text
                    if let top=reading.top, !text.isEmpty { tops.append(region.fromBottom(top)) }
                    swap(&curBuf,&prevBuf); swap(&curCtx,&prevCtx)
                    hasPrevious=true; previousText=text
                }
                samples.append((time,text))
            }
            if index%15 == 0 { status(L("识别画面字幕 · {0}%",[String(index*100/max(1,times.count))])) }
        }
        return Scan(cues:ScreenSubtitles.group(samples,language:language,duration:duration),textTop:ScreenSubtitles.textTop(tops))
    }

    /// Mean absolute difference over a sparse grid of bytes; below ~1.5 levels the region shows the same text.
    static func same(_ a: [UInt8],_ b: [UInt8]) -> Bool {
        guard a.count == b.count else { return false }
        return a.withUnsafeBufferPointer { ap in
            b.withUnsafeBufferPointer { bp in
                guard let pa=ap.baseAddress,let pb=bp.baseAddress else { return false }
                return same(pa,pb,count:a.count)
            }
        }
    }
    private static func same(_ a: UnsafePointer<UInt8>,_ b: UnsafePointer<UInt8>,count length: Int) -> Bool {
        var sum=0, count=0, i=0
        while i < length { if i&3 != 3 { sum += abs(Int(a[i])-Int(b[i])); count += 1 }; i += 7 }
        return count > 0 && Double(sum) < Double(count)*1.5
    }

    /// The main-track picture at a timeline time (or the first clip), for drawing the region.
    static func previewFrame(project: Project, time: Int64) -> CGImage? {
        guard let source=try? sourceProject(project),let edited=try? EditedAsset(project:source,color:.sdr,subtitles:false) else { return nil }
        let places=project.placements
        guard let first=places.first else { return nil }
        let at=places.contains { $0.start <= time && time < $0.end } ? time : first.start
        let generator=AVAssetImageGenerator(asset:edited.asset); generator.videoComposition=edited.video
        generator.maximumSize=CGSize(width:960,height:960)
        return try? generator.copyCGImage(at:CMTime(value:at,timescale:1000),actualTime:nil)
    }
}
