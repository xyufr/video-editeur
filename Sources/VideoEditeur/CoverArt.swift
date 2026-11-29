import AppKit
import AVFoundation
import SubtitleCore

/// Renders and embeds MP4 cover art (iTunes `covr`, read by Finder, QuickTime, Photos and ffmpeg players).
enum CoverArt {
    /// Longest side of the stored cover; large enough for any thumbnail, small enough to keep files lean.
    static let maxSide: CGFloat=1280
    /// The edited frame (with subtitles, effects and erased regions) or the chosen image, as JPEG.
    static func jpeg(project: Project) throws -> Data? {
        guard let cover=project.cover,!cover.isEmpty else { return nil }
        let image: CGImage
        if let path=cover.imagePath,!path.isEmpty {
            guard let source=CGImageSourceCreateWithURL(URL(fileURLWithPath:path) as CFURL,nil),
                  let loaded=CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:maxSide] as CFDictionary)
            else { throw SubtitleError.invalid(L("无法读取封面图片：{0}",[path])) }
            image=loaded
        } else {
            image=try frame(project:project,at:cover.frameTime(duration:project.duration))
        }
        let data=NSMutableData()
        guard let destination=CGImageDestinationCreateWithData(data as CFMutableData,"public.jpeg" as CFString,1,nil) else { throw SubtitleError.invalid(L("无法生成封面")) }
        CGImageDestinationAddImage(destination,image,[kCGImageDestinationLossyCompressionQuality:0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw SubtitleError.invalid(L("无法生成封面")) }
        return data as Data
    }
    static func frame(project: Project,at ms: Int64) throws -> CGImage {
        let edited=try EditedAsset(project:project,color:.sdr,subtitles:true)
        let generator=AVAssetImageGenerator(asset:edited.asset); generator.videoComposition=edited.video
        generator.requestedTimeToleranceBefore = .zero; generator.requestedTimeToleranceAfter = .zero
        generator.maximumSize=CGSize(width:maxSide,height:maxSide)
        return try generator.copyCGImage(at:CMTime(value:ms,timescale:1000),actualTime:nil)
    }
    /// AVAssetWriter only stores iTunes cover art for M4V; that file is MPEG-4 already, so mark it
    /// with the plain `mp42` major brand (M4V stays among the compatible brands).
    static func markAsMP4(_ url: URL) throws {
        let file=try FileHandle(forUpdating:url); defer { try? file.close() }
        guard let header=try file.read(upToCount:12),header.count == 12,header[4..<8] == Data("ftyp".utf8) else { return }
        try file.seek(toOffset:8); try file.write(contentsOf:Data("mp42".utf8))
    }
    /// Copies an MP4's compressed audio unchanged and writes `jpeg` as its cover. With `picture`, the video is
    /// re-encoded as that still image for the whole duration (fitted with black bars); without it the video
    /// is copied unchanged too. Other metadata is kept; tracks the MP4 writer cannot carry (for example
    /// embedded text subtitles) are left out.
    @discardableResult static func replaceCover(source: URL,destination: URL,jpeg: Data,picture: CGImage?=nil) throws -> [AVMediaType] {
        guard source.resolvingSymlinksInPath().standardizedFileURL != destination.resolvingSymlinksInPath().standardizedFileURL else { throw SubtitleError.invalid(L("不能覆盖源视频")) }
        let asset=AVURLAsset(url:source)
        guard !asset.tracks(withMediaType:.video).isEmpty else { throw SubtitleError.invalid(L("找不到视频：{0}",[source.path])) }
        let temporary=destination.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at:temporary) }
        let reader=try AVAssetReader(asset:asset),writer=try AVAssetWriter(outputURL:temporary,fileType:.m4v)
        var pairs: [(AVAssetReaderTrackOutput,AVAssetWriterInput)]=[],skipped: [AVMediaType]=[]
        var still: (input: AVAssetWriterInput,adaptor: AVAssetWriterInputPixelBufferAdaptor,buffer: CVPixelBuffer,fps: Int32,end: CMTime)?
        if let picture,let video=asset.tracks(withMediaType:.video).first {
            let shown=video.naturalSize.applying(video.preferredTransform)
            let size=CGSize(width:max(2,(abs(shown.width)/2).rounded()*2),height:max(2,(abs(shown.height)/2).rounded()*2))
            let fps=Int32(max(1,min(60,video.nominalFrameRate.isFinite && video.nominalFrameRate>=1 ? video.nominalFrameRate.rounded() : 30)))
            let settings: [String:Any]=[AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:Int(size.width),AVVideoHeightKey:Int(size.height),AVVideoColorPropertiesKey:VideoColor.sdr.properties,
                AVVideoCompressionPropertiesKey:VideoExporter.compression(bitRate:ExportBitRate.stillRate(width:Int(size.width),height:Int(size.height),hdr:false),color:.sdr,stillPicture:true)]
            let input=AVAssetWriterInput(mediaType:.video,outputSettings:settings); input.expectsMediaDataInRealTime=false
            let adaptor=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:nil)
            guard writer.canAdd(input),let buffer=stillBuffer(picture,size:size) else { throw SubtitleError.invalid(L("视频编码设置不受支持")) }
            writer.add(input); still=(input,adaptor,buffer,fps,CMTimeRangeGetEnd(video.timeRange))
        }
        for track in asset.tracks where [.video,.audio].contains(track.mediaType) && !(still != nil && track.mediaType == .video) {
            let output=AVAssetReaderTrackOutput(track:track,outputSettings:nil); output.alwaysCopiesSampleData=false
            let input=AVAssetWriterInput(mediaType:track.mediaType,outputSettings:nil,sourceFormatHint:track.formatDescriptions.first.map { $0 as! CMFormatDescription })
            input.expectsMediaDataInRealTime=false; input.transform=track.preferredTransform
            if let language=track.languageCode { input.languageCode=language }
            guard reader.canAdd(output),writer.canAdd(input) else { skipped.append(track.mediaType); continue }
            reader.add(output); writer.add(input); pairs.append((output,input))
        }
        for track in asset.tracks where ![.video,.audio].contains(track.mediaType) { skipped.append(track.mediaType) }
        writer.metadata=asset.metadata.filter { $0.identifier != .iTunesMetadataCoverArt && $0.commonKey != .commonKeyArtwork }+[metadata(jpeg)]
        guard writer.startWriting(),reader.startReading() else { throw writer.error ?? reader.error ?? SubtitleError.invalid(L("无法开始导出")) }
        writer.startSession(atSourceTime:.zero)
        let group=DispatchGroup(),queue=DispatchQueue(label:"studio.cover.remux")
        for (output,input) in pairs {
            group.enter(); var finished=false
            input.requestMediaDataWhenReady(on:queue) {
                while !finished && input.isReadyForMoreMediaData {
                    guard let sample=output.copyNextSampleBuffer(),input.append(sample) else { finished=true; input.markAsFinished(); group.leave(); return }
                }
            }
        }
        if let still {
            // The same image every frame: inter-frames cost almost nothing, so only the 30 s keyframes add size.
            let count=Int64((CMTimeGetSeconds(still.end)*Double(still.fps)).rounded(.up)); var index: Int64=0
            group.enter()
            still.input.requestMediaDataWhenReady(on:queue) {
                while index<count && still.input.isReadyForMoreMediaData {
                    guard still.adaptor.append(still.buffer,withPresentationTime:CMTime(value:index,timescale:still.fps)) else { index=count; break }
                    index+=1
                }
                if index>=count { index=count+1; still.input.markAsFinished(); group.leave() }
            }
        }
        group.wait()
        if let error=reader.error ?? writer.error { writer.cancelWriting(); throw error }
        if let still { writer.endSession(atSourceTime:still.end) }
        let done=DispatchSemaphore(value:0); writer.finishWriting { done.signal() }; done.wait()
        guard writer.status == .completed else { throw writer.error ?? SubtitleError.invalid(L("导出失败")) }
        try markAsMP4(temporary)
        if FileManager.default.fileExists(atPath:destination.path) { _=try FileManager.default.replaceItemAt(destination,withItemAt:temporary) }
        else { try FileManager.default.moveItem(at:temporary,to:destination) }
        return skipped
    }
    /// BGRA frame of `size` with the image fitted on black.
    static func stillBuffer(_ image: CGImage,size: CGSize) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(nil,Int(size.width),Int(size.height),kCVPixelFormatType_32BGRA,[kCVPixelBufferCGImageCompatibilityKey:true,kCVPixelBufferCGBitmapContextCompatibilityKey:true] as CFDictionary,&buffer) == kCVReturnSuccess,let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer,[]); defer { CVPixelBufferUnlockBaseAddress(buffer,[]) }
        guard let context=CGContext(data:CVPixelBufferGetBaseAddress(buffer),width:Int(size.width),height:Int(size.height),bitsPerComponent:8,bytesPerRow:CVPixelBufferGetBytesPerRow(buffer),
              space:CGColorSpace(name:CGColorSpace.itur_709) ?? CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.setFillColor(CGColor(gray:0,alpha:1)); context.fill(CGRect(origin:.zero,size:size))
        let scale=min(size.width/CGFloat(image.width),size.height/CGFloat(image.height))
        let w=CGFloat(image.width)*scale,h=CGFloat(image.height)*scale
        context.interpolationQuality = .high; context.draw(image,in:CGRect(x:(size.width-w)/2,y:(size.height-h)/2,width:w,height:h))
        return buffer
    }
    /// The cover image at full resolution (orientation applied), for drawing as the whole picture.
    static func fullImage(path: String) throws -> CGImage {
        guard let source=CGImageSourceCreateWithURL(URL(fileURLWithPath:path) as CFURL,nil),
              let image=CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:4096] as CFDictionary)
        else { throw SubtitleError.invalid(L("无法读取封面图片：{0}",[path])) }
        return image
    }
    /// "<name>-cover.mp4" beside the source, or "<name>-cover 2.mp4" and so on when taken; never an existing file.
    static func coverCopyURL(for source: URL) -> URL {
        let folder=source.deletingLastPathComponent(),base=source.deletingPathExtension().lastPathComponent+"-cover"
        var candidate=folder.appendingPathComponent(base+".mp4"),n=2
        while FileManager.default.fileExists(atPath:candidate.path) { candidate=folder.appendingPathComponent("\(base) \(n).mp4"); n+=1 }
        return candidate
    }
    static func metadata(_ jpeg: Data) -> AVMetadataItem {
        let item=AVMutableMetadataItem()
        item.keySpace = .iTunes; item.key=AVMetadataKey.iTunesMetadataKeyCoverArt as NSString
        item.dataType=kCMMetadataBaseDataType_JPEG as String
        item.value=jpeg as NSData
        return item
    }
}

