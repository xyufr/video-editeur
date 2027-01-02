import AppKit
import AVFoundation
import SubtitleCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: NSWindow!
    var pendingURL: URL?
    let editor=EditorController()
    private(set) lazy var updater=UpdateController(editor:editor)
    func applicationDidFinishLaunching(_ notification: Notification) {
        Theme.apply()
        window=NSWindow(contentRect:NSRect(x:0,y:0,width:1440,height:900),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window.delegate=self
        window.title=L("视频工坊 · Video Éditeur"); window.minSize=NSSize(width:EditorController.minimumWindowWidth,height:760); window.contentViewController=editor; window.backgroundColor=Theme.palette.window; window.center(); window.makeKeyAndOrderFront(nil)
        let main=NSMenu()
        func menu(_ title: String) -> NSMenu { let item=NSMenuItem(); item.title=title; let submenu=NSMenu(title:title); item.submenu=submenu; main.addItem(item); return submenu }
        func item(_ menu: NSMenu,_ title: String,_ action: Selector,_ key: String,_ target: AnyObject?,shift: Bool=false) { let i=NSMenuItem(title:title,action:action,keyEquivalent:key); i.target=target; if shift { i.keyEquivalentModifierMask=[.command,.shift] }; menu.addItem(i) }
        let app=menu(L("视频工坊")); item(app,L("检查更新…"),#selector(UpdateController.checkNow),"",updater); item(app,L("自动检查更新"),#selector(UpdateController.toggleAutomatic(_:)),"",updater); app.items.last?.state=UpdateController.isAutomatic ? .on : .off; app.addItem(.separator()); item(app,L("设置…"),#selector(EditorController.showSettings),",",editor); item(app,L("AI 账户…"),#selector(EditorController.showAccounts),"",editor); app.addItem(.separator()); item(app,L("退出视频工坊"),#selector(NSApplication.terminate(_:)),"q",NSApp)
        let languageItem=NSMenuItem(title:L("界面语言"),action:nil,keyEquivalent:"")
        let languageMenu=NSMenu(title:L("界面语言")); languageItem.submenu=languageMenu; app.addItem(languageItem)
        for (title,code) in [("中文","zh"),("English","en")] {
            let choice=NSMenuItem(title:title,action:#selector(changeInterfaceLanguage(_:)),keyEquivalent:""); choice.target=self; choice.representedObject=code
            choice.state=InterfaceLanguage.preferred.rawValue == code ? .on : .off; languageMenu.addItem(choice)
        }
        let file=menu(L("文件")); item(file,L("新建工程"),#selector(EditorController.newProject),"n",editor); item(file,L("导入视频…"),#selector(EditorController.importVideo),"o",editor); item(file,L("打开工程…"),#selector(EditorController.chooseProject),"o",editor,shift:true); item(file,L("保存工程…"),#selector(EditorController.saveProject),"s",editor); file.addItem(.separator()); item(file,L("分段导出…"),#selector(EditorController.exportSplitVideos),"e",editor,shift:true)
        let edit=menu(L("编辑")); item(edit,L("撤销"),#selector(EditorController.undoAction),"z",editor); item(edit,L("重做"),#selector(EditorController.redoAction),"z",editor,shift:true)
        edit.addItem(.separator()); item(edit,L("剪切"),#selector(NSText.cut(_:)),"x",nil); item(edit,L("复制"),#selector(NSText.copy(_:)),"c",nil); item(edit,L("粘贴"),#selector(NSText.paste(_:)),"v",nil); item(edit,L("全选"),#selector(NSText.selectAll(_:)),"a",nil)
        let clips=menu(L("视频剪辑"))
        item(clips,L("添加素材…"),#selector(EditorController.appendVideos),"i",editor)
        item(clips,L("框选区域去字"),#selector(EditorController.beginRegionErase),"",editor)
        item(clips,L("管理去字区域…"),#selector(EditorController.manageEraseRegions),"",editor)
        item(clips,L("裁剪与特效…"),#selector(EditorController.editSelectedVideo),"e",editor)
        item(clips,L("在播放头分割素材"),#selector(EditorController.splitSelectedVideo),"b",editor)
        item(clips,L("视频片段前移"),#selector(EditorController.moveVideoEarlier),"",editor)
        item(clips,L("视频片段后移"),#selector(EditorController.moveVideoLater),"",editor)
        item(clips,L("删除素材片段"),#selector(EditorController.deleteSelectedVideo),"",editor)
        clips.addItem(.separator())
        item(clips,L("在播放头添加分割线"),#selector(EditorController.addSplitMarkAtPlayhead),"b",editor,shift:true)
        item(clips,L("输入多行切点…"),#selector(EditorController.showTextSplitMarks),"",editor)
        item(clips,L("批量添加分割线…"),#selector(EditorController.showBatchSplitMarks),"",editor)
        item(clips,L("上一个分割线"),#selector(EditorController.jumpToPreviousSplitMark),"[",editor)
        item(clips,L("下一个分割线"),#selector(EditorController.jumpToNextSplitMark),"]",editor)
        item(clips,L("清除全部分割线"),#selector(EditorController.clearAllSplitMarks),"",editor)
        item(clips,L("分段导出…"),#selector(EditorController.exportSplitVideos),"",editor)
        clips.addItem(.separator())
        item(clips,L("变速…"),#selector(EditorController.editClipSpeed),"r",editor,shift:true)
        item(clips,L("LUT 调色…"),#selector(EditorController.editColorLook),"l",editor,shift:true)
        item(clips,L("自动卡点（Auto Cut to Beat）…"),#selector(EditorController.autoCutToBeat),"j",editor,shift:true)
        item(clips,L("高光剪辑…"),#selector(EditorController.makeHighlights),"h",editor,shift:true)
        let ai=menu("AI")
        item(ai,"AI…",#selector(EditorController.showAIEdit),"k",editor)
        item(ai,L("查找画面…"),#selector(EditorController.showFootageSearch),"f",editor)
        item(ai,L("分析画面（AI Vision）"),#selector(EditorController.analyzeFootage),"",editor)
        item(ai,L("高光剪辑…"),#selector(EditorController.makeHighlights),"",editor)
        item(ai,L("AI 账户…"),#selector(EditorController.showAccounts),"",editor)
        item(ai,L("自动卡点（Auto Cut to Beat）…"),#selector(EditorController.autoCutToBeat),"",editor)
        item(ai,L("LUT 调色…"),#selector(EditorController.editColorLook),"",editor)
        ai.addItem(.separator())
        item(ai,L("允许 MCP 连接"),#selector(EditorController.toggleMCP(_:)),"",editor); ai.items.last?.state=AgentBridge.isEnabled ? .on : .off
        item(ai,L("MCP 连接说明…"),#selector(EditorController.showMCPSetup),"",editor)
        let appearance=menu(L("外观"))
        let themeItem=NSMenuItem(title:L("颜色主题"),action:nil,keyEquivalent:""); themeItem.submenu=Theme.makeMenu(target:self,action:#selector(changeColorTheme(_:))); appearance.addItem(themeItem)
        appearance.addItem(.separator())
        item(appearance,L("素材面板"),#selector(EditorController.toggleMediaPanel),"1",editor)
        item(appearance,L("属性面板"),#selector(EditorController.toggleInspectorPanel),"2",editor)
        item(appearance,L("时间轴面板"),#selector(EditorController.toggleTimelinePanel),"3",editor)
        // "Use System Setting" follows the macOS light/dark switch while the app runs.
        DistributedNotificationCenter.default().addObserver(forName:Notification.Name("AppleInterfaceThemeChangedNotification"),object:nil,queue:.main) { _ in
            if Theme.savedID == Theme.systemID { Theme.apply() }
        }
        let playback=menu(L("播放")); item(playback,L("播放 / 暂停（空格）"),#selector(EditorController.togglePlay),"",editor)
        let windowMenu=menu(L("窗口")); item(windowMenu,L("最小化"),#selector(NSWindow.miniaturize(_:)),"m",nil); NSApp.windowsMenu=windowMenu
        NSApp.mainMenu=main; NSApp.activate(ignoringOtherApps:true)
        if AgentBridge.isEnabled { do { try editor.startAgentBridge() } catch { editor.statusLabel.stringValue=error.localizedDescription } }
        if let url=pendingURL { DispatchQueue.main.async { self.editor.openProject(url) }; pendingURL=nil }
        // After the first screen is up, so a slow connection never delays launching.
        DispatchQueue.main.asyncAfter(deadline:.now()+2) { self.updater.checkAutomatically() }
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        if let window,window.isVisible,NSApp.mainMenu != nil { updater.checkAutomatically() }
    }
    @objc func changeColorTheme(_ sender: NSMenuItem) {
        guard let id=sender.representedObject as? String else { return }
        Theme.select(id)
        for item in sender.menu?.items ?? [] { item.state=(item.representedObject as? String) == id ? .on : .off }
    }
    @objc func changeInterfaceLanguage(_ sender: NSMenuItem) {
        guard let code=sender.representedObject as? String else { return }
        guard let language=InterfaceLanguage(rawValue:code) else { return }
        editor.switchInterfaceLanguage(language)
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url=urls.first else { return }; if window != nil { editor.openProject(url) } else { pendingURL=url }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        NSApp.terminate(sender)
        return false
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if editor.previewStage.isInFullScreenMode { editor.toggleFullScreenPreview() }
        if editor.busy {
            let alert=NSAlert(); alert.messageText=L("任务正在进行"); alert.informativeText=L("退出会取消当前任务，已完成字幕仍会保存。"); alert.addButton(withTitle:L("取消任务并退出")); alert.addButton(withTitle:L("继续工作"))
            if alert.runModal() != .alertFirstButtonReturn { return .terminateCancel }
        }
        guard editor.confirmSaveBeforeClosing(),updater.installPending() else { return .terminateCancel }
        editor.generation?.cancel(); editor.exporter?.cancel(); editor.splitExporter?.cancel(); editor.stopAgentBridge()
        editor.autosave?.cancel()
        editor.persistNow(); return .terminateNow
    }
}

// CLI smoke-test hooks exercise the same renderer, exporter and generation pipeline as the app.
if CommandLine.arguments.count == 2,CommandLine.arguments[1] == "--mcp" {
    MCPStdioServer.run()
} else if CommandLine.arguments.count >= 2,CommandLine.arguments[1] == "--smoke-update" {
    do { try runUpdateSmoke(feed:CommandLine.arguments.count > 2 ? URL(fileURLWithPath:CommandLine.arguments[2]) : nil); exit(0) } catch { fputs("\(error.localizedDescription)\n",stderr); exit(1) }
} else if CommandLine.arguments.contains("--check-ai-tools") {
    _=NSApplication.shared
    let rest=Array(CommandLine.arguments.drop { $0 != "--check-ai-tools" }.dropFirst())
    do { try runAIToolChecks(video:rest.first.map { URL(fileURLWithPath:$0) },music:rest.dropFirst().first.map { URL(fileURLWithPath:$0) },footage:rest.dropFirst(2).first.map { URL(fileURLWithPath:$0) }); exit(0) } catch { fputs("\(error)\n",stderr); exit(1) }
} else if CommandLine.arguments.contains("--check-local-library") {
    _=NSApplication.shared
    do { try runLocalLibraryChecks(); exit(0) } catch { fputs("\(error)\n",stderr); exit(1) }
} else if CommandLine.arguments.contains("--check-srt-output") {
    do { try runSubtitleFileOutputChecks(); exit(0) } catch { fputs("\(error)\n",stderr); exit(1) }
} else if CommandLine.arguments.contains("--check-timeline-file-drop") {
    _=NSApplication.shared
    do { try runTimelineFileDropChecks(); exit(0) } catch { fputs("\(error)\n",stderr); exit(1) }
} else if CommandLine.arguments.contains("--check-multilingual") {
    _=NSApplication.shared
    do { try runMultilingualChecks(); exit(0) } catch { fputs("\(error)\n",stderr); exit(1) }
} else if CommandLine.arguments.count >= 3,CommandLine.arguments[1] == "--check-audio-lyrics" {
    _=NSApplication.shared
    do { try runAudioLyricsChecks(audio:URL(fileURLWithPath:CommandLine.arguments[2])); exit(0) } catch { fputs("\(error)\n",stderr); exit(1) }
} else if CommandLine.arguments.contains("--check-codex-path") {
    do { try runCodexPathChecks(); exit(0) } catch { fputs("\(error)\n",stderr); exit(1) }
} else if CommandLine.arguments.contains("--check-close") {
    _=NSApplication.shared
    do { try runCloseChecks(); exit(0) } catch { fputs("\(error)\n",stderr); exit(1) }
} else if CommandLine.arguments.count >= 4,CommandLine.arguments[1] == "--smoke-ocr" {
    // --smoke-ocr video|project.frzh out.srt [bottom20|bottom30|bottom40|top20|x,y,w,h] [fr|en|zh]: on-screen subtitles by Apple Vision, no translation.
    _=NSApplication.shared
    do {
        let input=URL(fileURLWithPath:CommandLine.arguments[2]), output=URL(fileURLWithPath:CommandLine.arguments[3])
        var p: Project
        if input.pathExtension.lowercased() == "frzh" { p=try Project.read(input) }
        else { let asset=AVURLAsset(url:input); p=Project(); p.videoPath=input.path; p.duration=Int64(CMTimeGetSeconds(asset.duration)*1000) }
        let region=CommandLine.arguments.count > 4 ? try PictureRegion.parse(CommandLine.arguments[4]) : .default
        let language=CommandLine.arguments.count > 5 ? Language(rawValue:CommandLine.arguments[5]) ?? .fr : .fr
        let started=Date()
        let scan=try ScreenOCR.recognise(project:p,language:language,region:region,isCancelled:{ false },status:{ print($0) })
        try SRT.encode(scan.cues).write(to:output,atomically:true,encoding:.utf8)
        for cue in scan.cues { print("CUE \(cue.start)-\(cue.end) \(cue.text)") }
        print(String(format:"OCR_OK %d cues · text top %@ · translation y %@ · %.1f s",scan.cues.count,scan.textTop.map { String(format:"%.3f",$0) } ?? "-",scan.textTop.map { String(format:"%.3f",ScreenSubtitles.translationY(textTop:$0)) } ?? "-",Date().timeIntervalSince(started)))
        exit(0)
    } catch { fputs("\(error.localizedDescription)\n",stderr); exit(1) }
} else if CommandLine.arguments.contains("--check-startup") {
    _=NSApplication.shared
    let editor=EditorController()
    _=editor.view
    RunLoop.current.run(until:Date().addingTimeInterval(0.2))
    guard editor.project == Project(), editor.projectURL == nil,
          editor.retryDirectory == nil, editor.player.currentItem == nil,
          editor.openProjectButton.isEnabled, !editor.saveButton.isEnabled, !editor.fullScreenButton.isEnabled,
          editor.timeline.subtitleRowCount == 0, editor.selected == nil else {
        fputs("Startup did not create an empty project\n",stderr); exit(1)
    }
    editor.project.videoPath="/tmp/example.mov"; editor.refresh()
    guard editor.saveButton.isEnabled else { fputs("Save disabled with project content\n",stderr); exit(1) }
    let fullScreen=editor.fullScreenButton
    editor.propertyPanelWidth=editor.view.bounds.width
    editor.timelinePanelHeight=260.5
    editor.layoutEditor()
    guard fullScreen.isEnabled,fullScreen.image != nil,fullScreen.imagePosition == .imageOnly,
          fullScreen.toolTip == L("全屏预览") else {
        fputs("Invalid full-screen icon or tooltip: \(String(describing:fullScreen.toolTip))\n",stderr); exit(1)
    }
    guard let erase=editor.center.subviews.first(where:{$0.identifier?.rawValue == "regionErase"}),
          let cover=editor.coverButton,cover.frame.maxX<erase.frame.minX,erase.frame.maxX<fullScreen.frame.minX,
          editor.center.bounds.contains(fullScreen.frame),!editor.timeLabel.frame.intersects(cover.frame) else {
        fputs("Overlapping preview controls in \(editor.center.bounds)\n",stderr); exit(1)
    }
    guard editor.preview.frame == editor.overlay.frame,editor.overlay.frame == editor.previewStage.bounds else {
        fputs("Preview \(editor.preview.frame) and overlay \(editor.overlay.frame) must fill \(editor.previewStage.bounds)\n",stderr); exit(1)
    }
    editor.project=Project(); editor.refresh()
    guard !editor.saveButton.isEnabled,!fullScreen.isEnabled else { fputs("Save or preview enabled after clearing project\n",stderr); exit(1) }
    print("STARTUP_OK blank project, no media, no retry, hidden subtitle rows, Open and Save states")
    exit(0)
} else if CommandLine.arguments.count >= 3,CommandLine.arguments[1] == "--check-music" {
    do { try runMusicChecks(directory:URL(fileURLWithPath:CommandLine.arguments[2])); exit(0) } catch { print(error); exit(1) }
} else if CommandLine.arguments.contains("--check-region-color") {
    do { try runRegionColorChecks(); exit(0) } catch { print(error); exit(1) }
} else if CommandLine.arguments.contains("--check-subtitle-effects") {
    let rest=Array(CommandLine.arguments.drop { $0 != "--check-subtitle-effects" }.dropFirst())
    do { try runSubtitleEffectChecks(sheet:rest.first); exit(0) } catch { print(error); exit(1) }
} else if CommandLine.arguments.contains("--check-subtitle-alignment") {
    do { try runSubtitleAlignmentChecks(); exit(0) } catch { print(error); exit(1) }
} else if CommandLine.arguments.count >= 4,CommandLine.arguments[1] == "--smoke-erase" {
    _=NSApplication.shared
    do { try runRegionEraseChecks(source:URL(fileURLWithPath:CommandLine.arguments[2]),destination:URL(fileURLWithPath:CommandLine.arguments[3])) } catch { fputs("\(error)\n",stderr); exit(1) }
 } else if CommandLine.arguments.count >= 10,CommandLine.arguments[1] == "--preview-erase" {
    // --preview-erase video out.png x y w h seconds smart|patch|solid: renders one frame with an erase box (normalized, Y up).
    let n=CommandLine.arguments[4...8].compactMap { Double($0) }
    guard n.count == 5,let fill=EraseFill(rawValue:CommandLine.arguments[9]) else { fputs("bad arguments\n",stderr); exit(1) }
    do {
        var p=try Project().replacingClips([VideoClip(path:CommandLine.arguments[2],duration:try MediaProbe(CommandLine.arguments[2]).duration)])
        var clips=p.clips
        clips[0].eraseRegions=[VideoEraseRegion(x:n[0],y:n[1],width:n[2],height:n[3],sourceStart:0,sourceEnd:clips[0].duration,color:fill == .solid ? RGBA(0.25,0.25,0.3,1) : nil,fill:fill)]
        p=try p.replacingClips(clips)
        let edited=try EditedAsset(project:p,color:.sdr,subtitles:false)
        let generator=AVAssetImageGenerator(asset:edited.asset); generator.videoComposition=edited.video
        generator.requestedTimeToleranceBefore = .zero; generator.requestedTimeToleranceAfter = .zero
        let image=try generator.copyCGImage(at:CMTime(seconds:n[4],preferredTimescale:600),actualTime:nil)
        try NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[3]))
        print("ERASE_PREVIEW_OK \(CommandLine.arguments[3])"); exit(0)
    } catch { fputs("\(error)\n",stderr); exit(1) }
 } else if CommandLine.arguments.count >= 3,CommandLine.arguments[1] == "--detect-borders" {
    // Prints the letterbox crop the split screen would apply, as top/bottom/left/right percentages.
    for path in CommandLine.arguments.dropFirst(2) {
        let crop=BlackBorderDetector.detect(path:path) ?? VideoCrop()
        print(String(format:"%@ top %.1f%% bottom %.1f%% left %.1f%% right %.1f%%",path,crop.top*100,crop.bottom*100,crop.left*100,crop.right*100))
    }
    exit(0)
 } else if CommandLine.arguments.count >= 4,CommandLine.arguments[1] == "--smoke-split" {
    // --smoke-split out.mp4 video1 [video2 …]: one-column split screen with the default Auto canvas and letterbox detection, exported.
    _=NSApplication.shared
    do {
        let editor=EditorController(); _=editor.view
        guard editor.addSplitScreen(CommandLine.arguments.dropFirst(3).map { URL(fileURLWithPath:$0) },layout:.column,canvas:.fitVideos) else { throw SubtitleError.invalid("Split screen failed") }
        for clip in editor.project.allClips { print(URL(fileURLWithPath:clip.path).lastPathComponent,String(describing:clip.crop)) }
        try VideoExporter().run(project:editor.project,destination:URL(fileURLWithPath:CommandLine.arguments[2])) { _ in }
        print("SPLIT_EXPORT_OK \(CommandLine.arguments[2])"); exit(0)
    } catch { fputs("\(error)\n",stderr); exit(1) }
 } else if CommandLine.arguments.count >= 3,CommandLine.arguments[1] == "--smoke-multitrack" {
    _=NSApplication.shared
    do { try runSplitScreenChecks(directory:URL(fileURLWithPath:CommandLine.arguments[2])); try runMultiTrackChecks(directory:URL(fileURLWithPath:CommandLine.arguments[2])) } catch { fputs("\(error)\n",stderr); exit(1) }
} else if CommandLine.arguments.count >= 3,CommandLine.arguments[1] == "--smoke-editing" {
    _=NSApplication.shared
    do { try runEditingChecks(directory:URL(fileURLWithPath:CommandLine.arguments[2])) } catch { fputs("\(error)\n",stderr); exit(1) }
} else if CommandLine.arguments.count >= 4,CommandLine.arguments[1] == "--smoke-services" {
    _=NSApplication.shared
    do { try runServiceChecks(video:URL(fileURLWithPath:CommandLine.arguments[2]),directory:URL(fileURLWithPath:CommandLine.arguments[3])) } catch { fputs("\(error)\n",stderr); exit(1) }
} else if CommandLine.arguments.count >= 4,["--smoke-export","--smoke-export-hidden"].contains(CommandLine.arguments[1]) {
    let source=URL(fileURLWithPath:CommandLine.arguments[2]),destination=URL(fileURLWithPath:CommandLine.arguments[3])
    let asset=AVURLAsset(url:source); var p=Project(); p.videoPath=source.path; p.duration=Int64(CMTimeGetSeconds(asset.duration)*1000)
    // The later cue exercises bold/italic and an effect through the export compositor.
    var effectStyle=SubtitleStyle.standard(.zh); effectStyle.bold=true; effectStyle.italic=true; effectStyle.effect = .neon; effectStyle.background = .clear; effectStyle.color = .white
    p.cues=[Cue(language:.fr,start:0,end:min(1500,p.duration),text:"Bonjour ! Une nouvelle histoire."),Cue(language:.zh,start:0,end:min(1500,p.duration),text:L("你好 一段新的故事")),Cue(language:.zh,start:min(1500,p.duration),end:p.duration,text:L("让每一句话 都被看见"),style:effectStyle)].filter{$0.end>$0.start}
    if CommandLine.arguments.count >= 5 { p.playbackRate=Double(CommandLine.arguments[4]) }
    if CommandLine.arguments[1] == "--smoke-export-hidden" { p.hideVideoTrack=true; p.cues=[] }
    let app=NSApplication.shared; _=app
    do { try VideoExporter().run(project:p,destination:destination) { _ in }; print("EXPORT_OK \(destination.path)") } catch { fputs("\(error)\n",stderr); exit(1) }
} else if CommandLine.arguments.count >= 4,CommandLine.arguments[1] == "--smoke-split-export" {
    // --smoke-split-export video out_dir: tests split lines (add/move/delete/batch + undo/redo), export options, and batch MP4+SRT export.
    _=NSApplication.shared
    do {
        let source=URL(fileURLWithPath:CommandLine.arguments[2]), outDir=URL(fileURLWithPath:CommandLine.arguments[3])
        try FileManager.default.createDirectory(at:outDir,withIntermediateDirectories:true)
        var p=try Project().replacingClips([VideoClip(path:source.path,duration:try MediaProbe(source.path).duration)])
        p.cues=[
            Cue(language:.fr,start:0,end:1500,text:"Bonjour"),
            Cue(language:.fr,start:1500,end:min(3000,p.duration),text:"Au revoir"),
            Cue(language:.zh,start:0,end:1500,text:"你好"),
            Cue(language:.zh,start:1500,end:min(3000,p.duration),text:"再见")
        ].filter { $0.end > $0.start }
        let editor=EditorController(); _=editor.view; editor.commit(p)
        func step() { RunLoop.main.run(until:Date().addingTimeInterval(0.05)) }
        step()
        // Add, move, nudge, delete, undo, redo split lines (each action in its own undo group).
        editor.seek(1000); editor.addSplitMarkAtPlayhead(); step()
        guard editor.project.splitPoints == [1000] else { throw SubtitleError.invalid("Add split mark failed") }
        editor.seek(2000); editor.addSplitMarkAtPlayhead(); step()
        guard editor.project.splitPoints == [1000,2000] else { throw SubtitleError.invalid("Second split mark failed") }
        editor.moveSplitMark(from:1000,to:1100); step()
        guard editor.project.splitPoints == [1100,2000] else { throw SubtitleError.invalid("Move split mark failed") }
        editor.undoAction(); step()
        guard editor.project.splitPoints == [1000,2000] else { throw SubtitleError.invalid("Undo move split mark failed") }
        editor.redoAction(); step()
        guard editor.project.splitPoints == [1100,2000] else { throw SubtitleError.invalid("Redo move split mark failed") }
        // Nudge split line right twice while holding arrow key -> commits as ONE undo step on key up.
        editor.selectSplitMark(1100)
        editor.nudgeSplitMark(.right,coarse:false)
        editor.nudgeSplitMark(.right,coarse:false)
        editor.finishSplitMarkNudge(); step()
        guard editor.project.splitPoints == [1300,2000] else { throw SubtitleError.invalid("Nudge split mark failed: \(editor.project.splitPoints)") }
        editor.undoAction(); step()
        guard editor.project.splitPoints == [1100,2000] else { throw SubtitleError.invalid("Undo nudge split mark failed: \(editor.project.splitPoints)") }
        editor.selectSplitMark(1100); editor.deleteSelectedSplitMark(); step()
        guard editor.project.splitPoints == [2000] else { throw SubtitleError.invalid("Delete split mark failed") }
        editor.undoAction(); step()
        guard editor.project.splitPoints == [1100,2000] else { throw SubtitleError.invalid("Undo delete split mark failed") }
        // Export options alert offers split export toggle when marks exist, while keeping 3 buttons.
        let (alert,_,_,_)=try editor.exportOptionsAlert()
        guard alert.buttons.count == 3,
              let splitToggle=alert.accessoryView?.subviews.first(where:{ $0.identifier?.rawValue == "exportSplitByMarks" }) as? NSButton,
              splitToggle.state == .on else { throw SubtitleError.invalid("Split export toggle missing or unchecked") }
        // Batch export all 3 segments + SRT files (re-encode mode with visible subtitles).
        let segs=editor.project.splitSegments
        let destinations=SplitExportNaming.outputURLs(prefix:"clip",segments:segs,total:segs.count,in:outDir)
        var progressSteps=0
        let result=try SplitVideoExporter().run(project:editor.project,segments:segs,destinations:destinations,mode:.reencode(.sdr),subtitleFiles:true) { _,_,_ in progressSteps += 1 }
        guard result.videos.count == 3, progressSteps > 0 else { throw SubtitleError.invalid("Unexpected split export count: \(result.videos.count)") }
        let expectedDurations=[1.1,0.9,Double(editor.project.duration-2000)/1000]
        for (url,expected) in zip(result.videos,expectedDurations) {
            let asset=AVURLAsset(url:url)
            let secs=CMTimeGetSeconds(asset.duration)
            guard abs(secs-expected) < 0.12, !asset.tracks(withMediaType:.video).isEmpty else {
                throw SubtitleError.invalid("Bad exported segment \(url.lastPathComponent): \(secs)s vs \(expected)s")
            }
        }
        guard result.subtitles.count == 6 else { throw SubtitleError.invalid("Expected 6 SRT files, got \(result.subtitles.count)") }
        let part2FR=try SRT.parse(String(contentsOf:outDir.appendingPathComponent("clip-02.fr.srt"),encoding:.utf8),language:.fr)
        guard part2FR.map(\.text) == ["Bonjour","Au revoir"], part2FR[0].start == 0, part2FR[0].end == 400, part2FR[1].start == 400 else {
            throw SubtitleError.invalid("Unexpected segment 2 SRT timing: \(part2FR)")
        }
        // Fast lossless passthrough split (no visible subtitles): total size stays near the source, no 1.5x bloat.
        var plain=try Project().replacingClips([VideoClip(path:source.path,duration:try MediaProbe(source.path).duration)])
        plain=try plain.addingSplitMark(at:plain.duration/2)
        guard plain.canLosslessSplit else { throw SubtitleError.invalid("Plain video must support lossless split") }
        let losslessSegs=plain.splitSegments
        let losslessDir=outDir.appendingPathComponent("lossless")
        try FileManager.default.createDirectory(at:losslessDir,withIntermediateDirectories:true)
        let losslessURLs=SplitExportNaming.outputURLs(prefix:"fast",segments:losslessSegs,total:losslessSegs.count,in:losslessDir)
        let losslessResult=try SplitVideoExporter().run(project:plain,segments:losslessSegs,destinations:losslessURLs,mode:.lossless,subtitleFiles:false) { _,_,_ in }
        guard losslessResult.videos.count == 2 else { throw SubtitleError.invalid("Lossless split did not export 2 files") }
        let sourceSize=(try source.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0
        let totalLosslessSize=try losslessResult.videos.reduce(0) { $0 + ((try $1.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0) }
        guard sourceSize > 0, Double(totalLosslessSize) <= Double(sourceSize) * 1.25 else {
            throw SubtitleError.invalid("Lossless split bloated size: \(totalLosslessSize) vs source \(sourceSize)")
        }
        for url in losslessResult.videos {
            let asset=AVURLAsset(url:url)
            guard CMTimeGetSeconds(asset.duration) > 0.5, !asset.tracks(withMediaType:.video).isEmpty else {
                throw SubtitleError.invalid("Invalid lossless output: \(url.lastPathComponent)")
            }
        }
        print("SPLIT_EXPORT_SMOKE_OK \(result.videos.map(\.lastPathComponent)) \(result.subtitles.count) SRTs · lossless \(totalLosslessSize)B / src \(sourceSize)B")
        exit(0)
    } catch { fputs("\(error)\n",stderr); exit(1) }
} else if CommandLine.arguments.count >= 4,CommandLine.arguments[1] == "--smoke-export-srt" {
    // --smoke-export-srt video out.mp4: export option row, then video + one SRT per language read back.
    _=NSApplication.shared
    do {
        let source=URL(fileURLWithPath:CommandLine.arguments[2]),destination=URL(fileURLWithPath:CommandLine.arguments[3])
        var p=try Project().replacingClips([VideoClip(path:source.path,duration:try MediaProbe(source.path).duration)])
        p.playbackRate=2
        p.cues=[Cue(language:.fr,start:0,end:1000,text:"Bonjour"),Cue(language:.zh,start:0,end:1000,text:"你好"),Cue(language:.zh,start:1000,end:2000,text:"再见")]
        let editor=EditorController(); _=editor.view; editor.commit(p)
        let (alert,_,subtitles,_)=try editor.exportOptionsAlert()
        guard subtitles.isEnabled,subtitles.toolTip?.contains(".fr.srt") == true,alert.buttons.count == 3,alert.buttons[1].isEnabled,alert.buttons[2].keyEquivalent == "\u{1b}" else { throw SubtitleError.invalid("Subtitle row or subtitles-only button disabled") }
        alert.layout()
        if let view=alert.window.contentView,let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds) {
            view.cacheDisplay(in:view.bounds,to:bitmap)
            try? bitmap.representation(using:.png,properties:[:])?.write(to:destination.deletingPathExtension().appendingPathExtension("dialog-\(InterfaceLanguage.current.rawValue).png"))
        }
        let empty=EditorController(); _=empty.view; var q=p; q.cues=[]; empty.commit(q)
        let emptyAlert=try empty.exportOptionsAlert()
        guard !emptyAlert.2.isEnabled,!emptyAlert.0.buttons[1].isEnabled else { throw SubtitleError.invalid("Subtitle options enabled without subtitles") }
        try VideoExporter().run(project:editor.project,destination:destination) { _ in }
        let files=try EditorController.writeSubtitleFiles(project:editor.project,besides:destination)
        let stem=destination.deletingPathExtension().lastPathComponent
        guard files.map(\.lastPathComponent) == [stem+".fr.srt",stem+".zh.srt"] else { throw SubtitleError.invalid("Unexpected SRT names \(files)") }
        let zh=try SRT.parse(String(contentsOf:files[1],encoding:.utf8),language:.zh)
        guard zh.map(\.text) == ["你好","再见"],zh[1].start == 500,zh[1].end == 1000 else { throw SubtitleError.invalid("SRT content or speed timing wrong: \(zh)") }
        // Subtitles only: an existing set is kept and the next set is numbered.
        let again=try EditorController.writeSubtitleFiles(project:editor.project,besides:destination,keepExisting:true)
        guard again.map(\.lastPathComponent) == [stem+"-2.fr.srt",stem+"-2.zh.srt"],FileManager.default.fileExists(atPath:files[0].path) else { throw SubtitleError.invalid("Subtitles-only overwrote or misnamed: \(again)") }
        print("EXPORT_SRT_OK \((files+again).map(\.lastPathComponent))"); exit(0)
    } catch { fputs("\(error)\n",stderr); exit(1) }
} else if CommandLine.arguments.count >= 5,CommandLine.arguments[1] == "--export-cover-picture" {
    // --export-cover-picture video out.mp4 image: exports with the image replacing the whole picture; prints sizes.
    _=NSApplication.shared
    do {
        let source=URL(fileURLWithPath:CommandLine.arguments[2]),destination=URL(fileURLWithPath:CommandLine.arguments[3])
        var p=try Project().replacingClips([VideoClip(path:source.path,duration:try MediaProbe(source.path).duration)])
        p.cues=[Cue(language:.fr,start:1000,end:4000,text:"Paris s'éveille dans le noir"),Cue(language:.zh,start:1000,end:4000,text:"巴黎在黑暗中苏醒")]
        p.cover=VideoCover(imagePath:CommandLine.arguments[4],replacesPicture:true)
        let start=Date(); try VideoExporter().run(project:p,destination:destination) { _ in }
        let size=(try destination.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0
        print(String(format:"COVER_PICTURE_EXPORT_OK %@ %.1f MB in %.1f s",destination.path,Double(size)/1e6,Date().timeIntervalSince(start))); exit(0)
    } catch { fputs("\(error)\n",stderr); exit(1) }
} else if CommandLine.arguments.count >= 5,CommandLine.arguments[1] == "--replace-cover" {
    // --replace-cover in.mp4 out.mp4 image [--keep-video]: the image becomes the whole picture (audio copied
    // unchanged) and the cover; with --keep-video the video samples are copied unchanged too.
    do {
        var p=Project(); p.cover=VideoCover(imagePath:CommandLine.arguments[4])
        let source=URL(fileURLWithPath:CommandLine.arguments[2]),destination=URL(fileURLWithPath:CommandLine.arguments[3])
        let jpeg=try CoverArt.jpeg(project:p)!
        let start=Date()
        let skipped=try CoverArt.replaceCover(source:source,destination:destination,jpeg:jpeg,picture:CommandLine.arguments.contains("--keep-video") ? nil : try CoverArt.fullImage(path:CommandLine.arguments[4]))
        let elapsed=Date().timeIntervalSince(start)
        let out=AVURLAsset(url:destination),inDuration=CMTimeGetSeconds(AVURLAsset(url:source).duration),outDuration=CMTimeGetSeconds(out.duration)
        guard abs(inDuration-outDuration)<0.1,out.tracks(withMediaType:.video).count == 1 else { throw SubtitleError.invalid("Duration or video track changed: \(inDuration) → \(outDuration)") }
        let items=AVMetadataItem.metadataItems(from:AVURLAsset(url:destination).metadata,filteredByIdentifier:.iTunesMetadataCoverArt)
        guard items.first?.dataValue == jpeg else { throw SubtitleError.invalid("Cover missing in \(destination.path)") }
        let first=CoverArt.coverCopyURL(for:source)
        guard first.lastPathComponent == source.deletingPathExtension().lastPathComponent+"-cover.mp4" || first.lastPathComponent.hasSuffix(" 2.mp4") || first.lastPathComponent.contains("-cover ") else { throw SubtitleError.invalid("Unexpected cover copy name \(first.lastPathComponent)") }
        if FileManager.default.fileExists(atPath:first.path) { throw SubtitleError.invalid("Cover copy name would overwrite \(first.path)") }
        let size=(try destination.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0
        print(String(format:"REPLACE_COVER_OK %@ %.1f MB %.1f s skipped %@ next %@",destination.path,Double(size)/1e6,elapsed,skipped.map(\.rawValue).description,first.lastPathComponent)); exit(0)
    } catch { fputs("\(error)\n",stderr); exit(1) }
} else if CommandLine.arguments.count >= 4,CommandLine.arguments[1] == "--smoke-cover" {
    // --smoke-cover video out.mp4 [image]: exports with a mid-video frame (or the image) as cover and reads the covr atom back.
    _=NSApplication.shared
    do {
        let source=URL(fileURLWithPath:CommandLine.arguments[2]),destination=URL(fileURLWithPath:CommandLine.arguments[3])
        var p=try Project().replacingClips([VideoClip(path:source.path,duration:try MediaProbe(source.path).duration)])
        p.cues=[Cue(language:.fr,start:0,end:p.duration,text:"Couverture")]
        p.cover=CommandLine.arguments.count >= 5 ? VideoCover(imagePath:CommandLine.arguments[4]) : VideoCover(time:p.duration/2)
        let expected=try CoverArt.jpeg(project:p)!
        try VideoExporter().run(project:p,destination:destination) { _ in }
        let items=AVMetadataItem.metadataItems(from:AVURLAsset(url:destination).metadata,filteredByIdentifier:.iTunesMetadataCoverArt)
        guard let data=items.first?.dataValue,data == expected,NSImage(data:data) != nil else { throw SubtitleError.invalid("Cover art missing or different in \(destination.path)") }
        print("COVER_EXPORT_OK \(destination.path) \(data.count) bytes")
        // A project without cover writes no cover art.
        p.cover=nil; let plain=destination.deletingPathExtension().appendingPathExtension("plain.mp4")
        try VideoExporter().run(project:p,destination:plain) { _ in }
        guard AVMetadataItem.metadataItems(from:AVURLAsset(url:plain).metadata,filteredByIdentifier:.iTunesMetadataCoverArt).isEmpty else { throw SubtitleError.invalid("Unexpected cover art") }
        print("COVER_NONE_OK")
        // The preview shows the cover like a player poster: at the start, and where a cover was just chosen.
        let editor=EditorController(); _=editor.view
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1280,height:800),styleMask:[.titled],backing:.buffered,defer:false); window.contentViewController=editor
        func settle(_ seconds: Double=1.5) { RunLoop.main.run(until:Date().addingTimeInterval(seconds)) }
        p.cover=nil; editor.commit(p); settle()
        guard editor.coverPoster.isHidden else { throw SubtitleError.invalid("Poster shown without cover") }
        editor.seek(1500); editor.setCoverFromCurrentFrame(); settle()
        guard !editor.coverPoster.isHidden,editor.coverPoster.image != nil else { throw SubtitleError.invalid("New frame cover not shown in preview") }
        editor.seek(2500); guard editor.coverPoster.isHidden else { throw SubtitleError.invalid("Poster stays after moving the playhead") }
        editor.seek(0); guard !editor.coverPoster.isHidden else { throw SubtitleError.invalid("Poster missing at the start") }
        if CommandLine.arguments.count >= 5 {
            var q=editor.project; q.cover=VideoCover(imagePath:CommandLine.arguments[4]); editor.commit(q); settle()
            guard let image=editor.coverPoster.image,!editor.coverPoster.isHidden,image.size.height>image.size.width else { throw SubtitleError.invalid("Image cover not shown in preview") }
            // Replace the whole picture: the preview item, timeline tiles and export all show the image mid-video.
            editor.toggleCoverReplacesPicture(); settle()
            guard editor.project.cover?.replacementImagePath == CommandLine.arguments[4],editor.timeline.pictureOverride != nil,let item=editor.player.currentItem else { throw SubtitleError.invalid("Replace-picture switch not applied") }
            let previewFrames=AVAssetImageGenerator(asset:item.asset); previewFrames.videoComposition=item.videoComposition
            previewFrames.requestedTimeToleranceBefore = .zero; previewFrames.requestedTimeToleranceAfter = .zero
            func center(_ image: CGImage) -> (Int,Int,Int) {
                let rep=NSBitmapImageRep(cgImage:image),c=rep.colorAt(x:image.width/2,y:image.height/3)!.usingColorSpace(.sRGB)!
                return (Int(c.redComponent*255),Int(c.greenComponent*255),Int(c.blueComponent*255))
            }
            func isOrange(_ c: (Int,Int,Int)) -> Bool { c.0>200 && c.1>120 && c.1<200 && c.2<60 }
            let mid=try previewFrames.copyCGImage(at:CMTime(value:p.duration*3/4,timescale:1000),actualTime:nil)
            guard isOrange(center(mid)) else { throw SubtitleError.invalid("Preview frame mid-video is not the cover: \(center(mid))") }
            let replaced=destination.deletingPathExtension().appendingPathExtension("replaced.mp4")
            try VideoExporter().run(project:editor.project,destination:replaced) { _ in }
            let exported=AVAssetImageGenerator(asset:AVURLAsset(url:replaced)); exported.requestedTimeToleranceBefore = .zero; exported.requestedTimeToleranceAfter = .zero
            for ms in [Int64(100),p.duration/2,p.duration-200] {
                let frame=try exported.copyCGImage(at:CMTime(value:ms,timescale:1000),actualTime:nil)
                guard isOrange(center(frame)) else { throw SubtitleError.invalid("Exported frame at \(ms) ms is not the cover: \(center(frame))") }
            }
            guard AVURLAsset(url:replaced).tracks(withMediaType:.audio).count == 1 else { throw SubtitleError.invalid("Replaced export lost its audio") }
            print("COVER_REPLACE_OK \(replaced.path)")
            if let bitmap=editor.center.bitmapImageRepForCachingDisplay(in:editor.center.bounds) {
                editor.center.cacheDisplay(in:editor.center.bounds,to:bitmap)
                try? bitmap.representation(using:.png,properties:[:])?.write(to:destination.deletingPathExtension().appendingPathExtension("preview.png"))
            }
        }
        if editor.project.cover?.replacementImagePath != nil {
            editor.toggleCoverReplacesPicture(); settle()
            guard editor.project.cover?.replacementImagePath == nil,editor.timeline.pictureOverride == nil else { throw SubtitleError.invalid("Replace-picture switch not turned off") }
        }
        editor.togglePlay(); guard editor.coverPoster.isHidden else { throw SubtitleError.invalid("Poster shown while playing") }
        editor.togglePlay(); editor.clearCover(); settle(0.2)
        guard editor.coverPoster.isHidden else { throw SubtitleError.invalid("Poster stays after clearing") }
        print("COVER_PREVIEW_OK"); exit(0)
    } catch { fputs("\(error)\n",stderr); exit(1) }
} else if CommandLine.arguments.count >= 4,CommandLine.arguments[1] == "--smoke-generate" {
    let source=URL(fileURLWithPath:CommandLine.arguments[2]),directory=URL(fileURLWithPath:CommandLine.arguments[3])
    do {
        let duration=Int64(CMTimeGetSeconds(AVURLAsset(url:source).duration)*1000)
        let cues=try GenerationJob(directory:directory).run(video:source,duration:duration,status:{print($0)},partial:{print("PARTIAL \($0.count)")})
        print("GENERATION_OK \(cues.count)")
    } catch { fputs("\(error)\n",stderr); exit(1) }
} else {
    let app=NSApplication.shared; let delegate=AppDelegate(); app.delegate=delegate; app.setActivationPolicy(.regular); app.run()
}
