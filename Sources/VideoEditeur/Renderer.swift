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
        let (font, syntheticBold, oblique) = face(style: s, size: s.size*scale, text: cue.text)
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
        if oblique { attributes[.obliqueness]=0.2 }
        if syntheticBold {
            // No bold face: widen the outline by the extra weight; `draw` paints the thickened fill over it.
            let outline=attributes[.strokeWidth] as? Double ?? 0
            attributes[.strokeWidth]=outline - Self.syntheticBoldWidth
            if outline == 0 { attributes[.strokeColor]=s.color.ns }
            attributes[Self.syntheticBoldKey]=true
            attributes[.kern]=font.pointSize*0.02
        }
        let text=NSAttributedString(string:cue.text,attributes:attributes)
        let pad = 10*scale, maxWidth = max(1,size.width*(s.width ?? 0.90) - pad*2)
        let bounds = text.boundingRect(with: CGSize(width: maxWidth, height: size.height), options: [.usesLineFragmentOrigin, .usesFontLeading])
        let w = s.width.map { size.width*$0 } ?? min(size.width, ceil(bounds.width)+pad*2), h = min(size.height, ceil(bounds.height)+pad*1.2)
        return (text, VideoGeometry.anchoredBox(size: CGSize(width:w,height:h), video:size, x:s.x, y:s.y),pad)
    }
    /// Stroke width (percent of the font size) that thickens glyphs of fonts without a bold face.
    static let syntheticBoldWidth=3.0
    static let syntheticBoldKey=NSAttributedString.Key("VideoEditeurSyntheticBold")
    /// The style's font with bold/italic; flags say when the font has no such face and drawing must fake it.
    static func face(style s: SubtitleStyle, size: CGFloat, text: String = "") -> (NSFont, syntheticBold: Bool, oblique: Bool) {
        var font = NSFont(name: s.font, size: size) ?? NSFont.systemFont(ofSize: size, weight: .semibold)
        let manager=NSFontManager.shared
        var syntheticBold=false, oblique=false
        if s.isBold && !manager.traits(of:font).contains(.boldFontMask) {
            let bold=manager.convert(font,toHaveTrait:.boldFontMask)
            if manager.traits(of:bold).contains(.boldFontMask) { font=bold } else { syntheticBold=true }
        }
        if s.isItalic && !manager.traits(of:font).contains(.italicFontMask) {
            let italic=manager.convert(font,toHaveTrait:.italicFontMask)
            // Glyphs the italic face lacks (Chinese in Arial) fall back upright, so slant everything instead.
            if manager.traits(of:italic).contains(.italicFontMask) && covers(italic,text) { font=italic } else { oblique=true }
        }
        return (font,syntheticBold,oblique)
    }
    static func covers(_ font: NSFont, _ text: String) -> Bool {
        let characters=Array(text.filter { !$0.isWhitespace }.utf16)
        guard !characters.isEmpty else { return true }
        var glyphs=[CGGlyph](repeating:0,count:characters.count)
        return CTFontGetGlyphsForCharacters(font as CTFont,characters,&glyphs,characters.count)
    }
    static func isSyntheticBold(_ text: NSAttributedString) -> Bool {
        text.length > 0 && text.attribute(syntheticBoldKey,at:0,effectiveRange:nil) != nil
    }
    /// A copy of the text in one colour for an effect layer; a negative width fills and strokes.
    static func layer(_ text: NSAttributedString, fill: NSColor, stroke: NSColor, width: Double, shadow: NSShadow? = nil) -> NSAttributedString {
        let copy=NSMutableAttributedString(attributedString:text)
        let range=NSRange(location:0,length:copy.length)
        copy.removeAttribute(.shadow,range:range)
        copy.addAttributes([.foregroundColor:fill,.strokeColor:stroke,.strokeWidth:width],range:range)
        if let shadow { copy.addAttribute(.shadow,value:shadow,range:range) }
        return copy
    }
    /// Effect layers drawn under the text (glow, extrusion, shadow, outer outline).
    static func drawEffectBehind(_ effect: SubtitleEffect, text: NSAttributedString, in rect: CGRect, style: SubtitleStyle, fontSize: CGFloat) {
        let tint=style.effectTint.ns
        guard text.length > 0 else { return }
        let outline=abs(text.attribute(.strokeWidth,at:0,effectiveRange:nil) as? Double ?? 0)
        let options: NSString.DrawingOptions=[.usesLineFragmentOrigin,.usesFontLeading]
        switch effect {
        case .gradient: return
        case .neon:
            let glow=NSShadow(); glow.shadowColor=tint; glow.shadowOffset = .zero; glow.shadowBlurRadius=fontSize*0.3
            let halo=layer(text,fill:tint,stroke:tint,width:-(outline+5),shadow:glow)
            halo.draw(with:rect,options:options); halo.draw(with:rect,options:options)
        case .extrude:
            let depth=fontSize*0.1, steps=min(12,max(3,Int(depth.rounded())))
            let side=layer(text,fill:tint,stroke:tint,width:-max(outline,1))
            for step in stride(from:steps,through:1,by:-1) {
                let d=depth*CGFloat(step)/CGFloat(steps)
                side.draw(with:rect.offsetBy(dx:d,dy:-d),options:options)
            }
        case .doubleOutline:
            layer(text,fill:tint,stroke:tint,width:-(outline+14)).draw(with:rect,options:options)
        case .hardShadow:
            let d=fontSize*0.09
            layer(text,fill:tint,stroke:tint,width:-max(outline,1)).draw(with:rect.offsetBy(dx:d,dy:-d),options:options)
        }
    }
    /// Paints the glyph fill over the outline: readability, synthetic bold and the gradient fill.
    static func drawFill(_ text: NSAttributedString, in rect: CGRect, style: SubtitleStyle, context: CGContext) {
        let width=isSyntheticBold(text) ? -syntheticBoldWidth : 0
        let fill=layer(text,fill:style.color.ns,stroke:style.color.ns,width:width)
        let options: NSString.DrawingOptions=[.usesLineFragmentOrigin,.usesFontLeading]
        guard style.effect == .gradient else { fill.draw(with:rect,options:options); return }
        let colors=[style.color.ns.cgColor,style.effectTint.ns.cgColor] as CFArray
        guard let space=CGColorSpace(name:CGColorSpace.sRGB),let gradient=CGGradient(colorsSpace:space,colors:colors,locations:[0,1]) else { fill.draw(with:rect,options:options); return }
        context.saveGState()
        context.beginTransparencyLayer(auxiliaryInfo:nil)
        fill.draw(with:rect,options:options)
        context.setBlendMode(.sourceIn)
        context.drawLinearGradient(gradient,start:CGPoint(x:rect.midX,y:rect.maxY),end:CGPoint(x:rect.midX,y:rect.minY),options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
        context.endTransparencyLayer()
        context.restoreGState()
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
            if let effect=style.effect { drawEffectBehind(effect,text:text,in:textRect,style:style,fontSize:style.size*size.height/1080) }
            text.draw(with:textRect,options:[.usesLineFragmentOrigin,.usesFontLeading])
            // Paint the fill last so outlines never swallow thin/small glyphs (and to thicken or colour it).
            if style.enhancesReadability || style.effect == .gradient || isSyntheticBold(text) {
                drawFill(text,in:textRect,style:style,context:context)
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
