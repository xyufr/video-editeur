import AppKit
import AVFoundation
import SubtitleCore

/// Decodes the used range of a music clip and finds its beats. Results are cached per file and range.
enum BeatAudio {
    private static let lock=NSLock()
    private static var cache: [String:BeatAnalysis]=[:]

    static func samples(path: String,from: Int64,to: Int64,rate: Double=22050) throws -> [Float] {
        let asset=AVURLAsset(url:URL(fileURLWithPath:path))
        guard let track=asset.tracks(withMediaType:.audio).first else { throw SubtitleError.invalid(L("背景音乐没有可用音频")) }
        let reader=try AVAssetReader(asset:asset)
        reader.timeRange=CMTimeRange(start:CMTime(value:from,timescale:1000),end:CMTime(value:to,timescale:1000))
        let output=AVAssetReaderTrackOutput(track:track,outputSettings:[AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:rate,AVNumberOfChannelsKey:1,
            AVLinearPCMBitDepthKey:32,AVLinearPCMIsFloatKey:true,AVLinearPCMIsBigEndianKey:false,AVLinearPCMIsNonInterleaved:false])
        output.alwaysCopiesSampleData=false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? SubtitleError.invalid(L("无法读取音乐")) }
        var result=[Float](); result.reserveCapacity(Int(Double(to-from)/1000*rate)+1024)
        var scratch=[Float]()
        while let buffer=output.copyNextSampleBuffer() {
            autoreleasepool {
                guard let block=CMSampleBufferGetDataBuffer(buffer) else { return }
                let length=CMBlockBufferGetDataLength(block)
                let count=length/4
                guard count>0 else { return }
                var lengthAtOffset=0, totalLength=0
                var rawPointer: UnsafeMutablePointer<Int8>?
                if CMBlockBufferGetDataPointer(block,atOffset:0,lengthAtOffsetOut:&lengthAtOffset,totalLengthOut:&totalLength,dataPointerOut:&rawPointer) == kCMBlockBufferNoErr,
                   let rawPointer, lengthAtOffset >= length {
                    rawPointer.withMemoryRebound(to:Float.self,capacity:count) { ptr in
                        result.append(contentsOf:UnsafeBufferPointer(start:ptr,count:count))
                    }
                } else {
                    if scratch.count < count { scratch=[Float](repeating:0,count:count) }
                    let status=scratch.withUnsafeMutableBytes {
                        CMBlockBufferCopyDataBytes(block,atOffset:0,dataLength:length,destination:$0.baseAddress!)
                    }
                    if status == kCMBlockBufferNoErr { result.append(contentsOf:scratch.prefix(count)) }
                }
            }
        }
        guard reader.status == .completed else { throw reader.error ?? SubtitleError.invalid(L("无法读取音乐")) }
        return result
    }
    /// Beats of the music clip's used range, relative to its source start.
    static func analysis(for music: BackgroundMusic) throws -> BeatAnalysis {
        let key="\(music.path)|\(music.sourceStart)|\(music.sourceEnd)"
        lock.lock(); if let hit=cache[key] { lock.unlock(); return hit }; lock.unlock()
        let rate=22050.0
        guard let result=BeatDetector.analyze(samples:try samples(path:music.path,from:music.sourceStart,to:music.sourceEnd,rate:rate),sampleRate:rate) else {
            throw SubtitleError.invalid(L("没有检测到节拍"))
        }
        lock.lock(); cache[key]=result; lock.unlock()
        return result
    }
    /// Beat times on the timeline for a music clip.
    static func timelineBeats(_ music: BackgroundMusic,_ analysis: BeatAnalysis) -> [Int64] {
        analysis.beats.map { music.start+$0 }.filter { $0>=music.start && $0<music.start+music.duration }
    }
    static func cut(_ project: Project,music: BackgroundMusic,analysis: BeatAnalysis,every: Int,maxCuts: Int?) throws -> (project: Project,aligned: Int) {
        try project.cuttingToBeat(Project.cutPoints(beats:timelineBeats(music,analysis),every:every),maxPointsPerClip:maxCuts)
    }
}