/// Shows the cover over the preview without taking clicks from the subtitle overlay.
final class CoverPosterView: NSImageView {
    override init(frame: NSRect) {
        super.init(frame:frame); imageScaling = .scaleProportionallyUpOrDown; wantsLayer=true; layer?.backgroundColor=NSColor.black.cgColor
        isHidden=true; setAccessibilityLabel(L("封面"))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

extension EditorController {
    var coverButton: NSButton? { center.subviews.first { $0.identifier?.rawValue == "cover" } as? NSButton }
    func showCoverMenu() {
        guard !busy,let button=coverButton else { return }
        let menu=NSMenu(); menu.autoenablesItems=false
        let frame=NSMenuItem(title:L("使用当前画面作为封面"),action:nil,keyEquivalent:""); frame.target=self; frame.action=#selector(setCoverFromCurrentFrame); menu.addItem(frame)
        let image=NSMenuItem(title:L("选择图片作为封面…"),action:nil,keyEquivalent:""); image.target=self; image.action=#selector(chooseCoverImage); menu.addItem(image)
        let replace=NSMenuItem(title:L("用封面图片替换整段画面"),action:nil,keyEquivalent:""); replace.target=self; replace.action=#selector(toggleCoverReplacesPicture)
        // Without an image cover these items first ask for an image instead of being greyed out.
        replace.state=project.cover?.replacementImagePath != nil ? .on : .off
        replace.toolTip=L("预览和导出的每一帧都显示封面图片，声音和字幕不变；仅适用于图片封面"); menu.addItem(replace)
        menu.addItem(.separator())
        let only=NSMenuItem(title:L("换封面照片（整段画面，声音不变）…"),action:nil,keyEquivalent:""); only.target=self; only.action=#selector(replaceCoverOnly)
        only.toolTip=L("另存一份：整段画面换成封面照片，声音原样复制，并写入封面缩略图；不加字幕和剪辑，原文件不变"); menu.addItem(only)
        menu.addItem(.separator())
        let preview=NSMenuItem(title:L("预览封面"),action:nil,keyEquivalent:""); preview.target=self; preview.action=#selector(previewCover); preview.isEnabled=project.cover != nil; menu.addItem(preview)
        let clear=NSMenuItem(title:L("清除封面"),action:nil,keyEquivalent:""); clear.target=self; clear.action=#selector(clearCover); clear.isEnabled=project.cover != nil; menu.addItem(clear)
        menu.popUp(positioning:nil,at:NSPoint(x:0,y:button.bounds.height+4),in:button)
    }
    @objc func setCoverFromCurrentFrame() {
        guard !busy else { return }; pauseForEditing()
        var next=project; next.cover=VideoCover(time:current); coverPinnedAt=current
        commit(next,name:L("设置封面")); statusLabel.stringValue=L("封面已设为 {0} 的画面，导出时写入 MP4",[SRT.timestamp(current)])
    }
    @objc func chooseCoverImage() { _=pickCoverImage() }
    /// Asks for an image and sets it as cover; returns false when cancelled. Choosing another image keeps the
    /// replace-picture switch unless `replacesPicture` is given.
    @discardableResult func pickCoverImage(replacesPicture: Bool?=nil) -> Bool {
        guard !busy else { return false }; pauseForEditing()
        let panel=NSOpenPanel(); panel.allowedContentTypes=[.image]; panel.allowsMultipleSelection=false; panel.message=L("选择封面图片")
        guard panel.runModal() == .OK,let url=panel.url else { return false }
        guard let source=CGImageSourceCreateWithURL(url as CFURL,nil),CGImageSourceGetCount(source)>0 else { showError(SubtitleError.invalid(L("无法读取封面图片：{0}",[url.path]))); return false }
        var next=project; next.cover=VideoCover(imagePath:url.path,replacesPicture:replacesPicture ?? project.cover?.replacesPicture); coverPinnedAt=current
        commit(next,name:L("设置封面")); statusLabel.stringValue=L("封面已设为 {0}，导出时写入 MP4",[url.lastPathComponent])
        return project.cover?.imagePath == url.path
    }
    @objc func toggleCoverReplacesPicture() {
        guard !busy else { return }
        guard var cover=project.cover,!(cover.imagePath ?? "").isEmpty else {
            if pickCoverImage(replacesPicture:true) { statusLabel.stringValue=L("整段画面已替换为封面图片，声音和字幕不变") }
            return
        }
        pauseForEditing()
        let on=cover.replacementImagePath == nil; cover.replacesPicture=on ? true : nil
        var next=project; next.cover=cover
        commit(next,name:on ? L("封面替换整段画面") : L("恢复原视频画面"))
        statusLabel.stringValue=on ? L("整段画面已替换为封面图片，声音和字幕不变") : L("已恢复原视频画面")
    }
    /// Writes a copy of the project's MP4 whose picture is the cover photo and whose audio is copied unchanged
    /// (no subtitles or edits); the photo is also embedded as the cover thumbnail.
    @objc func replaceCoverOnly() {
        guard !busy else { return }
        // The photo becomes the whole picture, so a frame cover is not enough: ask for an image.
        if (project.cover?.imagePath ?? "").isEmpty,!pickCoverImage() { return }
        guard let imagePath=project.cover?.imagePath,!imagePath.isEmpty else { return }
        pauseForEditing()
        // The project's video is the MP4 to change; only a project without video asks for one.
        let main=(project.videoPath.isEmpty ? project.allClips.first?.path : project.videoPath).map { URL(fileURLWithPath:$0) }
        let source: URL
        if let main { source=main } else {
            let open=NSOpenPanel(); open.allowedContentTypes=[.mpeg4Movie,.quickTimeMovie]; open.allowsMultipleSelection=false
            open.message=L("选择要更换封面的 MP4（不会修改原文件）")
            guard open.runModal() == .OK,let picked=open.url else { return }
            source=picked
        }
        // Saved next to the source as "<name>-cover.mp4" (numbered if taken); a read-only folder asks where to save.
        let destination: URL
        if FileManager.default.isWritableFile(atPath:source.deletingLastPathComponent().path) { destination=CoverArt.coverCopyURL(for:source) } else {
            let save=NSSavePanel(); save.allowedContentTypes=[.mpeg4Movie]; save.directoryURL=videoOutputDirectory
            save.nameFieldStringValue=CoverArt.coverCopyURL(for:source).lastPathComponent
            guard save.runModal() == .OK,let picked=save.url else { return }
            destination=picked
        }
        let protected=Set((project.allClips.map(\.path)+project.music.map(\.path)+[source.path]).map { URL(fileURLWithPath:$0).resolvingSymlinksInPath().standardizedFileURL })
        guard !protected.contains(destination.resolvingSymlinksInPath().standardizedFileURL) else { showError(SubtitleError.invalid(L("不能覆盖源视频"))); return }
        let snapshot=project; setBusy(true); statusLabel.stringValue=L("正在写入封面…")
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let result=Result { () -> [AVMediaType] in
                guard let jpeg=try CoverArt.jpeg(project:snapshot) else { throw SubtitleError.invalid(L("尚未设置封面")) }
                return try CoverArt.replaceCover(source:source,destination:destination,jpeg:jpeg,picture:try CoverArt.fullImage(path:imagePath))
            }
            DispatchQueue.main.async {
                guard let self else { return }; self.setBusy(false)
                switch result {
                case .success(let skipped):
                    let size=ByteCountFormatter.string(fromByteCount:Int64((try? destination.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0),countStyle:.file)
                    self.statusLabel.stringValue=L("封面已写入：{0}（{1}）",[destination.lastPathComponent,size])+(skipped.isEmpty ? "" : " · "+L("未保留 {0} 条内嵌字幕等轨道",[String(skipped.count)]))
                    NSWorkspace.shared.activateFileViewerSelecting([destination])
                case .failure(let error): self.statusLabel.stringValue=error.localizedDescription; self.showError(error)
                }
            }
        }
    }
    @objc func clearCover() {
        guard !busy else { return }
        var next=project; next.cover=nil
        commit(next,name:L("清除封面")); statusLabel.stringValue=L("已清除封面")
    }
    @objc func previewCover() {
        let snapshot=project; statusLabel.stringValue=L("正在生成封面预览…")
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let result=Result { try CoverArt.jpeg(project:snapshot) }
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .success(let data?):
                    guard let image=NSImage(data:data) else { return }
                    self.statusLabel.stringValue=self.coverDescription
                    let alert=NSAlert(); alert.messageText=L("封面预览"); alert.informativeText=self.coverDescription
                    let side: CGFloat=420, scale=min(side/image.size.width,side/image.size.height)
                    let view=NSImageView(frame:NSRect(x:0,y:0,width:image.size.width*scale,height:image.size.height*scale)); view.image=image; view.imageScaling = .scaleProportionallyUpOrDown
                    alert.accessoryView=view; alert.addButton(withTitle:L("好")); alert.runModal()
                case .success(nil): self.statusLabel.stringValue=L("尚未设置封面")
                case .failure(let error): self.statusLabel.stringValue=error.localizedDescription; self.showError(error)
                }
            }
        }
    }
    /// Renders the poster in the background when the cover (or, for a frame cover, the edit) changes.
    func refreshCoverPoster() {
        guard let cover=project.cover,!cover.isEmpty,!project.allClips.isEmpty else {
            coverPosterSource=nil; coverPosterToken=nil; coverPoster.image=nil; refreshPictureOverride(); refreshCoverPosterVisibility(); return
        }
        let usesImage = !(cover.imagePath ?? "").isEmpty
        if let source=coverPosterSource,usesImage ? source.cover?.imagePath == cover.imagePath : source == project { refreshPictureOverride(); refreshCoverPosterVisibility(); return }
        let snapshot=project, token=UUID(); coverPosterSource=snapshot; coverPosterToken=token
        // A frame cover keeps its old poster while it re-renders after an edit, so it does not flicker.
        if usesImage { coverPoster.image=nil }
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let data=try? CoverArt.jpeg(project:snapshot)
            DispatchQueue.main.async {
                guard let self,self.coverPosterToken == token else { return }
                self.coverPoster.image=data.flatMap { NSImage(data:$0) }; self.refreshPictureOverride(); self.refreshCoverPosterVisibility()
            }
        }
    }
    func refreshPictureOverride() {
        let image=project.cover?.replacementImagePath == nil ? nil : coverPoster.image
        if timeline.pictureOverride !== image { timeline.pictureOverride=image; timeline.needsDisplay=true }
    }
    func refreshCoverPosterVisibility() {
        if player.rate != 0 || coverPinnedAt.map({ abs($0-current)>40 }) == true { coverPinnedAt=nil }
        let atStart=current<=40 || coverPinnedAt != nil
        coverPoster.isHidden = coverPoster.image == nil || project.cover == nil || player.rate != 0 || overlay.eraseMode || !atStart
    }
    var coverDescription: String {
        guard let cover=project.cover,!cover.isEmpty else { return L("封面：未设置（播放器使用首帧）") }
        if let path=cover.replacementImagePath { return L("封面：图片 {0} · 替换整段画面",[URL(fileURLWithPath:path).lastPathComponent]) }
        if let path=cover.imagePath,!path.isEmpty { return L("封面：图片 {0}",[URL(fileURLWithPath:path).lastPathComponent]) }
        return L("封面：{0} 的画面",[SRT.timestamp(cover.frameTime(duration:project.duration))])
    }
    func refreshCoverButton() {
        guard let button=coverButton else { return }
        button.isEnabled = !busy && !project.allClips.isEmpty
        button.toolTip=coverDescription
        button.contentTintColor=project.cover == nil ? nil : accent
    }
}
