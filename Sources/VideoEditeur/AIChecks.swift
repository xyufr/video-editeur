import AppKit
import AVFoundation
import SubtitleCore

/// `--check-ai-tools [video] [music]`: MCP stdio server ↔ app bridge round trip on a temporary socket,
/// LUT rendering through the shared compositor, and beat detection / auto cut on real audio.
func runAIToolChecks(video: URL?,music: URL?,footage: URL?=nil) throws {
    func fail(_ text: String) -> Error { SubtitleError.invalid(text) }
    let directory=FileManager.default.temporaryDirectory.appendingPathComponent("ve-ai-\(UUID().uuidString.prefix(8))")
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:directory) }
    // Header at the minimum window width: AI sits right of Generate Subtitles, nothing overlaps, titles fit.
    do {
        let probe=EditorController(); probe.view.frame=NSRect(x:0,y:0,width:EditorController.minimumWindowWidth,height:760); probe.view.layoutSubtreeIfNeeded(); probe.layoutEditor()
        func frames() -> [CGRect] { [probe.panelToggles.frame]+[probe.header.subviews.first { $0.identifier?.rawValue == "newProject" }!,probe.importButton!,probe.generateButton!,probe.aiButton!,probe.header.subviews.first { $0.identifier?.rawValue == "save" }!].map(\.frame) }
        for title in [L("生成字幕"),L("继续字幕生成")] {
            probe.generateButton.title=title; probe.layoutEditor()
            let f=frames()
            guard zip(f,f.dropFirst()).allSatisfy({ $0.maxX <= $1.minX }),probe.generateButton.frame.width+0.5 >= probe.generateButton.fittingSize.width,
                  probe.aiButton.frame.minX>probe.generateButton.frame.maxX else { throw fail("Header overlap with \(title): \(f)") }
        }
        print("PASS header buttons at \(EditorController.minimumWindowWidth) pt: \(probe.generateButton.frame.width) / AI \(probe.aiButton.frame.width), no overlap")
    }
    // Sign-in status through fake CLIs; sign-in errors are recognised for both tools.
    let fakeClaude=directory.appendingPathComponent("claude"),fakeCodex=directory.appendingPathComponent("codex")
    try "#!/bin/sh\necho '{\"loggedIn\": true, \"authMethod\": \"claude.ai\", \"email\": \"a@example.com\"}'\n".write(to:fakeClaude,atomically:true,encoding:.utf8)
    try "#!/bin/sh\necho 'Not logged in' >&2\nexit 1\n".write(to:fakeCodex,atomically:true,encoding:.utf8)
    chmod(fakeClaude.path,0o755); chmod(fakeCodex.path,0o755)
    let fakeTools=ToolSettings(codex:fakeCodex.path,claude:fakeClaude.path)
    let claudeStatus=ModelAccount.status(.claude,fakeTools),codexStatus=ModelAccount.status(.codex,fakeTools)
    let missing=ModelAccount.status(.codex,ToolSettings(codex:directory.appendingPathComponent("none").path))
    guard claudeStatus.signedIn == true,claudeStatus.detail.contains("a@example.com"),codexStatus.signedIn == false,missing.signedIn == nil,
          ModelAccount.modelNeedingSignIn("AI（Claude）失败：Failed to authenticate: OAuth session expired") == .claude,
          ModelAccount.modelNeedingSignIn("codex 失败（1）\n401 Unauthorized") == .codex,
          ModelAccount.modelNeedingSignIn("Claude 翻译失败：rate limited") == nil else { throw fail("Account status \(claudeStatus) \(codexStatus) \(missing)") }
    print("PASS AI account status for signed-in / signed-out / missing CLIs and sign-in error detection")
    let socket=directory.appendingPathComponent("mcp.sock").path
    setenv("VIDEOEDITEUR_MCP_SOCKET",socket,1)

    let editor=EditorController(); _=editor.view
    if let video {
        var project=try Project().replacingClips([VideoClip(path:video.path,duration:try MediaProbe(video.path).duration)])
        let d=project.duration
        project=try project.splittingClip(project.clips[0].id,at:d/3)
        project=try project.splittingClip(project.clips[1].id,at:d*2/3)
        if let music { project.backgroundMusic=[BackgroundMusic(path:music.path,duration:Int64(CMTimeGetSeconds(AVURLAsset(url:music).duration)*1000))] }
        editor.commit(project,name:"check")
        guard editor.project.clips.count == 3 else { throw fail("Fixture project was not installed") }
    }
    try editor.startAgentBridge()
    defer { editor.stopAgentBridge() }
    guard (try? FileManager.default.attributesOfItem(atPath:socket)[.posixPermissions] as? Int) == 0o600 else { throw fail("Socket is not private (0600)") }

    // Drive the real `--mcp` stdio process; the main run loop keeps serving the app side meanwhile.
    let process=Process(); process.executableURL=URL(fileURLWithPath:Bundle.main.executablePath!); process.arguments=["--mcp"]
    let input=Pipe(),output=Pipe(); process.standardInput=input; process.standardOutput=output
    try process.run()
    var lines: [String]=[],buffer=Data()
    let reading=DispatchQueue(label:"check.mcp.read"),lock=NSLock()
    reading.async {
        while true {
            let chunk=output.fileHandleForReading.availableData; if chunk.isEmpty { return }
            lock.lock(); buffer.append(chunk)
            while let end=buffer.firstIndex(of:10) { lines.append(String(decoding:buffer.prefix(upTo:end),as:UTF8.self)); buffer.removeSubrange(...end) }
            lock.unlock()
        }
    }
    var nextID=0
    func rpc(_ method: String,_ params: [String:Any]=[:]) throws -> [String:Any] {
        nextID+=1; let id=nextID
        let message: [String:Any]=["jsonrpc":"2.0","id":id,"method":method,"params":params]
        input.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject:message)+Data([10]))
        let deadline=Date().addingTimeInterval(60)
        while Date()<deadline {
            RunLoop.main.run(until:Date().addingTimeInterval(0.02))
            lock.lock(); let snapshot=lines; lock.unlock()
            for line in snapshot {
                if let object=try? JSONSerialization.jsonObject(with:Data(line.utf8)) as? [String:Any],object["id"] as? Int == id { return object }
            }
        }
        throw fail("No MCP response to \(method)")
    }
    func call(_ tool: String,_ arguments: [String:Any]=[:]) throws -> (ok: Bool,value: [String:Any]) {
        let response=try rpc("tools/call",["name":tool,"arguments":arguments])
        guard let result=response["result"] as? [String:Any],let content=result["content"] as? [[String:Any]],let text=content.first?["text"] as? String,
              let value=try JSONSerialization.jsonObject(with:Data(text.utf8)) as? [String:Any] else { throw fail("Bad tools/call result for \(tool): \(response)") }
        return (!(result["isError"] as? Bool ?? true),value)
    }
    let initialize=try rpc("initialize",["protocolVersion":"2025-06-18","capabilities":[:],"clientInfo":["name":"check","version":"1"]])
    guard ((initialize["result"] as? [String:Any])?["serverInfo"] as? [String:Any])?["name"] as? String == "video-editeur" else { throw fail("initialize failed: \(initialize)") }
    input.fileHandleForWriting.write(Data("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}\n".utf8))
    let list=try rpc("tools/list")
    let names=((list["result"] as? [String:Any])?["tools"] as? [[String:Any]])?.compactMap { $0["name"] as? String } ?? []
    guard names.contains("auto_cut_to_beat"),names.contains("set_look"),names.contains("get_project") else { throw fail("tools/list incomplete: \(names)") }
    let unknown=try rpc("bogus/method")
    guard (unknown["error"] as? [String:Any])?["code"] as? Int == -32601 else { throw fail("Unknown method not rejected") }
    let project=try call("get_project")
    guard project.ok,(project.value["duration_ms"] as? NSNumber)?.int64Value == editor.project.duration else { throw fail("get_project mismatch: \(project)") }
    print("PASS MCP stdio initialize, tools/list, unknown method, get_project via private socket")

    guard let video else { process.terminate(); return }
    let first=editor.project.clips[0]
    let split=try call("split_clip",["clip_id":first.id.uuidString,"at_ms":first.duration/2])
    guard split.ok,editor.project.clips.count == 4 else { throw fail("split_clip failed: \(split)") }
    let undo=try call("history",["action":"undo"])
    guard undo.ok,editor.project.clips.count == 3 else { throw fail("history undo failed: \(undo)") }
    var locked=editor.project; locked.lockVideoTrack=true; editor.commit(locked,name:"lock")
    let refused=try call("delete_clip",["clip_id":first.id.uuidString])
    guard !refused.ok,editor.project.clips.count == 3,NSApp.modalWindow == nil else { throw fail("Locked video track was edited: \(refused)") }
    var unlocked=editor.project; unlocked.lockVideoTrack=nil; editor.commit(unlocked,name:"unlock")
    let look=try call("set_look",["clip_ids":["all"],"look":"tealOrange","intensity":0.8])
    guard look.ok,editor.project.clips.allSatisfy({ $0.look == ColorLook(builtIn:.tealOrange,intensity:0.8) }) else { throw fail("set_look failed: \(look)") }
    print("PASS MCP split, undo, locked-track refusal without alert, set_look on all clips")

    // LUT rendering: a built-in look changes the picture, an identity .cube leaves it unchanged.
    func frame(_ look: ColorLook?) throws -> [UInt8] {
        var p=try Project().replacingClips([VideoClip(path:video.path,duration:try MediaProbe(video.path).duration)])
        var clips=p.clips; clips[0].look=look; p=try p.replacingClips(clips)
        let edited=try EditedAsset(project:p,color:.sdr,subtitles:false)
        let generator=AVAssetImageGenerator(asset:edited.asset); generator.videoComposition=edited.video
        generator.requestedTimeToleranceBefore = .zero; generator.requestedTimeToleranceAfter = .zero; generator.maximumSize=CGSize(width:160,height:160)
        let image=try generator.copyCGImage(at:CMTime(value:1,timescale:1),actualTime:nil)
        var bytes=[UInt8](repeating:0,count:image.width*image.height*4)
        CIContext().render(CIImage(cgImage:image),toBitmap:&bytes,rowBytes:image.width*4,bounds:CGRect(x:0,y:0,width:image.width,height:image.height),format:.RGBA8,colorSpace:CGColorSpace(name:CGColorSpace.sRGB))
        return bytes
    }
    func difference(_ a: [UInt8],_ b: [UInt8]) -> Double { Double(zip(a,b).reduce(0) { $0+abs(Int($1.0)-Int($1.1)) })/Double(a.count) }
    var identity="LUT_3D_SIZE 2\n"; for b in 0..<2 { for g in 0..<2 { for r in 0..<2 { identity+="\(r) \(g) \(b)\n" } } }
    let cube=directory.appendingPathComponent("identity.cube"); try identity.write(to:cube,atomically:true,encoding:.utf8)
    let plain=try frame(nil),graded=try frame(ColorLook(builtIn:.blackWhite)),same=try frame(ColorLook(path:cube.path)),half=try frame(ColorLook(builtIn:.blackWhite,intensity:0.5))
    let full=difference(plain,graded),partial=difference(plain,half),none=difference(plain,same)
    guard full>3,none<1.5,partial>full*0.3,partial<full*0.75 else { throw fail("LUT render differences full=\(full) half=\(partial) identity=\(none)") }
    print(String(format:"PASS LUT rendering: look Δ%.1f, 50%% Δ%.1f, identity .cube Δ%.2f",full,partial,none))

    // Speed: each output frame shows the source frame the clip maps it to; audio and export follow the new length.
    let sourceLength=try MediaProbe(video.path).duration
    let plainClip=VideoClip(path:video.path,duration:sourceLength)
    func picture(_ clip: VideoClip,at ms: Int64) throws -> [UInt8] {
        let p=try Project().replacingClips([clip])
        let edited=try EditedAsset(project:p,color:.sdr,subtitles:false)
        let generator=AVAssetImageGenerator(asset:edited.asset); generator.videoComposition=edited.video
        generator.requestedTimeToleranceBefore = .zero; generator.requestedTimeToleranceAfter = .zero; generator.maximumSize=CGSize(width:160,height:160)
        let image=try generator.copyCGImage(at:CMTime(value:ms,timescale:1000),actualTime:nil)
        var bytes=[UInt8](repeating:0,count:image.width*image.height*4)
        CIContext().render(CIImage(cgImage:image),toBitmap:&bytes,rowBytes:image.width*4,bounds:CGRect(x:0,y:0,width:image.width,height:image.height),format:.RGBA8,colorSpace:CGColorSpace(name:CGColorSpace.sRGB))
        return bytes
    }
    var worstMatch=0.0,bestOther=Double.infinity
    for clip in [plainClip.withSpeed(2),plainClip.withSpeed(0.5),plainClip.withRamp(SpeedRampPreset.hero.points(sourceStart:0,sourceEnd:sourceLength))] {
        let p=try Project().replacingClips([clip])
        let edited=try EditedAsset(project:p,color:.sdr,subtitles:false)
        let length=Int64((CMTimeGetSeconds(edited.asset.duration)*1000).rounded())
        let audioEnd=edited.asset.tracks(withMediaType:.audio).map { Int64((CMTimeGetSeconds(CMTimeRangeGetEnd($0.timeRange))*1000).rounded()) }.max() ?? -1
        guard abs(length-clip.duration)<=40,abs(audioEnd-clip.duration)<=60 else { throw fail("Speed composition length \(length) audio \(audioEnd) expected \(clip.duration)") }
        for offset in [clip.duration/5,clip.duration/2,clip.duration*4/5] {
            let shown=try picture(clip,at:offset),expected=try picture(plainClip,at:clip.sourceTime(atOffset:offset))
            let wrong=try picture(plainClip,at:min(sourceLength-50,offset))
            worstMatch=max(worstMatch,difference(shown,expected))
            if clip.sourceTime(atOffset:offset)-offset>400 || offset-clip.sourceTime(atOffset:offset)>400 { bestOther=min(bestOther,difference(shown,wrong)) }
        }
    }
    guard worstMatch<6,bestOther>worstMatch*1.5 else { throw fail(String(format:"Speed frames: mapped Δ%.1f, unmapped Δ%.1f",worstMatch,bestOther)) }
    var spedProject=try Project().replacingClips([plainClip.withSpeed(2)])
    spedProject.cues=[Cue(language:.fr,start:100,end:900,text:"vite")]
    let spedOut=directory.appendingPathComponent("speed-export.mp4")
    try VideoExporter().run(project:spedProject,destination:spedOut) {_ in}
    let exported=try MediaProbe(spedOut.path).duration
    guard abs(exported-spedProject.duration)<=80 else { throw fail("Speed export length \(exported) expected \(spedProject.duration)") }
    let rampCall=try call("set_speed_ramp",["clip_id":editor.project.clips[0].id.uuidString,"preset":"bulletTime"])
    guard rampCall.ok,editor.project.clips[0].speedRamp?.count == 6 else { throw fail("set_speed_ramp failed: \(rampCall)") }
    _=try call("history",["action":"undo"])
    print(String(format:"PASS speed 2×/0.5×/hero ramp: frames match mapped source Δ%.1f (unmapped Δ%.1f), audio follows, 2× export %lld ms, MCP ramp",worstMatch,bestOther,exported))

    if let footage {
        // AI Vision: analyse a 9 s video (3 s abstract picture, 3 s "BONJOUR PARIS" on white, 3 s dark grey) into a temporary cache.
        FootageIndexer.folderOverride=directory.appendingPathComponent("vision")
        defer { FootageIndexer.folderOverride=nil; FootageIndexer.shared.reset() }
        FootageIndexer.shared.reset()
        guard FootageIndexer.shared.prepare(paths:[footage.path]) == 1 else { throw fail("Footage was not queued") }
        let analysisDeadline=Date().addingTimeInterval(120)
        while FootageIndexer.shared.isAnalyzing(),Date()<analysisDeadline { RunLoop.main.run(until:Date().addingTimeInterval(0.1)) }
        guard let index=FootageIndexer.shared.snapshot()[footage.path],index.samples.count == 9,FootageIndexer.cached(footage.path) == index else { throw fail("Footage analysis missing or not cached") }
        let fullLength=try MediaProbe(footage.path).duration
        var clip=VideoClip(path:footage.path,duration:fullLength)
        var p=try Project().replacingClips([clip])
        let text=FootageSearch.search(FootageIndexer.query("bonjour"),project:p,indexes:[footage.path:index]).filter { $0.kind == .onScreenText }
        guard text.count == 1,text[0].start == 3000,text[0].end == 6000 else { throw fail("On-screen text hits \(text)") }
        // Whatever Vision recognised in the last third is found by its own label, through a 2× speed-up.
        guard let label=index.samples.filter({ $0.time>6000 }).flatMap({ $0.labels.filter { $0.value>=0.3 }.map(\.key) }).first else { throw fail("No labels in dark section: \(index.samples.map(\.labels))") }
        clip=clip.withSpeed(2); p=try Project().replacingClips([clip])
        let seen=FootageSearch.search(FootageIndexer.query(label.replacingOccurrences(of:"_",with:" ")),project:p,indexes:[footage.path:index]).filter { $0.kind == .visual }
        guard seen.contains(where:{ $0.start>=2750 && $0.start<=3250 && $0.end == 4500 }) else { throw fail("Label \(label) hits at 2×: \(seen)") }
        // MCP search on the open project, then undo the test project.
        var footageProject=editor.project; footageProject=try footageProject.replacingClips([VideoClip(path:footage.path,duration:fullLength)])
        editor.commit(footageProject,name:"footage")
        let found=try call("search_footage",["query":"BONJOUR PARIS","wait_seconds":5])
        let mcpHits=found.value["hits"] as? [[String:Any]] ?? []
        guard found.ok,mcpHits.first?["kind"] as? String == "text",(found.value["analysed_videos"] as? NSNumber)?.intValue == 1 else { throw fail("search_footage failed: \(found)") }
        _=try call("history",["action":"undo"])
        // Picture quality: crisp text frames score far above the flat dark ones; text has a salient subject.
        let textFrames=index.samples.filter { (3000..<6000).contains($0.time) },darkFrames=index.samples.filter { $0.time>6000 }
        guard textFrames.allSatisfy({ ($0.sharpness ?? 0)>0.8 && $0.subject != nil }),darkFrames.allSatisfy({ ($0.sharpness ?? 1)<0.2 }) else {
            throw fail("Sharpness/subject text \(textFrames.map { ($0.sharpness,$0.subject) }) dark \(darkFrames.map(\.sharpness))")
        }
        if #available(macOS 15.0, *) { guard index.samples.allSatisfy({ $0.aesthetics != nil }) else { throw fail("Aesthetics missing") } }
        print(String(format:"PASS AI Vision quality: text sharpness ≥ %.2f with subject, dark ≤ %.2f%@",textFrames.compactMap(\.sharpness).min() ?? 0,darkFrames.compactMap(\.sharpness).max() ?? 0,
                     index.samples.first?.aesthetics == nil ? "" : ", aesthetics scored"))

        // Highlight reel over two copies of the clip, 2 s pieces on the 120 BPM click track, without and with AI confirmation.
        if let music {
            var reelBase=try Project().replacingClips([VideoClip(path:footage.path,duration:fullLength),VideoClip(path:footage.path,duration:fullLength)])
            reelBase.backgroundMusic=[BackgroundMusic(path:music.path,duration:Int64(CMTimeGetSeconds(AVURLAsset(url:music).duration)*1000))]
            var options=HighlightOptions(query:label.replacingOccurrences(of:"_",with:" "),seconds:2)
            options.requireComplete=false
            let indexes=[footage.path:index]
            let quiet=try HighlightMaker.plan(options,project:reelBase,indexes:indexes,tools:ToolSettings(),runner:CommandRunner()) { _ in }
            let (reel,aligned)=try reelBase.highlightReel(quiet.picks,beats:quiet.beats,length:2000)
            let cuts=reel.placements.map(\.end),beats=quiet.beats ?? []
            guard quiet.picks.count == 2,aligned == 2,reel.clips.allSatisfy({ abs($0.duration-2000)<=100 && $0.sourceStart>=5500 }),
                  cuts.allSatisfy({ cut in beats.contains { abs($0-cut)<=3 } }) else {
                throw fail("Highlight reel \(quiet.picks) aligned \(aligned) clips \(reel.clips.map { ($0.sourceStart,$0.duration) })")
            }
            // Fake Claude: rejects clip 1's frames; records its arguments; checks the frame files exist.
            let log=directory.appendingPathComponent("claude-args.txt")
            let claudeScript="""
            #!/bin/sh
            echo "$@" > '\(log.path)'
            prompt=$(cat)
            frames=""
            for id in $(echo "$prompt" | sed -n 's/^- id \\(c[0-9]*_[0-9]*\\):.*/\\1/p'); do
              [ -f "$id.jpg" ] || { echo '{"is_error":true,"result":"missing frame"}'; exit 1; }
              case $id in c1_*) ok=false ;; *) ok=true ;; esac
              frames="$frames{\\"id\\":\\"$id\\",\\"shows_target\\":$ok,\\"fully_visible\\":true,\\"sharp\\":true},"
            done
            echo "{\\"structured_output\\":{\\"frames\\":[${frames%,}]}}"
            """
            let fake=directory.appendingPathComponent("claude-vision"); try claudeScript.write(to:fake,atomically:true,encoding:.utf8); chmod(fake.path,0o755)
            var claudeTools=ToolSettings(codex:directory.appendingPathComponent("none").path,claude:fake.path); claudeTools.model = .claude
            options.confirm=true
            let checked=try HighlightMaker.plan(options,project:reelBase,indexes:indexes,tools:claudeTools,runner:CommandRunner()) { _ in }
            let args=(try? String(contentsOf:log,encoding:.utf8)) ?? ""
            guard checked.picks.count == 1,checked.picks[0].clipID == reelBase.clips[1].id,checked.rejected == 1,checked.confirmedBy == .claude,
                  args.contains("--tools Read"),args.contains("--allowedTools Read") else { throw fail("Claude confirmation \(checked) args \(args)") }
            // Fake Codex: needs --image for every frame and writes the answer to -o.
            let codexScript="""
            #!/bin/sh
            out=""; images=0
            while [ $# -gt 0 ]; do
              case "$1" in -o) out="$2"; shift ;; --image) [ -f "$2" ] && images=$((images+1)); shift ;; esac
              shift
            done
            cat > /dev/null
            echo "{\\"frames\\":[{\\"id\\":\\"c1_1\\",\\"shows_target\\":true,\\"fully_visible\\":true,\\"sharp\\":true},{\\"id\\":\\"c2_1\\",\\"shows_target\\":$([ $images -ge 2 ] && echo true || echo false),\\"fully_visible\\":true,\\"sharp\\":true}]}" > "$out"
            """
            let fakeCodex2=directory.appendingPathComponent("codex-vision"); try codexScript.write(to:fakeCodex2,atomically:true,encoding:.utf8); chmod(fakeCodex2.path,0o755)
            var codexTools=ToolSettings(codex:fakeCodex2.path,claude:directory.appendingPathComponent("none").path); codexTools.model = .codex
            let viaCodex=try HighlightMaker.plan(options,project:reelBase,indexes:indexes,tools:codexTools,runner:CommandRunner()) { _ in }
            guard viaCodex.picks.count == 2,viaCodex.rejected == 0 else { throw fail("Codex confirmation \(viaCodex)") }
            // MCP make_highlights on the open project, then undo.
            editor.commit(reelBase,name:"highlights")
            let made=try call("make_highlights",["query":options.query,"seconds":2,"require_complete":false])
            guard made.ok,editor.project.clips.count == 2,abs(editor.project.duration-4000)<=100 else { throw fail("make_highlights failed: \(made)") }
            _=try call("history",["action":"undo"]); _=try call("history",["action":"undo"])
            print("PASS highlight reel: 2 pieces of ~2 s (\(reel.clips.map(\.duration)) ms) from source ≥ 5.5 s, cuts on beats \(cuts); Claude (Read tool) rejected 1 of 2; Codex got --image frames; MCP make_highlights")
        }
        let labelCount=Set(index.samples.flatMap(\.labels.keys)).count
        print("PASS AI Vision: 9 samples cached, BONJOUR PARIS found at \(text[0].start)–\(text[0].end) ms, \(labelCount) labels (\"\(label)\" found at 2×), MCP search_footage")
    }

    guard music != nil,let track=editor.project.music.first else { process.terminate(); return }
    // Music waveform: whole-file peaks, loud at each click (every 500 ms) and quiet between them.
    let whole=VideoClip(path:track.path,duration:track.sourceDuration)
    var peaks: [Float]=[]
    TimelineThumbnailJob().generateWaveforms(clips:[(ClipMediaKey(whole),whole)]) { _,p in peaks=p }
    let perMs=Double(peaks.count)/Double(track.sourceDuration)
    func level(_ from: Int64,_ to: Int64) -> Float { peaks[Int(Double(from)*perMs)..<min(peaks.count,Int(Double(to)*perMs))].max() ?? 0 }
    let clicks=(1...4).map { level(Int64($0)*500,Int64($0)*500+40) },gaps=(1...4).map { level(Int64($0)*500+150,Int64($0)*500+350) }
    guard peaks.count>=track.sourceDuration/25,clicks.min()!>0.2,gaps.max()!<0.02 else { throw fail("Music waveform peaks \(peaks.count) clicks \(clicks) gaps \(gaps)") }
    editor.loadMusicWaveform(track)
    let waveDeadline=Date().addingTimeInterval(20)
    while editor.timeline.musicWaveforms[track.path] == nil,Date()<waveDeadline { RunLoop.main.run(until:Date().addingTimeInterval(0.05)) }
    guard editor.timeline.musicWaveforms[track.path]?.count == peaks.count else { throw fail("Timeline did not receive the music waveform") }
    print(String(format:"PASS music waveform: %d peaks, clicks ≥ %.2f, gaps ≤ %.3f, delivered to timeline",peaks.count,clicks.min()!,gaps.max()!))

    let beats=try call("detect_beats")
    guard beats.ok,let bpm=(beats.value["bpm"] as? NSNumber)?.doubleValue,let times=beats.value["beats_ms"] as? [NSNumber],times.count>4 else { throw fail("detect_beats failed: \(beats)") }
    let cut=try call("auto_cut_to_beat",["every_beats":2])
    let points=Set(Project.cutPoints(beats:BeatAudio.timelineBeats(track,try BeatAudio.analysis(for:track)),every:2))
    let ends=editor.project.placements.dropLast().map(\.end)
    guard cut.ok,((cut.value["aligned_cuts"] as? NSNumber)?.intValue ?? 0)>=2,ends.allSatisfy(points.contains) else { throw fail("auto_cut_to_beat failed: \(cut) ends \(ends)") }
    print(String(format:"PASS beat detection %.1f BPM (%d beats) and auto cut: cuts at %@ ms",bpm,times.count,ends.map(String.init).joined(separator:", ")))
    process.terminate()
}