private var beatRequest=UUID()

extension EditorController {
    var beatMusic: BackgroundMusic? { project.music.first { $0.id == selectedMusic } ?? project.music.first }

    @objc func autoCutToBeat() {
        guard !busy else { return }
        guard !project.isVideoLocked else { showError(SubtitleError.invalid(L("视频轨道已锁定，请先解锁"))); return }
        guard !project.clips.isEmpty else { showError(SubtitleError.invalid(L("主视频轨道没有片段"))); return }
        guard let music=beatMusic else { showError(SubtitleError.invalid(L("请先通过“添加素材”导入音乐"))); return }
        pauseForEditing()
        let request=UUID(); beatRequest=request
        statusLabel.stringValue=L("正在分析音乐节拍…")
        DispatchQueue.global(qos:.userInitiated).async {
            let result=Result { try BeatAudio.analysis(for:music) }
            DispatchQueue.main.async { [weak self] in
                guard let self,beatRequest == request else { return }
                switch result {
                case .failure(let error): self.statusLabel.stringValue=error.localizedDescription; self.showError(error)
                case .success(let analysis): self.confirmBeatCut(music:music,analysis:analysis)
                }
            }
        }
    }

    func confirmBeatCut(music: BackgroundMusic,analysis: BeatAnalysis) {
        // The project may have changed while analysing; use the music clip as it is now.
        guard !busy,let current=project.music.first(where:{ $0.id == music.id }),current.path == music.path,current.sourceStart == music.sourceStart,current.sourceEnd == music.sourceEnd else { statusLabel.stringValue=""; return }
        let beats=BeatAudio.timelineBeats(current,analysis)
        let alert=NSAlert(); alert.messageText=L("自动卡点")
        alert.informativeText=L("{0} · 约 {1} BPM，检测到 {2} 拍。\n主轨道片段将按顺序首尾相接，每个剪切点落在节拍上；叠化会被移除，字幕跟随片段。可撤销。",
                                [URL(fileURLWithPath:current.path).lastPathComponent,String(format:"%.0f",analysis.bpm),String(beats.count)])
        let box=NSView(frame:NSRect(x:0,y:0,width:420,height:64))
        let everyTitle=label(L("剪切间隔"),size:12); everyTitle.frame=NSRect(x:0,y:36,width:150,height:22); box.addSubview(everyTitle)
        let every=NSPopUpButton(frame:NSRect(x:156,y:34,width:264,height:26))
        let choices=[1,2,4,8]
        every.addItems(withTitles:choices.map { $0 == 1 ? L("每拍") : L("每 {0} 拍",[String($0)]) }); every.selectItem(at:1); every.setAccessibilityLabel(L("剪切间隔")); box.addSubview(every)
        let lengthTitle=label(L("每段最长"),size:12); lengthTitle.frame=NSRect(x:0,y:4,width:150,height:22); box.addSubview(lengthTitle)
        let length=NSPopUpButton(frame:NSRect(x:156,y:2,width:264,height:26))
        let limits: [Int?]=[nil,1,2,4]
        length.addItems(withTitles:limits.map { $0.map { L("{0} 个间隔",[String($0)]) } ?? L("不限（保留素材长度）") }); length.setAccessibilityLabel(L("每段最长")); box.addSubview(length)
        alert.accessoryView=box; alert.addButton(withTitle:L("开始卡点")); alert.addButton(withTitle:L("取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { statusLabel.stringValue=""; return }
        do {
            let (next,aligned)=try BeatAudio.cut(project,music:current,analysis:analysis,every:choices[every.indexOfSelectedItem],maxCuts:limits[length.indexOfSelectedItem])
            commit(next,name:L("自动卡点"))
            statusLabel.stringValue=L("自动卡点：{0} 个剪切点对齐节拍（{1} BPM）",[String(aligned),String(format:"%.0f",analysis.bpm)])
        } catch { showError(error) }
    }
}
