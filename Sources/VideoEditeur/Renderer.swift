import AppKit
import AVFoundation
import CoreText
import VideoToolbox
import SubtitleCore

extension RGBA {
    var ns: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
    init(_ color: NSColor) { let c = color.usingColorSpace(.sRGB) ?? .white; self.init(c.redComponent,c.greenComponent,c.blueComponent,c.alphaComponent) }
}
/// Both preview and export draw in bottom-left video coordinates with this renderer.
enum SubtitleRenderer {
    static func box(cue: Cue, project: Project, size: CGSize) -> (NSAttributedString, CGRect, CGFloat) {
        box(cue: cue, style: project.style(for: cue), size: size)
    }
    static func box(cue: Cue, style s: SubtitleStyle, size: CGSize) -> (NSAttributedString, CGRect, CGFloat) {
        let scale = size.height / 1080
        let font = NSFont(name: s.font, size: s.size*scale) ?? NSFont.systemFont(ofSize: s.size*scale, weight: .semibold)
        let paragraph = NSMutableParagraphStyle(); paragraph.alignment = s.textAlignment == .left ? .left : (s.textAlignment == .right ? .right : .center); paragraph.lineBreakMode = .byWordWrapping
        var attributes: [NSAttributedString.Key:Any] = [.font:font,.foregroundColor:s.color.ns,.paragraphStyle:paragraph,
            .strokeColor:s.outline.ns,.strokeWidth: -s.outlineWidth / max(s.size,1) * 100]
        if s.enhancesReadability {
            let light=(0.2126*s.color.r+0.7152*s.color.g+0.0722*s.color.b)>0.5
            let contrast: NSColor=light ? .black : .white
            attributes[.strokeColor]=contrast
            attributes[.strokeWidth] = -max(3,s.outlineWidth) / max(s.size,1) * 100
            let shadow=NSShadow(); shadow.shadowColor=contrast.withAlphaComponent(0.85)
            shadow.shadowBlurRadius=4*scale; shadow.shadowOffset=NSSize(width:0,height:-2*scale)
            attributes[.shadow]=shadow
        }
        let text=NSAttributedString(string:cue.text,attributes:attributes)
        let pad = 10*scale, maxWidth = max(1,size.width*(s.width ?? 0.90) - pad*2)
        let bounds = text.boundingRect(with: CGSize(width: maxWidth, height: size.height), options: [.usesLineFragmentOrigin, .usesFontLeading])
        let w = s.width.map { size.width*$0 } ?? min(size.width, ceil(bounds.width)+pad*2), h = min(size.height, ceil(bounds.height)+pad*1.2)
        return (text, VideoGeometry.anchoredBox(size: CGSize(width:w,height:h), video:size, x:s.x, y:s.y),pad)
    }
    /// The edit box controls wrapping; the background hugs the rendered text.
    static func backgroundRect(text: NSAttributedString, rect: CGRect, pad: CGFloat) -> CGRect {
        let paragraph=(text.attribute(.paragraphStyle,at:0,effectiveRange:nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
        let alignment=paragraph.alignment
        let bounds: CGRect
        if alignment == .left {
            bounds=text.boundingRect(with:rect.insetBy(dx:pad,dy:pad*0.6).size,options:[.usesLineFragmentOrigin,.usesFontLeading])
        } else {
            let measured=NSMutableAttributedString(attributedString:text)
            paragraph.alignment = .left
            measured.addAttribute(.paragraphStyle,value:paragraph,range:NSRange(location:0,length:measured.length))
            bounds=measured.boundingRect(with:rect.insetBy(dx:pad,dy:pad*0.6).size,options:[.usesLineFragmentOrigin,.usesFontLeading])
        }
        let width=min(rect.width,ceil(bounds.width)+pad*2)
        let x=alignment == .left ? rect.minX : (alignment == .right ? rect.maxX-width : rect.midX-width/2)
        return CGRect(x:x,y:rect.minY,width:width,height:rect.height)
    }
    @discardableResult static func draw(project: Project, at ms: Int64, size: CGSize, context: CGContext) -> [(UUID,CGRect)] {
        draw(cues: project.active(at: ms), project: project, size: size, context: context)
    }
    @discardableResult static func draw(cues: [Cue], project: Project, size: CGSize, context: CGContext) -> [(UUID,CGRect)] {
        guard !cues.isEmpty else { return [] }
        var hit: [(UUID,CGRect)] = []
        hit.reserveCapacity(cues.count)
        context.saveGState()
        let graphics = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current=graphics
        let cornerRadius = 6*size.height/1080
        for cue in cues {
            let style = project.style(for: cue)
            let (text, rect, pad) = box(cue:cue,style:style,size:size)
            if style.background.a > 0 {
                style.background.ns.setFill()
                NSBezierPath(roundedRect:backgroundRect(text:text,rect:rect,pad:pad),xRadius:cornerRadius,yRadius:cornerRadius).fill()
            }
            let textRect=rect.insetBy(dx:pad,dy:pad*0.6)
            text.draw(with:textRect,options:[.usesLineFragmentOrigin,.usesFontLeading])
            if style.enhancesReadability {
                // Paint the fill last so outlines never swallow thin/small glyphs.
                let fill=NSMutableAttributedString(attributedString:text)
                let range=NSRange(location:0,length:fill.length)
                fill.removeAttribute(.shadow,range:range)
                fill.addAttribute(.strokeWidth,value:0,range:range)
                fill.draw(with:textRect,options:[.usesLineFragmentOrigin,.usesFontLeading])
            }
            hit.append((cue.id,rect))
        }
        NSGraphicsContext.restoreGraphicsState(); context.restoreGState(); return hit
    }
}
final class VideoExporter {
    private let lock=NSLock()
    private var cancelled=false
    private var reader: AVAssetReader?
    private var writer: AVAssetWriter?
    func cancel() { lock.lock(); cancelled=true; let r=reader; let w=writer; lock.unlock(); r?.cancelReading(); w?.cancelWriting() }
    private var isCancelled: Bool { lock.lock(); defer {lock.unlock()}; return cancelled }
    /// Follows the sources' bitrate (see `ExportBitRate`) instead of a fixed rate per pixel.
    static func videoBitRate(project: Project,size: CGSize,color: VideoColor) -> Int {
        var rates: [String:Double]=[:]
        func rate(_ path: String) -> Double {
            if let known=rates[path] { return known }
            let value=(try? MediaProbe(path).estimatedDataRate) ?? 0
            rates[path]=value; return value
        }
        let spans=project.renderPlacements.map { (start:$0.start,end:project.visibleEnd(of:$0),rate:rate($0.clip.path)) }
        return ExportBitRate.target(width:Int(size.width),height:Int(size.height),hdr:color != .sdr,sourceRate:ExportBitRate.peakSourceRate(spans),stillPicture:project.cover?.replacementImagePath != nil)
    }
    /// Keyframes at most every 5 s: VideoToolbox otherwise inserts one per second, and on grainy still
    /// pictures those keyframes were most of the file (25.8 → 16.9 MB on a 2:16 still-image music video).
    static func compression(bitRate: Int,color: VideoColor,stillPicture: Bool=false) -> [String:Any] {
        [AVVideoAverageBitRateKey:bitRate,AVVideoMaxKeyFrameIntervalDurationKey:ExportBitRate.keyFrameInterval(stillPicture:stillPicture),
         AVVideoProfileLevelKey:color == .sdr ? AVVideoProfileLevelH264HighAutoLevel : kVTProfileLevel_HEVC_Main10_AutoLevel as String]
    }
    func run(project: Project, destination: URL, color: VideoColor = .sdr, progress: @escaping (Double)->Void) throws {
        try project.validate()
        guard !(project.allClips.map(\.path)+project.music.map(\.path)).contains(where:{URL(fileURLWithPath:$0).resolvingSymlinksInPath().standardizedFileURL == destination.resolvingSymlinksInPath().standardizedFileURL}) else { throw SubtitleError.invalid(L("不能覆盖源视频")) }
        let supported=try MediaProbe.formats(project).0
        guard supported.contains(color) else { throw SubtitleError.invalid(L("素材色彩格式不一致，无法保真导出所选 HDR 格式")) }
        let cover=try CoverArt.jpeg(project:project)
        let edited=try EditedAsset(project:project,color:color,subtitles:true,applySpeed:true)
        let asset=edited.asset, composition=edited.video,size=edited.size
        let temporary=destination.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at:temporary) }
        let reader=try AVAssetReader(asset:asset), writer=try AVAssetWriter(outputURL:temporary,fileType:cover == nil ? .mp4 : .m4v)
        lock.lock(); self.reader=reader; self.writer=writer; lock.unlock()
        defer { lock.lock(); self.reader=nil; self.writer=nil; lock.unlock() }
        let output=AVAssetReaderVideoCompositionOutput(videoTracks:asset.tracks(withMediaType:.video),videoSettings:[kCVPixelBufferPixelFormatTypeKey as String:color == .sdr ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange]); output.videoComposition=composition; output.alwaysCopiesSampleData=false
        let settings: [String:Any]=[AVVideoCodecKey:color == .sdr ? AVVideoCodecType.h264 : AVVideoCodecType.hevc,AVVideoWidthKey:Int(size.width),AVVideoHeightKey:Int(size.height),AVVideoColorPropertiesKey:color.properties,AVVideoCompressionPropertiesKey:Self.compression(bitRate:Self.videoBitRate(project:project,size:size,color:color),color:color,stillPicture:project.cover?.replacementImagePath != nil)]
        guard writer.canApply(outputSettings:settings,forMediaType:.video) else { throw SubtitleError.invalid(L("此 Mac 不支持所选视频编码格式，请选择 SDR 或更换设备")) }
        let input=AVAssetWriterInput(mediaType:.video,outputSettings:settings); input.expectsMediaDataInRealTime=false
        guard reader.canAdd(output),writer.canAdd(input) else { throw SubtitleError.invalid(L("视频编码设置不受支持")) }
        reader.add(output); writer.add(input)
        if let cover { writer.metadata=[CoverArt.metadata(cover)] }
        var audioOutput: AVAssetReaderAudioMixOutput?, audioInput: AVAssetWriterInput?
        if !asset.tracks(withMediaType:.audio).isEmpty {
            let ao=AVAssetReaderAudioMixOutput(audioTracks:asset.tracks(withMediaType:.audio),audioSettings:[AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:48000,AVNumberOfChannelsKey:2]); ao.audioMix=edited.audio; ao.alwaysCopiesSampleData=false
            let ai=AVAssetWriterInput(mediaType:.audio,outputSettings:[AVFormatIDKey:kAudioFormatMPEG4AAC,AVSampleRateKey:48000,AVNumberOfChannelsKey:2,AVEncoderBitRateKey:192000]); ai.expectsMediaDataInRealTime=false
            guard reader.canAdd(ao),writer.canAdd(ai) else { throw SubtitleError.invalid(L("音频编码设置不受支持")) }
            reader.add(ao); writer.add(ai); audioOutput=ao; audioInput=ai
        }
        guard !isCancelled else { throw SubtitleError.invalid(L("导出已取消")) }
        guard writer.startWriting(),reader.startReading() else { throw writer.error ?? reader.error ?? SubtitleError.invalid(L("无法开始导出")) }
        writer.startSession(atSourceTime:.zero)
        let group=DispatchGroup()
        let videoQueue=DispatchQueue(label:"studio.export.video")
        let audioQueue=DispatchQueue(label:"studio.export.audio")
        let duration=max(0.001,CMTimeGetSeconds(asset.duration))
        let errorLock=NSLock()
        var pipelineError: Error?
        func getPipelineError() -> Error? { errorLock.lock(); defer { errorLock.unlock() }; return pipelineError }
        func setPipelineError(_ error: Error) { errorLock.lock(); if pipelineError == nil { pipelineError=error }; errorLock.unlock() }
        func pump(_ input: AVAssetWriterInput, _ output: AVAssetReaderOutput, on queue: DispatchQueue, isVideo: Bool) {
            group.enter(); var finished=false
            input.requestMediaDataWhenReady(on:queue) {
                guard !finished else { return }
                while input.isReadyForMoreMediaData {
                    if self.isCancelled || getPipelineError() != nil || reader.status == .failed || writer.status == .failed {
                        finished=true; input.markAsFinished(); group.leave(); return
                    }
                    let cont: Bool = autoreleasepool {
                        guard let sample=output.copyNextSampleBuffer() else { finished=true; input.markAsFinished(); group.leave(); return false }
                        guard input.append(sample) else { setPipelineError(writer.error ?? SubtitleError.invalid(L("写入视频失败"))); finished=true; input.markAsFinished(); group.leave(); return false }
                        if isVideo { progress(min(0.99,CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))/duration)) }
                        return true
                    }
                    if !cont { return }
                }
            }
        }
        pump(input,output,on:videoQueue,isVideo:true)
        if let ai=audioInput,let ao=audioOutput { pump(ai,ao,on:audioQueue,isVideo:false) }
        // Timed polling also breaks out when cancellation makes an input stop requesting data.
        while group.wait(timeout:.now()+0.2) == .timedOut {
            if isCancelled { reader.cancelReading(); writer.cancelWriting(); throw SubtitleError.invalid(L("导出已取消")) }
            if reader.status == .failed || writer.status == .failed { throw reader.error ?? writer.error ?? SubtitleError.invalid(L("导出失败")) }
        }
        if isCancelled { throw SubtitleError.invalid(L("导出已取消")) }
        if let error=getPipelineError() ?? reader.error ?? writer.error { writer.cancelWriting(); throw error }
        let done=DispatchSemaphore(value:0); writer.finishWriting { done.signal() }; done.wait()
        guard !isCancelled,writer.status == .completed else { throw writer.error ?? SubtitleError.invalid(L("导出已取消或未完成")) }
        if cover != nil { try CoverArt.markAsMP4(temporary) }
        if FileManager.default.fileExists(atPath:destination.path) { _ = try FileManager.default.replaceItemAt(destination,withItemAt:temporary) }
        else { try FileManager.default.moveItem(at:temporary,to:destination) }
        progress(1)
    }
}
