import AppKit
import AVKit
import UniformTypeIdentifiers
import SubtitleCore

final class EditorController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSTextViewDelegate, NSTextFieldDelegate {
    var project=Project()
    var projectURL: URL?
    var eraseClipID: UUID?
    var eraseSampleID: UUID?
    var eraseSampleColor: RGBA?
    var thumbnailJob: TimelineThumbnailJob?
    var thumbnailCache: [ClipMediaKey:[NSImage?]]=[:]
    var waveformCache: [ClipMediaKey:[Float]]=[:]
    var mediaGridSignature: MediaGridSignature?
    private let autosaveQueue=DispatchQueue(label:"studio.editor.autosave",qos:.utility)
    private var seekInProgress=false
    private var pendingSeekTime: CMTime?
    private var seekGeneration=0
    private var lastTimeLabelState: (current: Int64, duration: Int64)?
    private var lastPlayButtonState: (playing: Bool, language: InterfaceLanguage)?
    private var lastOverlayActiveIDs: [UUID]?
    private var lastOverlayTypewriterLengths: [Int]?
    private var lastOverlaySelected: UUID?
    private var lastOverlayDividers=true
    private var lastOverlayDividerState: [SplitDivider]=[]
    private var lastOverlayEraseMode=false
    private var lastOverlayGeneration = -1
    private var overlayEditGeneration = 0
    private var availableFontFamilies=Set<String>()
    private var fontFamilyCache: [String:String]=[:]
    var deleteButton: NSButton?
    var cutButtons: [NSButton]=[]
    var selectedMusic: UUID?
    var selectedClip: UUID?
    var selected: UUID?
    var selectedSplitMark: Int64?
    var splitMarkNudgeOriginal: (project: Project, mark: Int64)?
    var current: Int64=0
    /// Cover drawn over the preview like a player poster (see CoverArt.swift).
    let coverPoster=CoverPosterView()
    var coverPosterSource: Project?
    var coverPosterToken: UUID?
    /// Playhead time where a newly chosen cover is shown until the user plays or moves the playhead.
    var coverPinnedAt: Int64?
    let history=UndoManager()
    let player=AVPlayer()
    var observer: Any?
    private var playerRateObservation: NSKeyValueObservation?
    private var playbackEndObserver: NSObjectProtocol?
    private var deleteKeyMonitor: Any?
    private var playbackKeyMonitor: Any?
    private var nudgeKeyMonitor: Any?
    private var blankClickMonitor: Any?
    private var deselectedCueIDs: Set<UUID>?
    deinit {
        localLibraryJob?.cancel(); thumbnailJob?.cancel()
        if let observer { player.removeTimeObserver(observer) }
        playerRateObservation?.invalidate()
        if let playbackEndObserver { NotificationCenter.default.removeObserver(playbackEndObserver) }
        if let deleteKeyMonitor { NSEvent.removeMonitor(deleteKeyMonitor) }
        if let playbackKeyMonitor { NSEvent.removeMonitor(playbackKeyMonitor) }
        if let blankClickMonitor { NSEvent.removeMonitor(blankClickMonitor) }
        if let nudgeKeyMonitor { NSEvent.removeMonitor(nudgeKeyMonitor) }
    }
    var generation: GenerationJob?
    var retryDirectory: URL?
    var subtitleFileRetryDirectory: URL?
    var subtitleFileRetryProject: Project?
    var exporter: VideoExporter?
    var splitExporter: SplitVideoExporter?
    var busy=false
    var autosave: DispatchWorkItem?
    let root=LayoutView(), header=NSView(), left=NSView(), center=DropView(), right=NSView(), bottom=NSView()
    let preview=AVPlayerView(), overlay=PreviewOverlay(), table=SubtitleTableView(), tableScroll=AutoHidingScrollView()
    let previewStage=PreviewStage()
    lazy var fullScreenButton=ActionButton(L("全屏预览"),symbol:"arrow.up.left.and.arrow.down.right") { [weak self] in
        self?.toggleFullScreenPreview()
    }
    let panelDivider=PanelDivider(), leftDivider=PanelDivider(), rightDivider=PanelDivider()
    var mediaPanelWidth: CGFloat=CGFloat(max(250,UserDefaults.standard.double(forKey:"editor.mediaWidth")))
    var propertyPanelWidth: CGFloat=CGFloat(max(300,UserDefaults.standard.object(forKey:"editor.propertyWidth") == nil ? 300 : UserDefaults.standard.double(forKey:"editor.propertyWidth")))
    var timelinePanelHeight: CGFloat = {
        let saved=UserDefaults.standard.double(forKey:"editor.timelineHeight")
        return saved.isFinite && saved >= 140 ? CGFloat(saved) : 260
    }()
    /// Not shown: remembers the target text track, following the selected text clip.
    let textTrackChoice=NSPopUpButton()
    let timeline=TimelineView(), timelineScroll=TimelineScrollView()
    let fileLabel=label(L("尚未导入视频"),size:12,bold:true), statusLabel=label(L("准备就绪"),size:11,color:muted)
    let timeLabel=label("00:00:00 / 00:00:00",size:11,color:accent)
    let playbackSpeedChoice=NSPopUpButton()
    let playbackSpeeds: [Float]=[0.25,0.5,0.75,1,1.25,1.5,2]
    var playbackSpeed: Float { Float(project.speed) }
    let emptyPreview=EmptyPreviewView()
    let emptyInspector=PanelPlaceholder(symbol:"textformat",title:L("编辑文字、时间和样式"),detail:L("在时间轴或预览中选择字幕"))
    let progress=NSProgressIndicator(), scrub=NSSlider(), zoom=NSSlider()
    var openProjectButton: ActionButton!, saveButton: ActionButton!
    var importButton: ActionButton!, generateButton: ActionButton!, aiButton: ActionButton!, exportButton: ActionButton!, cancelButton: ActionButton!, playButton: ActionButton!
    let languageChoice=NSSegmentedControl(labels:[L("素材"),L("字幕"),L("本地素材库")],trackingMode:.selectOne,target:nil,action:nil)
    /// Panel visibility (media, timeline, inspector); not shown, driven by the panel buttons and the Appearance menu.
    let panelToggles=NSSegmentedControl(labels:[L("素材"), L("时间轴"), L("字幕属性")],trackingMode:.selectAny,target:nil,action:nil)
    let mediaTab=PanelTab(), inspectorTab=PanelTab()
    /// Constraints whose constant depends on the interface language: (constraint, Chinese, English).
    var languageWidths: [(NSLayoutConstraint,CGFloat,CGFloat)]=[]
    private let panelKeys=["editor.showMedia", "editor.showTimeline", "editor.showInspector"]
    let inspectorScroll=AutoHidingScrollView(), inspector=NSStackView()
    let alignmentChoice=NSSegmentedControl(labels:[L("左"), L("中"), L("右")],trackingMode:.selectOne,target:nil,action:nil)
    let textEditor=NSTextView(), fontChoice=NSPopUpButton(), startField=NSTextField(), endField=NSTextField(), sizeField=NSTextField(), widthField=NSTextField(), outlineField=NSTextField(), xField=NSTextField(), yField=NSTextField()
    let textColor=NSColorWell(), outlineColor=NSColorWell(), backgroundColor=NSColorWell(), backgroundEnabled=NSButton(checkboxWithTitle:L("显示背景"),target:nil,action:nil)
    let readabilityEnabled=NSButton(checkboxWithTitle:L("增强可读性（对比描边与阴影）"),target:nil,action:nil)
    /// Bold and italic toggles (segments 0 and 1).
    let styleTraits=NSSegmentedControl(images:[NSImage(systemSymbolName:"bold",accessibilityDescription:L("粗体"))!,NSImage(systemSymbolName:"italic",accessibilityDescription:L("斜体"))!],trackingMode:.selectAny,target:nil,action:nil)
    let effectChoice=EffectPopUpButton(), effectColor=NSColorWell()
    let effectColorLabel=label(L("花字颜色"),size:12,color:muted)
    let typewriterCursor=NSButton(checkboxWithTitle:L("显示光标"),target:nil,action:nil)
    let selectionLabel=label(L("选择字幕开始编辑"),size:13,bold:true)
    var inspectorUpdating=false
    var inspectorPositioned=false
    let mediaGrid=MediaGridView(), mediaSearch=NSSearchField()
    var mediaImportButton: NSButton!
    var splitScreenButton: NSButton!
    struct LibraryEntry {
        let title: String
        let detail: String
        let language: Language?
        let trackID: UUID?
        var musicID: UUID? = nil
        var clipID: UUID? = nil
        var isMedia: Bool { language == nil && trackID == nil }
        func contains(_ cue: Cue) -> Bool {
            !isMedia && (trackID != nil ? cue.trackID == trackID : cue.trackID == nil && cue.language == language)
        }
    }
    var localLibraryEntries: [LocalVideoEntry]=[]
    var localLibraryJob: LocalVideoScan?
    var localLibraryMessage=""
    var selectedLocalVideo: URL?
    var showsLocalLibrary: Bool { languageChoice.selectedSegment == 2 }
    var showsGrid: Bool { showsMedia || showsLocalLibrary }
    var showsMedia: Bool { languageChoice.selectedSegment == 0 }
    var libraryEntries: [LibraryEntry] {
        if showsMedia {
            return project.renderPlacements.enumerated().map { i,p in LibraryEntry(title:"\(i+1). \(URL(fileURLWithPath:p.clip.path).lastPathComponent)",detail:L("{0} · {1} 秒", [String(describing: SRT.timestamp(p.start).prefix(8)), String(describing: String(format:"%.2f",Double(p.clip.duration)/1000))]),language:nil,trackID:nil,clipID:p.clip.id) } + project.music.map { music in LibraryEntry(title:URL(fileURLWithPath:music.path).lastPathComponent,detail:L("音乐")+" · "+String(format:"%.2f s",Double(music.duration)/1000),language:nil,trackID:nil,musicID:music.id) }
        }
        var entries: [LibraryEntry] = !hasTimelineMedia ? [] : project.subtitleLanguages.map { language in
            LibraryEntry(title:language.title+" · "+L("字幕"),detail:L("{0} 条字幕", [String(describing: project.cues.filter{$0.trackID == nil && $0.language == language}.count)]),language:language,trackID:nil)
        }
        entries += project.tracks.map { track in
            LibraryEntry(title:track.name,detail:L("{0} 条文字", [String(describing: project.cues.filter{$0.trackID == track.id}.count)]),language:nil,trackID:track.id)
        }
        return entries
    }
    func syncLibrarySelection() {
        guard !showsGrid else { return }
        guard let cue=project.cues.first(where:{ $0.id == selected }) else {
            setTableSelection([]); return
        }
        let index: Int?
        if let trackID=cue.trackID {
            let base = hasTimelineMedia ? project.subtitleLanguages.count : 0
            index = project.tracks.firstIndex(where:{ $0.id == trackID }).map { base + $0 }
        } else if hasTimelineMedia {
            index = project.subtitleLanguages.firstIndex(of:cue.language)
        } else {
            index = nil
        }
        setTableSelection(index.map{IndexSet(integer:$0)} ?? [])
    }
    var syncingSelection=false
    var preferredLanguage: Language = .zh
    var styleDragOriginal: Project?
    /// The subtitle being moved with arrow keys (its undo step is committed on key up).
    var nudgingID: UUID?
    override var undoManager: UndoManager? { history }
    override func loadView() { view=root; root.frame=NSRect(x:0,y:0,width:1440,height:900); setup() }
    /// Layer colours are resolved once, so they are reassigned on every theme switch; drawn views
    /// use dynamic colours and only need a redraw.
    func applyThemeColors() {
        let palette=Theme.palette
        root.layer?.backgroundColor=palette.window.cgColor
        for pane in [left,center,right,bottom] {
            pane.layer?.backgroundColor=palette.panel.cgColor
            pane.layer?.borderWidth=1
            pane.layer?.borderColor=palette.text.withAlphaComponent(0.075).cgColor
        }
        header.layer?.backgroundColor=NSColor.clear.cgColor
        view.window?.backgroundColor=palette.window
        for control in [languageChoice,alignmentChoice,styleTraits] { control.selectedSegmentBezelColor=palette.accentFill }
    }
    @objc func themeChanged() {
        applyThemeColors()
        func redraw(_ v: NSView) { v.needsDisplay=true; v.subviews.forEach(redraw) }
        for window in NSApp.windows { if let content=window.contentView { redraw(content) } }
    }
    func setup() {
        root.wantsLayer=true
        for pane in [header,left,center,right,bottom] { pane.wantsLayer=true; pane.layer?.cornerRadius=11; pane.layer?.cornerCurve = .continuous; pane.layer?.masksToBounds=true; root.addSubview(pane) }
        applyThemeColors()
        NotificationCenter.default.addObserver(self,selector:#selector(themeChanged),name:Theme.changed,object:nil)
        importButton=ActionButton(L("导入视频"),symbol:"film",action:{[weak self] in self?.importVideo()})
        generateButton=ActionButton(L("生成字幕"),symbol:"captions.bubble",action:{[weak self] in self?.generate()})
        aiButton=ActionButton("AI",symbol:"sparkles",action:{[weak self] in self?.showAIEdit()})
        aiButton.toolTip=L("用一句话让 AI 剪辑（⌘K）"); aiButton.setAccessibilityLabel("AI")
        exportButton=ActionButton(L("导出"),symbol:"square.and.arrow.up",action:{[weak self] in self?.exportVideo()})
        let new=ActionButton(L("新建"),symbol:"doc.badge.plus",action:{[weak self] in self?.newProject()}); new.identifier=NSUserInterfaceItemIdentifier("newProject")
        openProjectButton=ActionButton(L("打开工程"),symbol:"folder",action:{[weak self] in self?.chooseProject()})
        openProjectButton.identifier=NSUserInterfaceItemIdentifier("openProject")
        saveButton=ActionButton(L("保存"),symbol:"square.and.arrow.down",action:{[weak self] in self?.saveProject()})
        saveButton.identifier=NSUserInterfaceItemIdentifier("save")
        let settings=ActionButton("",symbol:"gearshape",action:{[weak self] in self?.showSettings()}); settings.identifier=NSUserInterfaceItemIdentifier("settings")
        for button in [new,openProjectButton!,saveButton!,settings] { button.style(.plain,iconSize:16) }
        for button in [importButton!,generateButton!,aiButton!] { button.style(.secondary,iconSize:16) }
        settings.toolTip=L("设置…"); settings.setAccessibilityLabel(L("设置…"))
        exportButton.style(.prominent,iconSize:16)
        for v in [new,openProjectButton!,importButton!,generateButton!,aiButton!,saveButton!,settings,exportButton!] { header.addSubview(v) }
        for index in panelKeys.indices {
            panelToggles.setSelected(UserDefaults.standard.object(forKey:panelKeys[index]) as? Bool ?? true,forSegment:index)
        }
        addPanelButtons(to:left,segment:0); addPanelButtons(to:right,segment:2)
        mediaTab.title=L("素材"); mediaTab.onClick={[weak self] in self?.setAutoHide(0,false)}
        inspectorTab.title=L("字幕属性"); inspectorTab.onClick={[weak self] in self?.setAutoHide(2,false)}
        root.addSubview(mediaTab); root.addSubview(inspectorTab)
        func panelTitle(_ title:String, symbol:String, in pane:NSView) {
            let icon=NSImageView()
            icon.image=NSImage(systemSymbolName:symbol,accessibilityDescription:nil)
            icon.contentTintColor=accent
            icon.identifier=NSUserInterfaceItemIdentifier("panelIcon")
            let field=label(title,size:13,color:themeText,bold:true)
            field.identifier=NSUserInterfaceItemIdentifier("panelTitle")
            pane.addSubview(icon); pane.addSubview(field)
        }
        panelTitle(L("素材 / 字幕"),symbol:"square.grid.2x2",in:left)
        panelTitle(L("字幕属性"),symbol:"slider.horizontal.3",in:right)
        panelTitle(L("时间轴"),symbol:"rectangle.stack",in:bottom)
        right.addSubview(emptyInspector)
        left.addSubview(fileLabel)
        mediaImportButton=ActionButton("",symbol:"plus",action:{[weak self] in if let self { if self.showsLocalLibrary { self.chooseLocalLibraryDirectory() } else { self.appendVideos() } }})
        mediaImportButton.imagePosition = .imageOnly
        mediaImportButton.toolTip=L("导入")
        mediaImportButton.setAccessibilityLabel(L("导入"))
        splitScreenButton=ActionButton("",symbol:"rectangle.split.3x1",action:{[weak self] in self?.chooseSplitScreen()})
        splitScreenButton.imagePosition = .imageOnly; splitScreenButton.toolTip=L("分屏：同时添加 1–4 个视频"); splitScreenButton.setAccessibilityLabel(L("分屏"))
        left.addSubview(mediaImportButton); left.addSubview(splitScreenButton); left.addSubview(mediaSearch)
        mediaSearch.placeholderString=L("搜索文件名"); mediaSearch.target=self; mediaSearch.action=#selector(mediaSearchChanged(_:))
        mediaSearch.sendsSearchStringImmediately=true
        mediaGrid.canDrop={[weak self] urls in
            guard let self,self.showsMedia else { return false }
            return self.canImportMediaFiles(urls)
        }
        mediaGrid.dropFiles={[weak self] urls in self?.appendMedia(urls) ?? false }
        timeline.canDropFiles={[weak self] urls in self?.canImportMediaFiles(urls) ?? false }
        timeline.dropFiles={[weak self] urls,newTrackAt in self?.appendMedia(urls,newTrackAt:newTrackAt) ?? false }


        table.headerView=nil; table.backgroundColor = .clear; table.rowHeight=61; table.intercellSpacing=NSSize(width:0,height:3)
        let column=NSTableColumn(identifier:NSUserInterfaceItemIdentifier("subtitle")); column.width=240; table.addTableColumn(column); table.delegate=self; table.dataSource=self
        table.allowsMultipleSelection=false; table.selectionHighlightStyle = .regular; tableScroll.documentView=table; tableScroll.hasVerticalScroller=true; tableScroll.drawsBackground=false; left.addSubview(tableScroll)
        tableScroll.scrollerStyle = .overlay
        tableScroll.autohidesScrollers=true
        languageChoice.font = .systemFont(ofSize:11,weight:.medium)
        languageChoice.selectedSegment=0; languageChoice.setAccessibilityLabel(L("素材与字幕分类")); languageChoice.target=self; languageChoice.action=#selector(libraryChanged(_:)); left.addSubview(languageChoice)
        let add=ActionButton(L("添加"),symbol:"plus",action:{[weak self] in self?.addLibraryItem()}); add.identifier=NSUserInterfaceItemIdentifier("add"); left.addSubview(add)
        let delete=ActionButton(L("删除字幕"),symbol:"trash",action:{[weak self] in self?.deleteSubtitle()}); delete.identifier=NSUserInterfaceItemIdentifier("delete"); deleteButton=delete; left.addSubview(delete)
        center.drop={[weak self] in self?.loadVideo($0)}
        preview.player=player; preview.allowsVideoFrameAnalysis=false; preview.controlsStyle = .none; preview.videoGravity = .resizeAspect
        center.addSubview(previewStage)
        for layer in [preview,overlay,coverPoster] as [NSView] {
            layer.frame=previewStage.bounds; previewStage.addSubview(layer)
        }
        fullScreenButton.identifier=NSUserInterfaceItemIdentifier("fullScreenPreview")
        fullScreenButton.style(.plain,iconSize:15); center.addSubview(fullScreenButton)
        let eraseButton=ActionButton(L("区域去字"),symbol:"eraser",action:{[weak self] in self?.beginRegionErase()}); eraseButton.setButtonType(.pushOnPushOff); eraseButton.setAccessibilityLabel(L("区域去字")); eraseButton.identifier=NSUserInterfaceItemIdentifier("regionErase"); eraseButton.toolTip=L("框选原视频文字，松开鼠标后设置去字方式"); center.addSubview(eraseButton)
        let coverButton=ActionButton(L("封面"),symbol:"photo",action:{[weak self] in self?.showCoverMenu()}); coverButton.identifier=NSUserInterfaceItemIdentifier("cover"); coverButton.setAccessibilityLabel(L("MP4 封面")); center.addSubview(coverButton)
        overlay.onEraseStarted={[weak self] point in self?.sampleEraseColor(at:point) }
        // Open the erase dialog as soon as the box is drawn; wait for mouseUp to finish before running the modal.
        overlay.onEraseSelected={[weak self] in
            self?.statusLabel.stringValue=L("已框选区域 · 取消后可重新框选或按 Delete 再次打开，Esc 退出")
            DispatchQueue.main.async { guard let self,self.overlay.eraseMode,self.overlay.eraseRect != nil else { return }; self.applySelectedEraseRegion() }
        }
        overlay.onEraseCancelled={[weak self] in self?.cancelRegionErase(); self?.statusLabel.stringValue=L("已取消区域框选") }
        center.addSubview(emptyPreview)
        emptyPreview.choose.actionBlock=importButton.actionBlock
        timeLabel.font = .monospacedDigitSystemFont(ofSize:12,weight:.medium)
        playButton=ActionButton("",symbol:"play.fill",action:{[weak self] in self?.togglePlay()}); center.addSubview(playButton)
        playButton.style(.prominent); playButton.toolTip=L("播放 / 暂停（空格）")
        playButton.setAccessibilityLabel(L("播放 / 暂停（空格）"))
        eraseButton.style(.toggle); coverButton.style(.plain)
        playbackSpeedChoice.addItems(withTitles:playbackSpeeds.map{String(format:"%g×",$0)})
        playbackSpeedChoice.selectItem(at:3); playbackSpeedChoice.target=self; playbackSpeedChoice.action=#selector(playbackSpeedChanged(_:))
        playbackSpeedChoice.setAccessibilityLabel(L("播放速度")); playbackSpeedChoice.toolTip=L("工程播放与导出速度")
        center.addSubview(playbackSpeedChoice)
        scrub.minValue=0; scrub.maxValue=1; scrub.target=self; scrub.action=#selector(scrubChanged); scrub.isContinuous=true; center.addSubview(scrub); center.addSubview(timeLabel)
        table.target=self; table.doubleAction=#selector(libraryDoubleClicked)
        timeline.insertMediaClip={[weak self] id,index in
            guard let self,!self.busy,!self.project.isVideoLocked else { return false }
            self.pauseForEditing()
            do {
                let next=try self.project.insertingCopy(of:id,at:index)
                self.mediaSearch.stringValue=""
                self.commit(next,name:L("插入视频素材"))
                guard self.project == next else { return false }
                self.selectVideoClip(next.clips[index].id); return true
            } catch { self.showError(error); return false }
        }
        timeline.addVideoLayer={[weak self] id,time,trackID in
            guard let self,!self.busy else { return false }; self.pauseForEditing()
            do {
                let oldIDs=Set(self.project.layers.map(\.id))
                let next=try self.project.addingLayer(from:id,at:time,trackID:trackID)
                self.commit(next,name:L("新建视频轨道"))
                guard self.project == next,let layer=next.layers.first(where:{!oldIDs.contains($0.id)}) else { return false }
                self.selectVideoClip(layer.id); return true
            } catch { self.showError(error); return false }
        }
        timeline.transferVideoClip={[weak self] id,destination,time in
            guard let self,!self.busy else { return }; self.pauseForEditing()
            do {
                self.commit(try self.project.transferringClip(id,to:destination,at:time),name:L("移动视频片段"))
                self.selectedClip=id; self.timeline.selectedClip=id; self.refresh()
            } catch { self.showError(error); self.refresh() }
        }
        timeline.moveVideoLayer={[weak self] layer in self?.updateVideoLayer(layer) }
        timeline.toggleLayerTrackControl={[weak self] id,control in self?.toggleLayerTrackControl(id,control) }
        timeline.addCue={[weak self] language,id,time in self?.addCue(language:language,trackID:id,at:time) }
        timeline.toggleSubtitleTrackControl={[weak self] language,id,control in self?.toggleSubtitleTrackControl(language:language,trackID:id,control:control) }
        timeline.selectVideo={[weak self] id in self?.selectVideoClip(id) }
        timeline.editVideoTrack={[weak self] id,action in self?.editVideoTrack(id,action) }
        timeline.editVideoRange={[weak self] id,start,end in
            guard let self else { return }; var clips=self.project.clips
            guard let i=clips.firstIndex(where:{$0.id == id}) else { return }
            clips[i].sourceStart=start; clips[i].sourceEnd=end
            do { self.commit(try self.project.replacingClips(clips),name:L("拖动裁剪视频")); self.refresh() } catch { self.showError(error); self.refresh() }
        }
        timeline.editVideo={[weak self] in self?.editSelectedVideo() }
        timeline.requestMusicWaveform={[weak self] music in self?.loadMusicWaveform(music) }
        timeline.selectSplitMark={[weak self] mark in self?.selectSplitMark(mark) }
        timeline.moveSplitMark={[weak self] oldTime,newTime in self?.moveSplitMark(from:oldTime,to:newTime) }
        timeline.addSplitMark={[weak self] time in self?.addSplitMark(at:time) }
        timeline.removeSplitMark={[weak self] time in self?.removeSplitMark(at:time) }
        timeline.clearSplitMarks={[weak self] in self?.clearAllSplitMarks() }
        timeline.openTextSplitMarks={[weak self] in self?.showTextSplitMarks() }
        timeline.openBatchSplitMarks={[weak self] in self?.showBatchSplitMarks() }
        timeline.openSplitExport={[weak self] in self?.exportSplitVideos() }
        let clipEdit=ActionButton(L("剪辑 / 特效"),symbol:"scissors",action:{[weak self] in self?.editSelectedVideo()}); clipEdit.identifier=NSUserInterfaceItemIdentifier("clipEdit"); bottom.addSubview(clipEdit)
        let cutActions: [(String,String,()->Void)] = [
            ("splitVideo",L("在播放头分割选中素材（⌘B）"),{[weak self] in self?.splitSelectedVideo()}),
            ("trimVideoLeft",L("删除选中素材在播放头左侧的部分"),{[weak self] in self?.trimSelectedVideo(removeBefore:true)}),
            ("trimVideoRight",L("删除选中素材在播放头右侧的部分"),{[weak self] in self?.trimSelectedVideo(removeBefore:false)})
        ]
        cutButtons=[]
        for (index,item) in cutActions.enumerated() {
            let button=ActionButton("",action:item.2)
            button.identifier=NSUserInterfaceItemIdentifier(item.0); button.toolTip=item.1; button.setAccessibilityLabel(item.1)
            button.image=timelineCutIcon(index); button.imagePosition = .imageOnly
            bottom.addSubview(button); cutButtons.append(button)
        }
        let endTogether=ActionButton("",symbol:"arrow.forward.to.line",action:{[weak self] in self?.endSplitTogether()})
        endTogether.identifier=NSUserInterfaceItemIdentifier("endTogether"); endTogether.imagePosition = .imageOnly
        endTogether.toolTip=L("让分屏视频同时结束（按最短的视频裁剪）"); endTogether.setAccessibilityLabel(L("同时结束"))
        bottom.addSubview(endTogether)
        let addSplitMarkButton=ActionButton("",action:{[weak self] in self?.addSplitMarkAtPlayhead()})
        addSplitMarkButton.identifier=NSUserInterfaceItemIdentifier("addSplitMark")
        addSplitMarkButton.image=timelineSplitMarkIcon(); addSplitMarkButton.imagePosition = .imageOnly
        addSplitMarkButton.toolTip=L("在播放头添加分割线（⇧⌘B）· 拖动标尺上的橙色标记可调整位置")
        addSplitMarkButton.setAccessibilityLabel(L("添加分割线"))
        bottom.addSubview(addSplitMarkButton)
        let textSplitMarksButton=ActionButton("",action:{[weak self] in self?.showTextSplitMarks()})
        textSplitMarksButton.identifier=NSUserInterfaceItemIdentifier("textSplitMarks")
        textSplitMarksButton.image=timelineTextSplitIcon(); textSplitMarksButton.imagePosition = .imageOnly
        textSplitMarksButton.toolTip=L("输入多行切点（如 00:04:40）或批量添加分割线")
        textSplitMarksButton.setAccessibilityLabel(L("输入多行切点"))
        bottom.addSubview(textSplitMarksButton)
        let splitExportButton=ActionButton("",action:{[weak self] in self?.exportSplitVideos()})
        splitExportButton.identifier=NSUserInterfaceItemIdentifier("splitExport")
        splitExportButton.image=timelineSplitExportIcon(); splitExportButton.imagePosition = .imageOnly
        splitExportButton.toolTip=L("分段导出（⇧⌘E）· 添加分割线后可一次导出多个视频")
        splitExportButton.setAccessibilityLabel(L("分段导出"))
        bottom.addSubview(splitExportButton)
        table.onDeselect={[weak self] in self?.clearSelection() }
        overlay.onDeselect={[weak self] in self?.clearSelection() }
        timeline.onDeselect={[weak self] in self?.clearSelection() }
        overlay.onSelect={[weak self] in self?.pauseForEditing(); self?.select($0,seek:false)}
        overlay.onGestureBegan={[weak self] in self?.styleDragOriginal=self?.project }
        overlay.onStyleChange={[weak self] id,style,finished in self?.previewTrackStyle(id:id,style:style,finished:finished) }
        overlay.onDividerMoved={[weak self] divider,position in
            guard let self,!self.busy else { return }; self.pauseForEditing()
            do { self.commit(try self.project.movingSplitDivider(divider,to:position),name:L("调整分屏比例")) } catch { self.showError(error) }
        }
        overlay.onGestureCancelled={[weak self] in
            guard let self,let original=self.styleDragOriginal else { return }
            self.styleDragOriginal=nil; self.project=original; self.refresh(); self.refreshInspector()
        }
        setupInspector()
        let newText=ActionButton(L("添加文字"),symbol:"text.badge.plus",action:{[weak self] in self?.addTrackText()}); newText.identifier=NSUserInterfaceItemIdentifier("newText"); bottom.addSubview(newText)
        let deleteTrack=ActionButton(L("删除轨道"),symbol:"trash",action:{[weak self] in self?.deleteSelectedTrack()}); deleteTrack.identifier=NSUserInterfaceItemIdentifier("deleteTrack"); deleteTrack.toolTip=L("删除选中片段所在轨道及其全部片段（⌘Z 可撤销）"); bottom.addSubview(deleteTrack)
        for button in (bottom.subviews+left.subviews+right.subviews).compactMap({$0 as? ActionButton}) {
            button.style(button === mediaImportButton || button === splitScreenButton ? .secondary : .plain,iconSize:button.superview === bottom ? 15 : 12)
        }
        timelineScroll.applyScrollers()
        for name in ["minus.magnifyingglass","plus.magnifyingglass"] {
            let icon=NSImageView()
            icon.image=NSImage(systemSymbolName:name,accessibilityDescription:nil)
            icon.contentTintColor=muted; icon.identifier=NSUserInterfaceItemIdentifier(name)
            bottom.addSubview(icon)
        }
        zoom.setAccessibilityLabel(L("时间轴缩放"))
        zoom.minValue=5; zoom.maxValue=150; zoom.doubleValue=65; zoom.target=self; zoom.action=#selector(zoomChanged); bottom.addSubview(zoom)
        setupMusicControls()
        timelineScroll.documentView=timeline; timelineScroll.drawsBackground=false; bottom.addSubview(timelineScroll)
        timeline.select={[weak self] in self?.pauseForEditing(); self?.select($0)}; timeline.seek={[weak self] in self?.seek($0)}
        timeline.edit={[weak self] id,start,end in self?.updateCue(id) { c,_ in c.start=start; c.end=end }; self?.refreshInspector() }
        root.addSubview(statusLabel); progress.style = .bar; progress.isIndeterminate=false; progress.minValue=0; progress.maxValue=1; root.addSubview(progress); progress.isHidden=true
        cancelButton=ActionButton(L("取消"),symbol:"xmark.circle",action:{[weak self] in self?.generation?.cancel(); self?.exporter?.cancel(); self?.splitExporter?.cancel(); self?.statusLabel.stringValue=L("正在取消…")}); cancelButton.style(.plain); root.addSubview(cancelButton); cancelButton.isHidden=true
        for (divider,title) in [(leftDivider,L("素材面板")),(rightDivider,L("字幕属性面板"))] {
            divider.isVertical=true; divider.toolTip=L("左右拖动调整{0}宽度；双击恢复默认", [String(describing: title)])
            divider.setAccessibilityLabel(L("调整{0}宽度", [String(describing: title)])); root.addSubview(divider)
        }
        leftDivider.onResize={[weak self] delta,finished in self?.resizeSidePanel(left:true,delta:delta,finished:finished) }
        rightDivider.onResize={[weak self] delta,finished in self?.resizeSidePanel(left:false,delta:delta,finished:finished) }
        leftDivider.onReset={[weak self] in self?.resetSidePanel(left:true) }
        rightDivider.onReset={[weak self] in self?.resetSidePanel(left:false) }
        root.addSubview(panelDivider)
        panelDivider.onResize={[weak self] delta,finished in
            guard let self else { return }
            self.timelinePanelHeight=max(140,min(self.root.bounds.height-350,self.bottom.frame.height+delta))
            self.root.needsLayout=true; self.root.layoutSubtreeIfNeeded()
            if finished { UserDefaults.standard.set(Double(self.timelinePanelHeight),forKey:"editor.timelineHeight") }
        }
        panelDivider.onReset={[weak self] in
            guard let self else { return }
            self.timelinePanelHeight=260; UserDefaults.standard.set(260,forKey:"editor.timelineHeight")
            self.root.needsLayout=true; self.root.layoutSubtreeIfNeeded()
        }
        root.onLayout={[weak self] in self?.layoutEditor()}
        observer=player.addPeriodicTimeObserver(forInterval:CMTime(value:1,timescale:30),queue:.main) {[weak self] time in
            guard let self else { return }; let seconds=CMTimeGetSeconds(time); guard seconds.isFinite else { return }
            let ms=Int64(seconds*1000)
            self.current=self.project.duration > 0 ? max(0,min(self.project.duration,ms)) : max(0,ms)
            self.refreshPlayback()
        }
        playerRateObservation=player.observe(\.rate,options:[.new]) { [weak self] _,_ in
            DispatchQueue.main.async { self?.refreshPlayback() }
        }
        playbackEndObserver=NotificationCenter.default.addObserver(forName:.AVPlayerItemDidPlayToEndTime,object:nil,queue:.main) { [weak self] notification in
            guard let self,let item=notification.object as? AVPlayerItem,item === self.player.currentItem else { return }
            if self.project.duration > 0 { self.current=self.project.duration }
            self.player.pause()
            self.refreshPlayback()
        }
        blankClickMonitor=NSEvent.addLocalMonitorForEvents(matching:.leftMouseDown) { [weak self] event in
            guard let self,let window=self.view.window,event.window === window,window.attachedSheet == nil,NSApp.modalWindow == nil else { return event }
            if self.overlay.eraseMode,self.overlay.videoRect.contains(self.overlay.convert(event.locationInWindow,from:nil)) { return event }
            var hit=self.root.hitTest(self.root.convert(event.locationInWindow,from:nil))
            while let v=hit {
                // These views handle their own selection or edit the current selection.
                if v is NSControl || v is NSTextView || v is NSScrollView || v === self.overlay || v === self.timeline || v === self.right || v === self.panelDivider || v === self.leftDivider || v === self.rightDivider { return event }
                hit=v.superview
            }
            self.clearSelection(); return event
        }
        deleteKeyMonitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            guard let self,let window=self.view.window,event.window === window,
                  window.isKeyWindow,window.attachedSheet == nil,NSApp.modalWindow == nil,
                  event.keyCode == 51 || event.keyCode == 117,
                  event.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty,
                  !(window.firstResponder is NSText),!self.busy,(self.selected != nil || self.selectedClip != nil || self.selectedMusic != nil || self.selectedSplitMark != nil || self.overlay.eraseRect != nil) else { return event }
            // Holding Delete must not remove successive playback-selected clips.
            if !event.isARepeat { self.pauseForEditing(); if self.overlay.eraseMode,self.overlay.eraseRect != nil { self.applySelectedEraseRegion() } else if self.selectedSplitMark != nil { self.deleteSelectedSplitMark() } else if self.selectedMusic != nil { self.deleteMusic() } else if self.selectedClip != nil { self.deleteSelectedVideo() } else { self.deleteSubtitle() } }
            return nil
        }
        playbackKeyMonitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            guard let self,let window=self.previewStage.window,event.window === window,
                  window.isKeyWindow,window.attachedSheet == nil,NSApp.modalWindow == nil,
                  event.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty,
                  !(window.firstResponder is NSText) else { return event }
            if event.keyCode == 53,self.previewStage.isInFullScreenMode {
                self.toggleFullScreenPreview(); return nil
            }
            guard event.keyCode == 49,self.hasTimelineMedia else { return event }
            // Consume repeats too: holding Space should toggle playback only once.
            if !event.isARepeat { self.togglePlay() }
            return nil
        }
        // Arrow keys move the selected subtitle or split mark; holding a key is one undo step, committed on key up.
        nudgeKeyMonitor=NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.keyUp]) { [weak self] event in
            guard let self,let window=self.view.window,event.window === window,window.isKeyWindow,window.attachedSheet == nil,NSApp.modalWindow == nil,
                  let direction=SubtitleNudge.direction(keyCode:event.keyCode) else { return event }
            if event.type == .keyUp {
                if self.nudgingID != nil { self.finishNudge() }
                if self.splitMarkNudgeOriginal != nil { self.finishSplitMarkNudge() }
                return event
            }
            guard event.modifierFlags.intersection([.command,.control,.option]).isEmpty,
                  !(window.firstResponder is NSText),!(window.firstResponder is NSTableView),
                  !self.busy,self.selectedClip == nil,self.selectedMusic == nil,!self.overlay.eraseMode else { return event }
            if self.selectedSplitMark != nil, direction == .left || direction == .right {
                self.nudgeSplitMark(direction,coarse:event.modifierFlags.contains(.shift))
                return nil
            }
            guard let id=self.selected else { return event }
            self.nudgeSubtitle(id,direction,coarse:event.modifierFlags.contains(.shift))
            return nil
        }
        NSColorPanel.shared.showsAlpha=true
        // Every launch starts with the fresh Project initialized by this controller.
        languageChoice.selectedSegment=0
        refresh(); refreshInspector(); reloadLocalLibrary()
    }
    @objc func panelsChanged(_ sender: NSSegmentedControl) {
        // Commit any field being edited before its panel is hidden.
        view.window?.makeFirstResponder(nil)
        for index in panelKeys.indices {
            UserDefaults.standard.set(sender.isSelected(forSegment:index),forKey:panelKeys[index])
        }
        // Closing a panel also ends auto-hide, so showing it again opens it in full.
        for (segment,key) in Self.autoHideKeys where !sender.isSelected(forSegment:segment) { UserDefaults.standard.set(false,forKey:key) }
        root.needsLayout=true
        root.layoutSubtreeIfNeeded()
    }
    func resizeSidePanel(left isLeft:Bool,delta:CGFloat,finished:Bool) {
        let remaining=center.frame.width-320
        if isLeft { mediaPanelWidth=max(250,min(left.frame.width+delta,left.frame.width+remaining)) }
        else { propertyPanelWidth=max(300,min(right.frame.width-delta,right.frame.width+remaining)) }
        root.needsLayout=true; root.layoutSubtreeIfNeeded()
        if finished { UserDefaults.standard.set(Double(isLeft ? mediaPanelWidth : propertyPanelWidth),forKey:isLeft ? "editor.mediaWidth" : "editor.propertyWidth") }
    }
    func resetSidePanel(left isLeft:Bool) {
        if isLeft { mediaPanelWidth=250 } else { propertyPanelWidth=300 }
        UserDefaults.standard.set(isLeft ? 250 : 300,forKey:isLeft ? "editor.mediaWidth" : "editor.propertyWidth")
        root.needsLayout=true; root.layoutSubtreeIfNeeded()
    }
    /// English titles are longer; the header row needs a slightly wider window.
    static var minimumWindowWidth: CGFloat { InterfaceLanguage.current == .en ? 1200 : 1160 }
    func layoutEditor() {
        let w=root.bounds.width,h=root.bounds.height,margin:CGFloat=10,headerH:CGFloat=52,statusH:CGFloat=30
        let bottomH=max(140,min(timelinePanelHeight,h-350))
        header.frame=NSRect(x:margin,y:h-headerH,width:w-20,height:headerH)
        let tools=header.subviews.compactMap { $0 as? ActionButton }
        let iconWidth:CGFloat=38, step:CGFloat=44
        for (index,button) in tools.enumerated() {
            let x=index < 3 ? CGFloat(index)*step : header.bounds.width-iconWidth-CGFloat(tools.count-1-index)*step
            button.frame=NSRect(x:x,y:9,width:iconWidth,height:34)
        }
        left.isHidden = !isPanelShown(0)
        right.isHidden = !isPanelShown(2)
        mediaTab.isHidden = !isAutoHidden(0); inspectorTab.isHidden = !isAutoHidden(2)
        bottom.isHidden = !panelToggles.isSelected(forSegment:1)
        panelDivider.isHidden=bottom.isHidden
        panelDivider.frame=NSRect(x:margin,y:statusH+bottomH,width:w-2*margin,height:10)
        let y=statusH+(bottom.isHidden ? 0 : bottomH+10), paneH=max(240,h-headerH-y)
        // An auto-hidden panel leaves a narrow tab at its window edge.
        let tabSpace=Self.panelTabWidth+8
        let leftTab:CGFloat=mediaTab.isHidden ? 0 : tabSpace, rightTab:CGFloat=inspectorTab.isHidden ? 0 : tabSpace
        let available=w-2*margin-320-(left.isHidden ? 0 : 8)-(right.isHidden ? 0 : 8)-leftTab-rightTab
        let rightW=max(300,min(propertyPanelWidth,available-(left.isHidden ? 0 : 250)))
        let leftW=max(250,min(mediaPanelWidth,available-(right.isHidden ? 0 : rightW)))
        leftDivider.isHidden=left.isHidden; rightDivider.isHidden=right.isHidden
        leftDivider.frame=NSRect(x:margin+leftW,y:y,width:8,height:paneH)
        rightDivider.frame=NSRect(x:w-margin-rightW-8,y:y,width:8,height:paneH)
        let leftSpace:CGFloat=left.isHidden ? leftTab : leftW+8
        let rightSpace:CGFloat=right.isHidden ? rightTab : rightW+8
        mediaTab.frame=NSRect(x:margin,y:y,width:Self.panelTabWidth,height:min(paneH,160)).offsetBy(dx:0,dy:max(0,paneH-160))
        inspectorTab.frame=NSRect(x:w-margin-Self.panelTabWidth,y:y,width:Self.panelTabWidth,height:min(paneH,160)).offsetBy(dx:0,dy:max(0,paneH-160))
        left.frame=NSRect(x:margin,y:y,width:leftW,height:paneH); right.frame=NSRect(x:w-margin-rightW,y:y,width:rightW,height:paneH)
        center.frame=NSRect(x:margin+leftSpace,y:y,width:w-2*margin-leftSpace-rightSpace,height:paneH)
        func layoutTitle(in pane:NSView,top:CGFloat) {
            pane.subviews.first{$0.identifier?.rawValue == "panelIcon"}?.frame=NSRect(x:15,y:top-31,width:17,height:17)
            pane.subviews.first{$0.identifier?.rawValue == "panelTitle"}?.frame=NSRect(x:39,y:top-34,width:pane === bottom ? 72 : pane.bounds.width-102,height:20)
        }
        layoutTitle(in:left,top:paneH); layoutTitle(in:right,top:paneH)
        layoutPanelButtons(in:left,top:paneH-33); layoutPanelButtons(in:right,top:paneH-33)
        fileLabel.frame=NSRect(x:16,y:paneH-71,width:leftW-32,height:21); fileLabel.lineBreakMode = .byTruncatingMiddle
        tableScroll.frame=NSRect(x:8,y:showsGrid ? 53 : 85,width:leftW-16,height:paneH-(showsGrid ? 135 : 167))
        mediaImportButton.frame=NSRect(x:12,y:paneH-72,width:30,height:26)
        splitScreenButton.frame=NSRect(x:46,y:paneH-72,width:30,height:26)
        mediaSearch.frame=NSRect(x:82,y:paneH-72,width:leftW-94,height:26)
        tableScroll.tile()
        if showsGrid { mediaGrid.arrange(width:tableScroll.contentSize.width,minimumHeight:tableScroll.contentSize.height) }
        table.tableColumns.first?.width=max(1,tableScroll.contentSize.width)
        languageChoice.frame=NSRect(x:12,y:15,width:leftW-24,height:26)
        left.subviews.first{$0.identifier?.rawValue == "add"}?.frame=NSRect(x:12,y:47,width:34,height:30)
        left.subviews.first{$0.identifier?.rawValue == "delete"}?.frame=NSRect(x:50,y:47,width:34,height:30)
        let cw=center.bounds.width
        emptyPreview.frame=NSRect(x:10,y:80,width:cw-20,height:max(100,paneH-90))
        let narrow=cw < 450
        if !previewStage.isInFullScreenMode {
            previewStage.frame=emptyPreview.frame
            playButton.frame=NSRect(x:14,y:12,width:34,height:32)
            timeLabel.frame=NSRect(x:narrow ? 14 : 138,y:narrow ? 44 : 17,width:178,height:19)
            fullScreenButton.frame=NSRect(x:cw-48,y:12,width:34,height:32)
            scrub.frame=NSRect(x:14,y:narrow ? 61 : 54,width:cw-28,height:16)
        }
        playbackSpeedChoice.frame=NSRect(x:56,y:14,width:74,height:26)
        center.subviews.first{$0.identifier?.rawValue == "regionErase"}?.frame=NSRect(x:cw-86,y:12,width:34,height:32)
        coverButton?.frame=NSRect(x:cw-124,y:12,width:34,height:32)
        emptyInspector.frame=NSRect(x:10,y:12,width:rightW-20,height:paneH-58)
        let wasAtTop=inspectorScroll.documentVisibleRect.maxY >= inspector.bounds.maxY-1
        inspectorScroll.frame=NSRect(x:14,y:16,width:max(0,rightW-28),height:max(0,paneH-60))
        inspectorScroll.tile()
        // Use the actual clip width: traditional scrollbars occupy layout space.
        inspector.frame.size.width=max(0,inspectorScroll.contentSize.width-8)
        inspector.layoutSubtreeIfNeeded()
        if !inspectorPositioned || wasAtTop { inspectorScroll.contentView.scroll(to:NSPoint(x:0,y:max(0,inspector.frame.height-inspectorScroll.contentSize.height))); inspectorPositioned=true }
        bottom.frame=NSRect(x:margin,y:statusH,width:w-20,height:bottomH)
        layoutTitle(in:bottom,top:bottomH)
        let timelineTools=["newText","deleteTrack","clipEdit","splitVideo","trimVideoLeft","trimVideoRight","endTogether","addSplitMark","textSplitMarks","splitExport"]
        for (index,name) in timelineTools.enumerated() {
            let x=116+CGFloat(index)*38+(index >= 2 ? 10 : 0)+(index >= 7 ? 10 : 0)
            bottom.subviews.first{$0.identifier?.rawValue == name}?.frame=NSRect(x:x,y:bottomH-37,width:34,height:30)
        }
        zoom.frame=NSRect(x:bottom.bounds.width-192,y:bottomH-34,width:150,height:24)
        bottom.subviews.first{$0.identifier?.rawValue == "minus.magnifyingglass"}?.frame=NSRect(x:zoom.frame.minX-24,y:bottomH-30,width:16,height:16)
        bottom.subviews.first{$0.identifier?.rawValue == "plus.magnifyingglass"}?.frame=NSRect(x:zoom.frame.maxX+8,y:bottomH-30,width:16,height:16)
        timelineScroll.frame=NSRect(x:0,y:0,width:bottom.bounds.width,height:bottomH-44); resizeTimeline()
        statusLabel.frame=NSRect(x:17,y:6,width:w-270,height:17); progress.frame=NSRect(x:w-244,y:12,width:190,height:6); cancelButton.frame=NSRect(x:w-46,y:2,width:34,height:26)
    }
    func resizeTimeline() {
        timelineScroll.showsScrollers = !project.clips.isEmpty || !project.layers.isEmpty || !project.music.isEmpty
        timeline.frame=NSRect(x:0,y:0,width:max(timelineScroll.contentSize.width,CGFloat(project.timelineExtent)/1000*timeline.pointsPerSecond+120),height:max(timelineScroll.contentSize.height,timeline.contentHeight))
        timeline.updatePlayheadPosition()
        timeline.needsDisplay=true
    }
    func setupInspector() {
        inspectorScroll.scrollerStyle = .overlay
        inspectorScroll.autohidesScrollers=true
        inspector.orientation = .vertical; inspector.alignment = .leading; inspector.spacing=9; inspector.edgeInsets=NSEdgeInsets(top:0,left:0,bottom:20,right:0)
        inspectorScroll.documentView=inspector; inspectorScroll.hasVerticalScroller=true; inspectorScroll.hasHorizontalScroller=false; inspectorScroll.drawsBackground=false; right.addSubview(inspectorScroll)
        func add(_ view: NSView, height: CGFloat) { view.translatesAutoresizingMaskIntoConstraints=false; inspector.addArrangedSubview(view); view.widthAnchor.constraint(equalTo:inspector.widthAnchor).isActive=true; view.heightAnchor.constraint(equalToConstant:height).isActive=true }
        func heading(_ name: String) {
            let field=label(name,size:12,color:themeText,bold:true)
            add(field,height:18)
            if let previous=inspector.arrangedSubviews.dropLast().last { inspector.setCustomSpacing(16,after:previous) }
        }
        func row(_ name: String,_ control: NSControl) {
            let row=NSView(); let l=control === effectColor ? effectColorLabel : label(name,size:12,color:muted)
            l.translatesAutoresizingMaskIntoConstraints=false; control.translatesAutoresizingMaskIntoConstraints=false
            row.addSubview(l); row.addSubview(control); add(row,height:30)
            let labelWidth=l.widthAnchor.constraint(equalToConstant:InterfaceLanguage.current == .en ? 84 : 68)
            let controlLeading=control.leadingAnchor.constraint(equalTo:row.leadingAnchor,constant:InterfaceLanguage.current == .en ? 90 : 75)
            languageWidths += [(labelWidth,68,84),(controlLeading,75,90)]
            NSLayoutConstraint.activate([
                l.leadingAnchor.constraint(equalTo:row.leadingAnchor), labelWidth, l.centerYAnchor.constraint(equalTo:row.centerYAnchor),
                controlLeading, control.trailingAnchor.constraint(equalTo:row.trailingAnchor),
                control.centerYAnchor.constraint(equalTo:row.centerYAnchor), control.heightAnchor.constraint(equalToConstant:28)
            ])
            control.target=self; control.action=#selector(inspectorChanged(_:))
            if let field=control as? NSTextField {
                field.delegate=self; field.bezelStyle = .roundedBezel
                field.font = .monospacedDigitSystemFont(ofSize:12,weight:.regular)
            }
        }
        selectionLabel.textColor=accent; add(selectionLabel,height:20); heading(L("文本内容"))
        let scroll=TextEditorScrollView(); scroll.scrollerStyle = .overlay; scroll.autohidesScrollers=true; scroll.contentView=TextEditorClipView(); scroll.borderType = .noBorder; scroll.wantsLayer=true; scroll.layer?.cornerRadius=8; scroll.layer?.masksToBounds=true; scroll.hasVerticalScroller=true; scroll.hasHorizontalScroller=false; scroll.documentView=textEditor
        textEditor.frame=NSRect(x:0,y:0,width:242,height:94); textEditor.minSize=NSSize(width:0,height:94); textEditor.maxSize=NSSize(width:CGFloat.greatestFiniteMagnitude,height:10000); textEditor.autoresizingMask=[.width]
        textEditor.isVerticallyResizable=true; textEditor.isHorizontallyResizable=false; textEditor.textContainer?.widthTracksTextView=true; textEditor.textContainerInset=NSSize(width:12,height:8); textEditor.textContainer?.lineFragmentPadding=0
        textEditor.font = .systemFont(ofSize:14); textEditor.backgroundColor=Theme.color { $0.input }; textEditor.textColor=themeText; textEditor.insertionPointColor=themeText; textEditor.isRichText=false; textEditor.delegate=self; add(scroll,height:98)
        heading(L("字体与样式"))
        let fontFamilies=NSFontManager.shared.availableFontFamilies.sorted()
        availableFontFamilies=Set(fontFamilies)
        fontChoice.addItems(withTitles:fontFamilies); row(L("字体"),fontChoice)
        alignmentChoice.font = .systemFont(ofSize:11); alignmentChoice.selectedSegment=1; alignmentChoice.toolTip=L("文字在字幕框内左对齐、居中或右对齐"); row(L("对齐"),alignmentChoice)
        styleTraits.setToolTip(L("粗体（字体无粗体时加粗描画）"),forSegment:0); styleTraits.setToolTip(L("斜体（字体无斜体时倾斜描画）"),forSegment:1)
        styleTraits.segmentDistribution = .fillEqually; row(L("字形"),styleTraits)
        row(L("字号"),sizeField); widthField.placeholderString=L("自动"); row(L("宽度 %"),widthField); row(L("颜色"),textColor); row(L("描边宽度"),outlineField); row(L("描边颜色"),outlineColor)
        effectChoice.configure(); row(L("花字"),effectChoice)
        row(L("花字颜色"),effectColor)
        typewriterCursor.target=self; typewriterCursor.action=#selector(inspectorChanged(_:))
        typewriterCursor.controlSize = .small; typewriterCursor.font = .systemFont(ofSize:12)
        typewriterCursor.translatesAutoresizingMaskIntoConstraints=false
        effectColorLabel.superview?.addSubview(typewriterCursor)
        NSLayoutConstraint.activate([
            typewriterCursor.leadingAnchor.constraint(equalTo:effectColorLabel.leadingAnchor),
            typewriterCursor.centerYAnchor.constraint(equalTo:effectColorLabel.centerYAnchor)
        ])
        typewriterCursor.isHidden=true
        readabilityEnabled.target=self; readabilityEnabled.action=#selector(inspectorChanged(_:)); add(readabilityEnabled,height:24)
        backgroundEnabled.target=self; backgroundEnabled.action=#selector(inspectorChanged(_:)); add(backgroundEnabled,height:24); row(L("背景颜色"),backgroundColor)
        heading(L("位置 · %，Y 从底部计算")); row(L("水平 X"),xField); row(L("垂直 Y"),yField)
        add(label(L("位置和样式自动应用于同轨全部文字"),size:10,color:accent),height:18)
        add(label(L("四角调字号 · 左右手柄调宽度"),size:10,color:muted),height:18)
        heading(L("时间 · 秒")); row(L("开始"),startField); row(L("结束"),endField)
        inspector.translatesAutoresizingMaskIntoConstraints=true
        inspector.frame=NSRect(x:0,y:0,width:250,height:inspector.fittingSize.height)
    }
    func numberOfRows(in tableView: NSTableView) -> Int { libraryEntries.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let entry=libraryEntries[row],cell=NSTableCellView()
        cell.frame.size.width=tableColumn?.width ?? 240
        let isMedia=entry.clipID != nil || entry.musicID != nil
        let textX: CGFloat=isMedia ? 88 : 8
        if isMedia {
            let thumbnail=NSImageView(frame:NSRect(x:8,y:8,width:72,height:45))
            thumbnail.identifier=NSUserInterfaceItemIdentifier("mediaThumbnail")
            thumbnail.imageScaling = .scaleProportionallyUpOrDown
            thumbnail.wantsLayer=true; thumbnail.layer?.backgroundColor=NSColor.black.withAlphaComponent(0.35).cgColor
            thumbnail.layer?.cornerRadius=5; thumbnail.layer?.masksToBounds=true
            thumbnail.contentTintColor=muted
            thumbnail.image=entry.clipID.flatMap { timeline.clipThumbnails[$0]?.compactMap{$0}.first }
                ?? NSImage(systemSymbolName:entry.musicID != nil ? "music.note" : "film",accessibilityDescription:nil)
            cell.addSubview(thumbnail)
        }
        cell.toolTip=entry.title
        // Subtitle files and text tracks can be deleted from the list; media rows use the timeline tools.
        let deletable = !isMedia && (entry.language != nil || entry.trackID != nil)
        let trailing: CGFloat=deletable ? 38 : 8
        if deletable {
            let remove=ActionButton("",symbol:"trash",action:{[weak self] in self?.deleteLibraryEntry(entry)})
            remove.imagePosition = .imageOnly; remove.isBordered=false; remove.contentTintColor=muted; remove.isEnabled = !busy
            remove.identifier=NSUserInterfaceItemIdentifier("deleteLibraryEntry")
            let tip=entry.language != nil ? L("删除{0}字幕文件",[entry.language!.title]) : L("删除文字轨道")
            remove.toolTip=tip; remove.setAccessibilityLabel(tip)
            remove.frame=NSRect(x:cell.frame.width-34,y:19,width:26,height:24); remove.autoresizingMask=[.minXMargin]
            cell.addSubview(remove)
        }
        let title=label(entry.title,size:13,bold:true)
        title.frame=NSRect(x:textX,y:32,width:max(1,cell.frame.width-textX-trailing),height:22)
        title.lineBreakMode = .byTruncatingTail; title.autoresizingMask=[.width]; cell.addSubview(title)
        let detail=label(entry.detail,size:11,color:muted)
        detail.frame=NSRect(x:textX,y:8,width:max(1,cell.frame.width-textX-trailing),height:20)
        detail.lineBreakMode = .byTruncatingTail
        detail.autoresizingMask=[.width]; cell.addSubview(detail)
        return cell
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !syncingSelection else { return }
        let i=table.selectedRow
        guard libraryEntries.indices.contains(i) else { return }
        let entry=libraryEntries[i]
        if entry.isMedia { if let id=entry.musicID { selectMusicClip(id); return }; if let id=entry.clipID { selectVideoClip(id) }; return }
        pauseForEditing()
        if let language=entry.language { preferredLanguage=language }
        if let id=entry.trackID,let item=textTrackChoice.itemArray.first(where:{$0.representedObject as? UUID == id}) { textTrackChoice.select(item) }
        let cues=project.cues.filter{entry.contains($0)}.sorted{$0.start < $1.start}
        if let cue=cues.first(where:{$0.start <= current && current < $0.end}) ?? cues.first {
            select(cue.id)
        } else {
            selected=nil; overlay.selected=nil; timeline.selected=nil
            overlay.needsDisplay=true; timeline.needsDisplay=true; refreshInspector()
        }
    }
    @objc func libraryChanged(_ sender: NSSegmentedControl) {
        view.window?.makeFirstResponder(nil)
        setTableSelection([])
        refresh(); root.needsLayout=true
    }
    func addLibraryItem() {
        if showsMedia { appendVideos() }
        else if let entry=libraryEntries.indices.contains(table.selectedRow) ? libraryEntries[table.selectedRow] : nil,entry.trackID != nil { addTrackText() }
        else { addSubtitle() }
    }
    func setTableSelection(_ indexes: IndexSet) {
        syncingSelection=true; table.selectRowIndexes(indexes,byExtendingSelection:false); syncingSelection=false
        updateMediaGridSelection()
    }
    func clearSelection() {
        guard !busy else { return }
        view.window?.makeFirstResponder(nil)
        deselectedCueIDs=Set(project.active(at:current).map(\.id))
        selectedMusic=nil; timeline.selectedMusic=nil
        selectedClip=nil; timeline.selectedClip=nil
        selectedSplitMark=nil; timeline.selectedSplitMark=nil
        selected=nil; setTableSelection([])
        overlay.selected=nil; overlay.needsDisplay=true; overlay.window?.invalidateCursorRects(for:overlay)
        timeline.selected=nil; timeline.needsDisplay=true
        refreshInspector()
        (left.subviews.first{$0.identifier?.rawValue == "delete"} as? NSButton)?.isEnabled=false
    }
    func select(_ id: UUID, seek shouldSeek: Bool = true) {
        guard let cue=project.cues.first(where:{$0.id == id}) else { return }
        deselectedCueIDs=nil
        selectedMusic=nil; timeline.selectedMusic=nil
        selectedClip=nil; timeline.selectedClip=nil
        selectedSplitMark=nil; timeline.selectedSplitMark=nil
        selected=id; preferredLanguage=cue.language
        if let id=cue.trackID,let item=textTrackChoice.itemArray.first(where:{$0.representedObject as? UUID == id}) { textTrackChoice.select(item) }
        syncLibrarySelection()
        if shouldSeek { seek(cue.start) }
        overlay.selected=player.rate == 0 ? selected : nil; overlay.needsDisplay=true; timeline.selected=selected; timeline.needsDisplay=true; refreshInspector()
    }
    func followCurrentSubtitles(active precomputed: [Cue]? = nil) {
        let active=precomputed ?? project.active(at:current), ids=Set(active.map(\.id))
        if let dismissed=deselectedCueIDs {
            if dismissed == ids { return }
            deselectedCueIDs=nil
        }
        let next=active.first(where:{$0.id == selected})?.id ?? active.first(where:{$0.trackID == nil && $0.language == preferredLanguage})?.id ?? active.first?.id
        if selected != next {
            selected=next; overlay.selected=player.rate == 0 ? next : nil; timeline.selected=next; refreshInspector()
            syncLibrarySelection()
        }
        let canDelete = !busy && selected != nil
        if deleteButton?.isEnabled != canDelete { deleteButton?.isEnabled=canDelete }
    }
    func refresh() {
        if previewStage.isInFullScreenMode && !hasTimelineMedia { toggleFullScreenPreview() }
        footageSearchProjectChanged()
        if let id=selectedClip,!project.allClips.contains(where:{$0.id == id}) { selectedClip=nil }
        if let mark=selectedSplitMark,!project.splitPoints.contains(mark) { selectedSplitMark=nil }
        let document: NSView=showsGrid ? mediaGrid : table
        if tableScroll.documentView !== document { tableScroll.documentView=document }
        fileLabel.isHidden=showsGrid; mediaSearch.isHidden = !showsGrid; mediaImportButton.isHidden = !showsGrid; splitScreenButton.isHidden = !showsGrid
        mediaImportButton.toolTip=showsLocalLibrary ? L("选择素材库目录") : L("导入")
        mediaImportButton.isEnabled = !busy; mediaSearch.isEnabled = !busy
        left.subviews.first{$0.identifier?.rawValue == "add"}?.isHidden=showsGrid
        refreshMediaGrid()
        playbackSpeedChoice.selectItem(at:playbackSpeeds.firstIndex(of:playbackSpeed) ?? 3)
        if player.rate != 0 && abs(player.rate-playbackSpeed)>0.001 {
            player.currentItem?.audioTimePitchAlgorithm = .spectral
            player.playImmediately(atRate:playbackSpeed)
        }
        refreshMusicControls()
        fileLabel.stringValue=project.videoPath.isEmpty ? (project.music.first.map { URL(fileURLWithPath:$0.path).lastPathComponent } ?? L("尚未导入视频")) : URL(fileURLWithPath:project.videoPath).lastPathComponent
        syncingSelection=true; table.reloadData(); syncingSelection=false
        if let selected,project.cues.contains(where:{$0.id == selected}) { syncLibrarySelection() }
        else { selected=nil; setTableSelection([]); refreshInspector() }
        if showsMedia,let id=selectedMusic,let index=libraryEntries.firstIndex(where:{$0.musicID == id}) { setTableSelection(IndexSet(integer:index)) }
        (center.subviews.first{$0.identifier?.rawValue == "regionErase"} as? NSButton)?.isEnabled = !busy && !project.allClips.isEmpty
        refreshRegionEraseButton(); refreshCoverButton(); refreshCoverPoster()
        overlay.editingEnabled = !busy && !previewStage.isInFullScreenMode; timeline.editingEnabled = !busy
        overlayEditGeneration &+= 1
        overlay.project=project; overlay.selected=player.rate == 0 ? selected : nil; overlay.showsDividers=player.rate == 0; overlay.time=current; overlay.needsDisplay=true
        let chosen=textTrackChoice.selectedItem?.representedObject as? UUID
        textTrackChoice.removeAllItems()
        for track in project.tracks {
            textTrackChoice.addItem(withTitle:track.name); textTrackChoice.lastItem?.representedObject=track.id
        }
        if let chosen,let item=textTrackChoice.itemArray.first(where:{$0.representedObject as? UUID == chosen}) { textTrackChoice.select(item) }
        textTrackChoice.isEnabled = !busy && !project.tracks.isEmpty
        (bottom.subviews.first{$0.identifier?.rawValue == "deleteTrack"} as? NSButton)?.isEnabled = !busy && (!project.cues.isEmpty || !project.allClips.isEmpty || !project.music.isEmpty)
        for v in bottom.subviews where v.identifier?.rawValue == "newText" { (v as? NSButton)?.isEnabled = !busy && project.duration > 0 }
        timeline.project=project; timeline.selectedClip=selectedClip; timeline.selected=selected; timeline.selectedSplitMark=selectedSplitMark; timeline.current=current; resizeTimeline()
        emptyPreview.isHidden=hasTimelineMedia; preview.isHidden = !hasTimelineMedia
        emptyPreview.choose.isEnabled = !busy; playButton.isEnabled=hasTimelineMedia
        fullScreenButton.isEnabled=hasTimelineMedia
        languageChoice.isEnabled = !busy
        (left.subviews.first{$0.identifier?.rawValue == "delete"})?.isHidden=showsGrid
        (header.subviews.first{$0.identifier?.rawValue == "newProject"} as? NSButton)?.isEnabled = !busy
        openProjectButton.isEnabled = !busy
        saveButton.isEnabled=canSaveProject
        generateButton.isEnabled = !busy && hasTimelineMedia; aiButton.isEnabled = !busy && hasTimelineMedia; exportButton.isEnabled = !busy && (!project.videoPath.isEmpty || (project.isAudioOnly && !lyricsLanguages.isEmpty)); importButton.isEnabled = !busy
        scrub.isEnabled = hasTimelineMedia; scrub.maxValue=max(1,Double(project.duration))
        playbackSpeedChoice.isEnabled = !busy && player.currentItem != nil
        (left.subviews.first{$0.identifier?.rawValue == "add"} as? NSButton)?.title = showsMedia ? L("添加素材") : L("添加")
        (left.subviews.first{$0.identifier?.rawValue == "add"} as? NSButton)?.isEnabled = !busy && (showsMedia || hasTimelineMedia)
        (left.subviews.first{$0.identifier?.rawValue == "delete"} as? NSButton)?.isEnabled = !busy && selected != nil
        refreshPlayback()
    }
    func updatePlayButton(playing: Bool) {
        let state=(playing:playing,language:InterfaceLanguage.current)
        if let last=lastPlayButtonState,last.playing == state.playing,last.language == state.language { return }
        lastPlayButtonState=state
        playButton.image=NSImage(systemSymbolName:playing ? "pause.fill" : "play.fill",accessibilityDescription:L(playing ? "暂停" : "播放"))
    }
    func refreshPlayback() {
        refreshCutButtons()
        refreshSplitMarkButtons()
        let timeState=(current,project.duration)
        if lastTimeLabelState?.current != timeState.0 || lastTimeLabelState?.duration != timeState.1 {
            lastTimeLabelState=timeState
            timeLabel.stringValue="\(SRT.timestamp(current).replacingOccurrences(of:",",with:".")) / \(SRT.timestamp(project.duration).prefix(8))"
        }
        let playing = player.rate != 0
        if timeline.isPlaying != playing { timeline.isPlaying=playing }
        updatePlayButton(playing:playing)
        let activeCues = project.active(at:current)
        if playing { followCurrentSubtitles(active:activeCues) }
        let previewSelection=playing || previewStage.isInFullScreenMode ? nil : selected
        if overlay.selected != previewSelection {
            overlay.selected=previewSelection
            overlay.window?.invalidateCursorRects(for:overlay)
        }
        refreshCoverPosterVisibility()
        scrub.doubleValue=Double(current)
        overlay.time=current
        let showsDividers = !playing && !previewStage.isInFullScreenMode
        overlay.showsDividers=showsDividers
        let activeIDs=activeCues.map(\.id)
        let hasContinuousAnimation=activeCues.contains {
            guard let effect=project.style(for:$0).effect else { return false }
            return effect.isAnimated && effect != .typewriter
        }
        let typewriterLengths: [Int] = hasContinuousAnimation ? [] : activeCues.map {
            project.style(for:$0).effect == .typewriter ? $0.typewriterPrefix(at:current).utf16.count : -1
        }
        let hasSplitFrames = showsDividers && !overlay.eraseMode && project.allClips.contains { $0.frame != nil }
        let currentDividers = hasSplitFrames ? project.splitDividers(at:current) : []
        let overlayDirty = hasContinuousAnimation
            || lastOverlayGeneration != overlayEditGeneration
            || lastOverlayActiveIDs != activeIDs
            || lastOverlayTypewriterLengths != typewriterLengths
            || lastOverlaySelected != previewSelection
            || lastOverlayDividers != showsDividers
            || lastOverlayDividerState != currentDividers
            || lastOverlayEraseMode != overlay.eraseMode
        if overlayDirty {
            lastOverlayGeneration=overlayEditGeneration
            lastOverlayActiveIDs=activeIDs
            lastOverlayTypewriterLengths=typewriterLengths
            lastOverlaySelected=previewSelection
            lastOverlayDividers=showsDividers
            lastOverlayDividerState=currentDividers
            lastOverlayEraseMode=overlay.eraseMode
            overlay.needsDisplay=true
        }
        timeline.current=current
    }
    func refreshInspector() {
        inspectorUpdating=true; defer { inspectorUpdating=false }
        let selectedCue=project.cues.first(where:{$0.id == selected})
        let enabled = !busy && selectedCue.map { !project.isLocked($0) } == true
        for control in [alignmentChoice,styleTraits,effectChoice,effectColor,fontChoice,startField,endField,sizeField,widthField,outlineField,xField,yField,textColor,outlineColor,backgroundColor,backgroundEnabled,readabilityEnabled] as [NSControl] { control.isEnabled=enabled }
        for button in inspector.arrangedSubviews.compactMap({$0 as? NSButton}) { button.isEnabled=enabled }
        inspectorScroll.isHidden=selectedCue == nil
        emptyInspector.isHidden=selectedCue != nil
        guard let cue=selectedCue else { selectionLabel.stringValue=L("选择字幕开始编辑"); textEditor.string=""; textEditor.isEditable=false; return }
        textEditor.isEditable=enabled; selectionLabel.stringValue="\(project.tracks.first(where:{$0.id == cue.trackID})?.name ?? (cue.language.title+" · "+L("字幕"))) · \(cue.style == nil ? L("轨道样式") : L("自定义样式"))"
        textEditor.string=cue.text; startField.stringValue=String(format:"%.3f",Double(cue.start)/1000); endField.stringValue=String(format:"%.3f",Double(cue.end)/1000)
        let s=project.style(for:cue)
        let family: String
        if let cached=fontFamilyCache[s.font] { family=cached }
        else { let resolved=NSFont(name:s.font,size:12)?.familyName ?? s.font; fontFamilyCache[s.font]=resolved; family=resolved }
        if availableFontFamilies.contains(family) { fontChoice.selectItem(withTitle:family) }
        alignmentChoice.selectedSegment=SubtitleAlignment.allCases.firstIndex(of:s.textAlignment) ?? 1
        widthField.stringValue=s.width.map { String(format:"%.1f",$0*100) } ?? ""
        sizeField.stringValue=String(format:"%.1f",s.size); outlineField.stringValue=String(format:"%.1f",s.outlineWidth); xField.stringValue=String(format:"%.1f",s.x*100); yField.stringValue=String(format:"%.1f",s.y*100)
        readabilityEnabled.state=s.enhancesReadability ? .on : .off
        styleTraits.setSelected(s.isBold,forSegment:0); styleTraits.setSelected(s.isItalic,forSegment:1)
        effectChoice.showStyle(s)
        let typing=s.effect == .typewriter
        effectColorLabel.isHidden=typing
        typewriterCursor.isHidden = !typing
        effectColor.toolTip=typing ? L("光标颜色") : L("花字颜色")
        typewriterCursor.state=s.showsTypewriterCursor ? .on : .off
        typewriterCursor.isEnabled=enabled && typing
        effectColor.color=s.effectTint.ns
        effectColor.isEnabled=enabled && s.effect != nil && (!typing || s.showsTypewriterCursor)
        textColor.color=s.color.ns; outlineColor.color=s.outline.ns; backgroundColor.color=s.background.a > 0 ? s.background.ns : NSColor(white:0,alpha:0.65); backgroundEnabled.state=s.background.a > 0 ? .on : .off
    }
    func commit(_ next: Project, name: String = L("编辑字幕")) {
        let next=next.syncingAudioOnlyDuration()
        guard next != project else { return }
        if project.isVideoLocked && next.clips != project.clips && !history.isUndoing && !history.isRedoing {
            showError(SubtitleError.invalid(L("视频轨道已锁定，请先解锁"))); refresh(); return
        }
        if !history.isUndoing && !history.isRedoing {
            for old in project.layers where old.isLocked {
                guard var candidate=next.layers.first(where:{$0.id == old.id}) else { showError(SubtitleError.invalid(L("视频轨道已锁定，请先解锁"))); refresh(); return }
                candidate.locked=old.locked; candidate.hidden=old.hidden; candidate.muted=old.muted
                guard candidate == old else { showError(SubtitleError.invalid(L("视频轨道已锁定，请先解锁"))); refresh(); return }
            }
        }
        // Video edits remap every cue, so locked subtitle rows only block edits that keep the video unchanged.
        if !history.isUndoing && !history.isRedoing && next.clips == project.clips && next.layers == project.layers && project.lockedRowChanged(in:next) {
            showError(SubtitleError.invalid(L("字幕轨道已锁定，请先解锁"))); refresh(); refreshInspector(); return
        }
        do { try next.validate() } catch { showError(error); refreshInspector(); return }
        let old=project
        if old.clips != next.clips || old.layers != next.layers || old.music != next.music || old.isVideoMuted != next.isVideoMuted || old.isVideoHidden != next.isVideoHidden || old.cover?.replacementImagePath != next.cover?.replacementImagePath {
            do { try installPreview(for:next) } catch { showError(error); return }
            retryDirectory=nil; UserDefaults.standard.removeObject(forKey:"pendingJob"); generateButton.title=L("生成字幕")
        }
        history.registerUndo(withTarget:self) { target in target.commit(old,name:name); target.refreshInspector() }; history.setActionName(name)
        project=next
        if !busy && retryDirectory != nil && next.cues != old.cues { retryDirectory=nil; UserDefaults.standard.removeObject(forKey:"pendingJob"); generateButton.title=L("生成字幕") }
        refresh(); scheduleSave()
    }
    func updateCue(_ id: UUID, _ edit: (inout Cue,Project)->Void) {
        guard !busy,let i=project.cues.firstIndex(where:{$0.id == id}) else { return }
        var next=project; edit(&next.cues[i],project); commit(next)
    }
    func pauseForEditing() {
        if player.rate != 0 { player.pause(); refreshPlayback() }
        else { updatePlayButton(playing:false) }
    }
    func textDidBeginEditing(_ notification: Notification) { pauseForEditing() }
    func controlTextDidBeginEditing(_ notification: Notification) { pauseForEditing() }
    func textDidChange(_ notification: Notification) {
        guard !inspectorUpdating,!busy,let id=selected,!textEditor.string.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        let text=textEditor.string; updateCue(id) { cue,_ in cue.text=cue.trackID == nil && cue.language == .zh ? text.components(separatedBy:.newlines).joined(separator:"，") : text }
    }
    func textDidEndEditing(_ notification: Notification) {
        if textEditor.string.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && selected != nil {
            refreshInspector(); statusLabel.stringValue=L("字幕内容不能为空；移除字幕请使用删除按钮")
        }
    }
    @objc func inspectorChanged(_ sender: NSControl) {
        guard !inspectorUpdating,!busy,let id=selected else { return }
        if sender === widthField,let cue=project.cues.first(where:{$0.id == id}) {
            let raw=widthField.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
            let value=Double(raw.replacingOccurrences(of:",",with:"."))
            guard raw.isEmpty || (value.map{$0.isFinite && (10...100).contains($0)} ?? false) else {
                showError(SubtitleError.invalid(L("宽度请输入 10 到 100，留空恢复自动宽度"))); refreshInspector(); return
            }
            pauseForEditing(); var next=project; var style=project.style(for:cue); style.width=value.map{$0/100}
            next.applyStyle(style,for:cue); commit(next,name:L("调整同语言字幕宽度")); refreshInspector(); return
        }
        let fields=[startField,endField,sizeField,outlineField,xField,yField]
        let values=fields.compactMap { Double($0.stringValue.replacingOccurrences(of:",",with:".")) }
        guard values.count == 6, values.allSatisfy(\.isFinite),abs(values[0])<1e9,abs(values[1])<1e9 else { showError(SubtitleError.invalid(L("请输入有效数值"))); refreshInspector(); return }
        guard let index=project.cues.firstIndex(where:{$0.id == id}) else { return }
        pauseForEditing()
        var next=project
        if sender === startField || sender === endField {
            next.cues[index].start=Int64(values[0]*1000); next.cues[index].end=Int64(values[1]*1000)
        } else {
            let cue=project.cues[index]; var style=project.style(for:cue)
            if sender === fontChoice {
                style.font=NSFontManager.shared.font(withFamily:fontChoice.titleOfSelectedItem ?? "PingFang SC",traits:[],weight:5,size:12)?.fontName ?? style.font
            }
            if sender === alignmentChoice,SubtitleAlignment.allCases.indices.contains(alignmentChoice.selectedSegment) { style.alignment=SubtitleAlignment.allCases[alignmentChoice.selectedSegment] }
            if sender === sizeField { style.size=values[2] }
            if sender === readabilityEnabled { style.readability=readabilityEnabled.state == .on }
            // Off is stored as nil so the field stays out of the project file.
            if sender === styleTraits { style.bold=styleTraits.isSelected(forSegment:0) ? true : nil; style.italic=styleTraits.isSelected(forSegment:1) ? true : nil }
            if sender === effectChoice {
                style.effect=effectChoice.selectedEffect
                if style.effect == nil { style.effectColor=nil }
            }
            if sender === effectColor { style.effectColor=RGBA(effectColor.color) }
            if sender === typewriterCursor,style.effect == .typewriter {
                style.showTypewriterCursor=typewriterCursor.state == .on ? nil : false
            }
            if sender === textColor { style.color=RGBA(textColor.color) }
            if sender === outlineColor { style.outline=RGBA(outlineColor.color) }
            if sender === outlineField { style.outlineWidth=values[3] }
            if sender === backgroundEnabled || sender === backgroundColor { style.background=backgroundEnabled.state == .on ? RGBA(backgroundColor.color) : .clear }
            if sender === xField { style.x=values[4]/100 }
            if sender === yField { style.y=values[5]/100 }
            next.applyStyle(style,for:cue)
        }
        commit(next,name:L("编辑字幕属性")); refreshInspector()
    }
    /// Moves the selected subtitle one picture pixel (ten with Shift); the style applies to its language or text track.
    func nudgeSubtitle(_ id: UUID,_ direction: SubtitleNudge.Direction, coarse: Bool) {
        guard let cue=project.cues.first(where:{$0.id == id}) else { return }
        guard !project.isLocked(cue) else { statusLabel.stringValue=L("字幕轨道已锁定，请先解锁"); return }
        if nudgingID != id { if nudgingID != nil { finishNudge() }; pauseForEditing(); styleDragOriginal=project; nudgingID=id }
        let size=overlay.videoSize
        let style=SubtitleNudge.moved(project.style(for:cue),direction,pictureWidth:Double(size.width),pictureHeight:Double(size.height),coarse:coarse)
        previewTrackStyle(id:id,style:style,finished:false)
        statusLabel.stringValue=L("字幕位置 X {0}% · Y {1}%（方向键移动，Shift 加大步长）",[String(format:"%.1f",style.x*100),String(format:"%.1f",style.y*100)])
    }
    func finishNudge() {
        let id=nudgingID; nudgingID=nil
        guard let id,let original=styleDragOriginal,let cue=project.cues.first(where:{$0.id == id}) else { styleDragOriginal=nil; return }
        let style=project.style(for:cue)
        if style == original.cues.first(where:{$0.id == id}).map({ original.style(for:$0) }) { project=original; styleDragOriginal=nil; return }
        previewTrackStyle(id:id,style:style,finished:true)
    }
    func previewTrackStyle(id: UUID, style: SubtitleStyle, finished: Bool) {
        guard !busy,let original=styleDragOriginal,let cue=original.cues.first(where:{$0.id == id}) else { return }
        var next=original; next.applyStyle(style,for:cue)
        if finished {
            styleDragOriginal=nil; project=original; commit(next,name:L("调整同语言字幕样式"))
        } else {
            project=next; overlay.project=next; overlay.needsDisplay=true; timeline.project=next; timeline.needsDisplay=true
        }
        refreshInspector()
    }
    /// Deletes a subtitle file (all cues of one language and its timeline row) or a text track, after confirmation.
    func deleteLibraryEntry(_ entry: LibraryEntry,confirm: Bool=true) {
        guard !busy else { return }
        view.window?.makeFirstResponder(nil); pauseForEditing()
        if entry.language.map({ project.isLocked($0) }) ?? project.tracks.contains(where:{ $0.id == entry.trackID && $0.isLocked }) {
            showError(SubtitleError.invalid(L("字幕轨道已锁定，请先解锁"))); return
        }
        let count=project.cues.filter { entry.contains($0) }.count
        if confirm {
            let alert=NSAlert(); alert.alertStyle = .warning
            alert.messageText=entry.language.map { L("删除{0}字幕文件？",[$0.title]) } ?? L("删除文字轨道“{0}”？",[entry.title])
            alert.informativeText=L("将同时删除时间轴上对应的 {0} 条字幕。可用 ⌘Z 撤销。",[String(count)])
            alert.addButton(withTitle:L("删除")); alert.addButton(withTitle:L("取消"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        var next=project
        if let language=entry.language { next=project.removingSubtitleLanguage(language) }
        else if let id=entry.trackID { next.cues.removeAll { $0.trackID == id }; next.textTracks=next.tracks.filter { $0.id != id } }
        else { return }
        if let selected,!next.cues.contains(where:{ $0.id == selected }) { self.selected=nil }
        setTableSelection([])
        commit(next,name:entry.language != nil ? L("删除字幕文件") : L("删除文字轨道")); refreshInspector()
        statusLabel.stringValue=L("已删除 {0} · {1} 条字幕 · ⌘Z 撤销",[entry.title,String(count)])
    }
    /// Lock (control 0) or eye (control 1) of a subtitle language row or a text track. The eye of a language
    /// sets whether it shows in the preview and export.
    func toggleSubtitleTrackControl(language: Language?, trackID: UUID?, control: Int) {
        guard !busy else { return }
        pauseForEditing(); var next=project
        if let id=trackID,let i=project.tracks.firstIndex(where:{ $0.id == id }) {
            if control == 0 { next.textTracks?[i].locked=project.tracks[i].isLocked ? nil : true }
            else { next.textTracks?[i].hidden=project.tracks[i].isHidden ? nil : true }
        } else if let language {
            if control == 0 { next.setLocked(!project.isLocked(language),for:language) }
            else { next.setVisible(!project.visible(language),for:language) }
        } else { return }
        commit(next,name:control == 0 ? L("锁定字幕轨道") : L("隐藏字幕轨道")); followCurrentSubtitles(); refreshInspector()
    }
    /// Deletes the timeline row of the selection: a subtitle language (after confirmation), a text track,
    /// an additional video track or a music clip. The main video track is kept.
    func deleteSelectedTrack() {
        guard !busy else { return }
        if let cue=project.cues.first(where:{ $0.id == selected }) {
            if let id=cue.trackID,let track=project.tracks.first(where:{ $0.id == id }) {
                deleteLibraryEntry(LibraryEntry(title:track.name,detail:"",language:nil,trackID:id),confirm:false)
            } else {
                deleteLibraryEntry(LibraryEntry(title:cue.language.title+" · "+L("字幕"),detail:"",language:cue.language,trackID:nil))
            }
        } else if let layer=targetLayer {
            guard !layer.isLocked else { statusLabel.stringValue=L("视频轨道已锁定，请先解锁"); return }
            editVideoTrack(layer.trackIdentifier,0); selectedClip=nil; timeline.selectedClip=nil; refreshInspector()
        } else if selectedClip != nil {
            statusLabel.stringValue=L("主视频轨道不能删除，可删除其中的片段")
        } else if selectedMusic != nil {
            deleteMusic(); selectedMusic=nil; timeline.selectedMusic=nil
        } else {
            statusLabel.stringValue=L("请先选中要删除的轨道")
        }
    }
    /// Adds a text at the playhead. If the chosen track already shows a text there, a new text track is
    /// created instead, so several texts can be on screen at the same time.
    func addTrackText() {
        guard !busy,project.duration > 0 else { return }
        pauseForEditing()
        do {
            // A locked track never gets new text; a new track is created instead.
            let chosen=(textTrackChoice.selectedItem?.representedObject as? UUID).flatMap { id in project.tracks.first { $0.id == id && !$0.isLocked }?.id }
            let (next,cue)=try project.addingText(at:current,trackID:chosen)
            let created=next.tracks.count>project.tracks.count
            commit(next,name:created ? L("新建文字轨道") : L("添加文字"))
            guard project == next else { return }
            if let i=next.tracks.firstIndex(where:{ $0.id == cue.trackID }) { textTrackChoice.selectItem(at:i) }
            select(cue.id)
            timeline.scrollToVisible(timeline.rect(cue))
            if created,chosen != nil { statusLabel.stringValue=L("该轨道此处已有文字，已新建文字轨道 · 可拖动到想要的位置") }
        } catch { showError(error) }
    }
    func addSubtitle() {
        guard !busy else { return }
        guard !project.subtitleLanguages.isEmpty else { showError(SubtitleError.invalid(L("字幕文件已全部删除，可重新生成字幕或新建文字轨道"))); return }
        guard project.subtitleLanguages.contains(where: { project.visible($0) }) else { showError(SubtitleError.invalid(L("请先选择要显示的字幕语言"))); return }
        let language: Language = project.subtitleLanguages.contains(preferredLanguage) && project.visible(preferredLanguage) ? preferredLanguage : project.subtitleLanguages.first(where: { project.visible($0) })!
        do { let cue=try project.newCue(language:language,at:current); var next=project; next.cues.append(cue); commit(next,name:L("添加字幕")); select(cue.id) } catch { showError(error) }
    }
    /// Adds a subtitle (or text, on a text track) at `time` in that timeline row, filling up to two
    /// seconds of the gap, and selects it for typing.
    func addCue(language: Language, trackID: UUID?, at time: Int64) {
        guard !busy else { return }
        pauseForEditing()
        let track=trackID.flatMap { id in project.tracks.first { $0.id == id } }
        if track?.isLocked ?? project.isLocked(language) { statusLabel.stringValue=L("字幕轨道已锁定，请先解锁"); return }
        if track?.isHidden ?? !project.visible(language) { statusLabel.stringValue=L("该轨道已隐藏，请先显示"); return }
        do {
            let cue=try project.newCue(language:language,at:time,trackID:trackID)
            var next=project; next.cues.append(cue); commit(next,name:trackID == nil ? L("添加字幕") : L("添加文字"))
            guard project.cues.contains(cue) else { return }
            if trackID == nil { preferredLanguage=language }
            select(cue.id,seek:false)
        } catch { showError(error) }
    }
    func deleteSubtitle() { guard !busy,let id=selected else { return }; var next=project; next.cues.removeAll{$0.id == id}; selected=nil; commit(next,name:L("删除字幕")); refreshInspector() }
    @objc func zoomChanged() { timeline.pointsPerSecond=zoom.doubleValue; resizeTimeline() }
    @objc func scrubChanged() { seek(Int64(scrub.doubleValue)) }
    func seek(_ ms: Int64) {
        current=max(0,min(project.duration,ms))
        performCoalescedSeek(to:CMTime(value:current,timescale:1000))
        followCurrentSubtitles()
        refreshPlayback()
    }
    func resetPendingSeeks() {
        seekGeneration &+= 1
        seekInProgress=false
        pendingSeekTime=nil
    }
    func performCoalescedSeek(to time: CMTime) {
        if seekInProgress {
            pendingSeekTime=time
            return
        }
        seekInProgress=true
        let generation=seekGeneration
        player.seek(to:time,toleranceBefore:.zero,toleranceAfter:.zero) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self,self.seekGeneration == generation else { return }
                if let next=self.pendingSeekTime {
                    self.pendingSeekTime=nil
                    self.seekInProgress=false
                    self.performCoalescedSeek(to:next)
                } else {
                    self.seekInProgress=false
                }
            }
        }
    }
    @objc func togglePlay() {
        guard hasTimelineMedia else { return }
        if player.rate == 0 {
            cancelRegionErase()
            if current >= project.duration-40 {
                resetPendingSeeks()
                current=0
                player.seek(to:.zero,toleranceBefore:.zero,toleranceAfter:.zero)
                followCurrentSubtitles()
            }
            player.currentItem?.audioTimePitchAlgorithm = .spectral
            player.playImmediately(atRate:playbackSpeed)
        } else {
            player.pause()
        }
        refreshPlayback()
    }
    @objc func playbackSpeedChanged(_ sender: NSPopUpButton) {
        guard !busy,playbackSpeeds.indices.contains(sender.indexOfSelectedItem) else { return }
        var next=project; next.playbackRate=Double(playbackSpeeds[sender.indexOfSelectedItem])
        commit(next,name:L("修改播放速度"))
    }
    func showError(_ error: Error) {
        let alert=NSAlert(error:error)
        // Errors from an expired or missing Claude/Codex sign-in offer to sign in right away.
        guard let model=ModelAccount.modelNeedingSignIn(error.localizedDescription) else { alert.runModal(); return }
        alert.addButton(withTitle:L("登录 {0}",[model.title])); alert.addButton(withTitle:L("好")).keyEquivalent="\u{1b}"
        if alert.runModal() == .alertFirstButtonReturn { signIn(model) }
    }
    @objc func importVideo() {
        guard !busy else { return }
        let panel=NSOpenPanel(); panel.allowedContentTypes=[.movie]; panel.allowsMultipleSelection=false
        if panel.runModal() == .OK,let url=panel.url { loadVideo(url) }
    }
    func loadVideo(_ url: URL, preservingProject: Bool = false) {
        guard !busy else { return }
        cancelRegionErase()
        if url.pathExtension == "frzh" { openProject(url); return }
        let asset=AVURLAsset(url:url)
        guard let track=asset.tracks(withMediaType:.video).first else { showError(SubtitleError.invalid(L("无法读取视频，请选择支持的 MP4 或 MOV 文件"))); return }
        let seconds=CMTimeGetSeconds(asset.duration)
        guard seconds.isFinite,seconds>0,seconds<1e9 else { showError(SubtitleError.invalid(L("视频时长无效"))); return }
        if !preservingProject {
            archiveCurrentProject()
            timeline.subtitleTracksRequested=false
            project=Project(); project.duration=Int64(seconds*1000); project.videoPath=url.path; projectURL=nil; UserDefaults.standard.removeObject(forKey:"projectURL"); selected=nil; selectedSplitMark=nil; timeline.selectedSplitMark=nil; history.removeAllActions(); retryDirectory=nil; UserDefaults.standard.removeObject(forKey:"pendingJob"); generateButton.title=L("生成字幕")
        } else {
            guard abs(Int64(seconds*1000)-project.duration) <= 1000 else { showError(SubtitleError.invalid(L("所选视频时长与工程不一致，请选择原视频"))); return }
            project.videoPath=url.path
        }
        resetPendingSeeks()
        player.pause(); player.replaceCurrentItem(with:AVPlayerItem(asset:asset)); current=0
        let rect=CGRect(origin:.zero,size:track.naturalSize).applying(track.preferredTransform); overlay.videoSize=CGSize(width:abs(rect.width),height:abs(rect.height))
        refresh(); refreshInspector(); scheduleSave(); statusLabel.stringValue=L("视频已加载 · {0} × {1}", [String(describing: Int(overlay.videoSize.width)), String(describing: Int(overlay.videoSize.height))])
        loadTimelineThumbnails(for:project.allClips)
    }

    func archiveCurrentProject() {
        persistNow()
        if projectURL == nil && !project.cues.isEmpty {
            let dir=supportDirectory.appendingPathComponent("Recovered Projects")
            do { try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true); try project.write(dir.appendingPathComponent("\(UUID().uuidString).frzh")) } catch { showError(error) }
        }
    }
    func scheduleSave() {
        autosave?.cancel()
        let task=DispatchWorkItem { [weak self] in
            guard let self,self.hasProjectContent || self.projectURL != nil else { return }
            let snapshot=self.project
            let url=supportDirectory.appendingPathComponent("Recovery.frzh")
            self.autosaveQueue.async { [weak self] in
                do {
                    try snapshot.write(url)
                } catch {
                    DispatchQueue.main.async {
                        self?.statusLabel.stringValue=L("自动保存失败：{0}", [String(describing: error.localizedDescription)])
                    }
                }
            }
        }
        autosave=task
        DispatchQueue.main.asyncAfter(deadline:.now()+0.6,execute:task)
    }
    func persistNow() {
        autosave?.cancel(); autosave=nil
        guard hasProjectContent || projectURL != nil else { return }
        let snapshot=project
        let url=supportDirectory.appendingPathComponent("Recovery.frzh")
        var writeError: Error?
        autosaveQueue.sync {
            do { try snapshot.write(url) } catch { writeError=error }
        }
        if let error=writeError {
            statusLabel.stringValue=L("自动保存失败：{0}", [String(describing: error.localizedDescription)])
        }
    }
    var hasProjectContent: Bool {
        !project.videoPath.isEmpty || !project.allClips.isEmpty || !project.cues.isEmpty || !project.music.isEmpty || !project.tracks.isEmpty
    }
    var canSaveProject: Bool { projectURL != nil || hasProjectContent }
    var needsSaveBeforeClosing: Bool {
        guard let url=projectURL else { return hasProjectContent }
        return (try? Project.read(url)) != project
    }
    func confirmSaveBeforeClosing() -> Bool {
        view.window?.makeFirstResponder(nil)
        pauseForEditing()
        guard needsSaveBeforeClosing else { return true }
        let alert=NSAlert()
        alert.messageText=L("退出前保存工程？")
        alert.informativeText=L("工程有未保存的修改。选择不保存将保留上次保存的工程版本。")
        alert.addButton(withTitle:L("保存"))
        alert.addButton(withTitle:L("不保存"))
        alert.addButton(withTitle:L("取消"))
        switch alert.runModal() {
        case .alertFirstButtonReturn: return saveProjectToDisk()
        case .alertSecondButtonReturn: return true
        default: return false
        }
    }
    @objc func saveProject() { _ = saveProjectToDisk() }
    func saveProjectToDisk() -> Bool {
        guard canSaveProject else { return false }
        let panel=NSSavePanel(); panel.nameFieldStringValue=projectURL?.lastPathComponent ?? (project.videoPath.isEmpty ? "Project.frzh" : URL(fileURLWithPath:project.videoPath).deletingPathExtension().lastPathComponent+".frzh")
        panel.title=L("保存字幕工程"); panel.allowedContentTypes=[UTType(exportedAs:"local.videoediteur.project",conformingTo:.json)]
        if panel.runModal() == .OK,let url=panel.url { do { try project.write(url); projectURL=url; UserDefaults.standard.set(url.path,forKey:"projectURL"); statusLabel.stringValue=L("工程已保存：{0}", [String(describing: url.lastPathComponent)]); return true } catch { showError(error) } }
        return false
    }
    @objc func newProject() {
        guard !busy else { statusLabel.stringValue=L("请先取消或等待当前任务完成，再新建工程"); return }
        view.window?.makeFirstResponder(nil)
        pauseForEditing()
        let hasContent = !project.videoPath.isEmpty || !project.allClips.isEmpty || !project.cues.isEmpty || !project.music.isEmpty
        let saved = projectURL.flatMap { try? Project.read($0) }
        if hasContent && saved != project {
            let alert=NSAlert(); alert.messageText=L("保存当前工程后再新建？")
            alert.informativeText=L("新建将清空当前界面中的视频、字幕和时间轴。原视频和已保存的工程文件不会删除。")
            alert.addButton(withTitle:L("保存并新建")); alert.addButton(withTitle:L("不保存并新建")); alert.addButton(withTitle:L("取消"))
            switch alert.runModal() {
            case .alertFirstButtonReturn: guard saveProjectToDisk() else { return }
            case .alertSecondButtonReturn: break
            default: return
            }
        }
        // Replace recovery first; never resurrect the previous project on restart.
        autosave?.cancel(); autosave=nil
        let blank=Project()
        var resetError: Error?
        autosaveQueue.sync {
            do { try blank.write(supportDirectory.appendingPathComponent("Recovery.frzh")) } catch { resetError=error }
        }
        if let error=resetError { showError(error); return }
        thumbnailJob?.cancel(); thumbnailJob=nil
        thumbnailCache.removeAll(); waveformCache.removeAll(); mediaGridSignature=nil
        resetPendingSeeks()
        player.pause(); player.replaceCurrentItem(with:nil)
        cancelRegionErase()
        timeline.subtitleTracksRequested=false
        project=blank; projectURL=nil; selectedMusic=nil; timeline.selectedMusic=nil; selected=nil; selectedClip=nil; selectedSplitMark=nil; timeline.selectedSplitMark=nil; current=0
        deselectedCueIDs=nil; styleDragOriginal=nil; retryDirectory=nil
        UserDefaults.standard.removeObject(forKey:"projectURL")
        UserDefaults.standard.removeObject(forKey:"pendingJob")
        history.removeAllActions()
        resetMusicWaveforms()
        timeline.clipThumbnails=[:]; timeline.clipWaveforms=[:]; timeline.pointsPerSecond=65; zoom.doubleValue=65
        timelineScroll.contentView.scroll(to:.zero); timelineScroll.reflectScrolledClipView(timelineScroll.contentView)
        overlay.videoSize=CGSize(width:16,height:9); overlay.hitBoxes=[]
        languageChoice.selectedSegment=0
        generateButton.title=L("生成字幕")
        updatePlayButton(playing:false)
        for field in [startField,endField,sizeField,widthField,outlineField,xField,yField] { field.stringValue="" }
        fontChoice.selectItem(at:0); alignmentChoice.selectedSegment=1
        textColor.color = .white; outlineColor.color = .black; backgroundColor.color = .clear
        backgroundEnabled.state = .off; readabilityEnabled.state = .off
        styleTraits.setSelected(false,forSegment:0); styleTraits.setSelected(false,forSegment:1); effectChoice.selectItem(at:0)
        refresh(); refreshInspector(); statusLabel.stringValue=L("新工程 · 请导入视频")
    }
    @objc func chooseProject() {
        guard !busy else { return }
        let panel=NSOpenPanel(); panel.allowedContentTypes=[UTType(exportedAs:"local.videoediteur.project",conformingTo:.json)]; panel.allowsMultipleSelection=false
        if panel.runModal() == .OK,let url=panel.url { openProject(url) }
    }
    func openProject(_ url: URL) {
        guard !busy else { return }
        do { let loaded=try Project.read(url); archiveCurrentProject(); timeline.subtitleTracksRequested=false; project=loaded; projectURL=url; UserDefaults.standard.set(url.path,forKey:"projectURL"); UserDefaults.standard.removeObject(forKey:"pendingJob"); selected=nil; selectedSplitMark=nil; timeline.selectedSplitMark=nil; retryDirectory=nil; history.removeAllActions(); attachProjectVideo() } catch { showError(error) }
    }
    func attachProjectVideo() {
        if project.videoClips != nil || !project.music.isEmpty || project.isVideoMuted || project.isVideoHidden { restoreEditedProject(); return }
        let url=URL(fileURLWithPath:project.videoPath)
        if FileManager.default.fileExists(atPath:url.path) { loadVideo(url,preservingProject:true) }
        else {
            refresh(); let alert=NSAlert(); alert.messageText=L("找不到原视频"); alert.informativeText=L("字幕和样式已保留，请重新定位：\n{0}", [String(describing: url.path)]); alert.addButton(withTitle:L("重新定位")); alert.addButton(withTitle:L("稍后"))
            if alert.runModal() == .alertFirstButtonReturn { let panel=NSOpenPanel(); panel.allowedContentTypes=[.movie]; if panel.runModal() == .OK,let new=panel.url { loadVideo(new,preservingProject:true) } }
        }
    }
    func setBusy(_ value: Bool, indeterminate: Bool = true) {
        busy=value; cancelButton.isHidden = !value; progress.isHidden = !value; progress.isIndeterminate=indeterminate
        if value && indeterminate { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
        refresh(); refreshInspector()
    }
    struct GenerationOptions {
        var languages: GenerationLanguages
        var filesOnly: Bool
        /// Lines of a lyrics text file to place on the timeline using the transcription times.
        var lyrics: [String]? = nil
        /// Read subtitles already in the picture from this region instead of transcribing speech.
        var picture: PictureRegion? = nil
    }
    func chooseGenerationLanguages() -> GenerationOptions? {
        let alert=NSAlert(); alert.messageText=L("生成字幕")
        alert.informativeText=L("选择视频语言和目标语言；相同语言只生成转写字幕。")
        final class Box: NSView { override var isFlipped: Bool { true } }
        let box=Box(frame:NSRect(x:0,y:0,width:480,height:176))
        let mode=ActionPopUp(frame:NSRect(x:140,y:0,width:340,height:28),items:[L("视频中的语音（转写）"),L("画面中已有的字幕（文字识别）")]) {}
        mode.identifier=NSUserInterfaceItemIdentifier("generateSource")
        let source=NSPopUpButton(frame:NSRect(x:140,y:40,width:340,height:28))
        let target=NSPopUpButton(frame:NSRect(x:140,y:80,width:340,height:28))
        let sources: [Language]=[.fr,.en], targets: [Language]=[.zh,.en,.fr]
        source.addItems(withTitles:sources.map(\.title)); target.addItems(withTitles:targets.map(\.title))
        let defaults=project.generationLanguages ?? GenerationLanguages()
        source.selectItem(at:sources.firstIndex(of:defaults.source) ?? 0); target.selectItem(at:targets.firstIndex(of:defaults.target) ?? 0)
        for (title,y) in [(L("字幕来源"),2.0),(L("视频语言"),42.0),(L("目标语言"),82.0)] {
            let text=label(title,size:12); text.frame=NSRect(x:0,y:y,width:135,height:24); box.addSubview(text)
        }
        let filesOnly=NSButton(checkboxWithTitle:L("仅生成 SRT 字幕文件（不添加到视频）"),target:nil,action:nil)
        filesOnly.identifier=NSUserInterfaceItemIdentifier("generateSRTOnly")
        filesOnly.state = .off; filesOnly.frame=NSRect(x:0,y:124,width:480,height:28)
        // On-screen subtitles: drag on the picture at the playhead to frame where they are.
        let picker=RegionPicker(frame:NSRect(x:0,y:120,width:480,height:270),region:PictureSubtitleSettings.region ?? .default)
        let note=label(L("在画面上拖动鼠标框选字幕所在区域；本机文字识别，画面不上传"),size:11,color:muted); note.frame=NSRect(x:0,y:394,width:480,height:30); note.maximumNumberOfLines=2; note.lineBreakMode = .byWordWrapping; note.cell?.wraps=true
        let reset=ActionButton(L("恢复默认（下方 20%）")) { [weak picker] in picker?.reset() }; reset.frame=NSRect(x:0,y:426,width:220,height:28)
        box.addSubview(mode); box.addSubview(filesOnly); box.addSubview(source); box.addSubview(target)
        for v in [picker,note,reset] as [NSView] { box.addSubview(v) }
        func update() {
            let picture=mode.indexOfSelectedItem == 1
            for v in [picker,note,reset] as [NSView] { v.isHidden = !picture }
            filesOnly.isHidden=picture
            box.setFrameSize(NSSize(width:480,height:picture ? 460 : 156))
            alert.layout()
        }
        mode.actionBlock=update
        mode.selectItem(at:PictureSubtitleSettings.enabled ? 1 : 0)
        alert.accessoryView=box; update()
        let frameTime=current, snapshot=project
        DispatchQueue.global(qos:.userInitiated).async { [weak picker] in
            let image=ScreenOCR.previewFrame(project:snapshot,time:frameTime)
            DispatchQueue.main.async {
                guard let picker else { return }
                if let image { picker.image=image; picker.window?.invalidateCursorRects(for:picker) }
                else { note.stringValue=L("无法读取画面，使用默认区域")+" · "+L("在画面上拖动鼠标框选字幕所在区域") }
            }
        }
        alert.addButton(withTitle:L("生成")); alert.addButton(withTitle:L("取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let picture=mode.indexOfSelectedItem == 1
        PictureSubtitleSettings.enabled=picture
        if picture { PictureSubtitleSettings.region=picker.region }
        return GenerationOptions(languages:GenerationLanguages(source:sources[source.indexOfSelectedItem],target:targets[target.indexOfSelectedItem]),
                                 filesOnly:!picture && filesOnly.state == .on,picture:picture ? picker.region : nil)
    }
    func generate() {
        guard !busy else { return }
        guard hasTimelineMedia else { return }
        guard let options=project.isAudioOnly ? chooseAudioLanguage() : chooseGenerationLanguages() else { return }
        if options.filesOnly { generateSubtitleFiles(languages:options.languages); return }
        startGeneration(options,interactive:true)
    }
    /// Runs subtitle generation (speech, or on-screen subtitles when `options.picture` is set). Interactive runs ask
    /// before replacing subtitles and show errors; AI/MCP runs replace directly and report through `done`.
    func startGeneration(_ options: GenerationOptions, interactive: Bool, done: ((Result<String,Error>)->Void)? = nil) {
        let languages=options.languages, picture=options.picture
        let cachedLanguages=retryDirectory.flatMap { try? Data(contentsOf:$0.appendingPathComponent("languages.json")) }.flatMap { try? JSONDecoder().decode(GenerationLanguages.self,from:$0) } ?? GenerationLanguages()
        var retry=languages == cachedLanguages ? retryDirectory : nil
        // A checkpoint is reused only for the same source: speech, or the same on-screen region.
        if let folder=retry, (try? String(contentsOf:folder.appendingPathComponent("picture.txt"),encoding:.utf8)) != picture?.key { retry=nil }
        if interactive, retry == nil, project.cues.contains(where: { $0.trackID == nil }) {
            let alert=NSAlert(); alert.messageText=L("重新生成将替换现有字幕"); alert.informativeText=L("人工修改的字幕将被替换，完成后可通过撤销恢复。"); alert.addButton(withTitle:L("重新生成")); alert.addButton(withTitle:L("取消"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        do {
            if picture != nil { try ToolSettings.current.validateRecognition(translate:languages.source != languages.target) } else { try ToolSettings.current.validate() }
        } catch { if interactive { showError(error) }; done?(.failure(error)); return }
        let original=project, job=GenerationJob(directory:retry ?? supportDirectory.appendingPathComponent("Jobs/\(UUID().uuidString)"),languages:languages)
        let textTopFile=job.directory.appendingPathComponent("text-top.txt")
        if let picture {
            try? FileManager.default.createDirectory(at:job.directory,withIntermediateDirectories:true)
            try? picture.key.write(to:job.directory.appendingPathComponent("picture.txt"),atomically:true,encoding:.utf8)
            job.recognizer={ [runner=job.runner] status in
                let scan=try ScreenOCR.recognise(project:original,language:languages.source,region:picture,isCancelled:{ runner.isCancelled },status:status)
                if let top=scan.textTop { try? String(top).write(to:textTopFile,atomically:true,encoding:.utf8) }
                return scan.cues
            }
        }
        let hadTarget=original.cues.contains { $0.trackID == nil && $0.language == languages.target }
        var generated=project; generated.generationLanguages=languages; generated.restoreSubtitleLanguages([languages.source,languages.target])
        for language in [languages.source,languages.target] { generated.setVisible(true,for:language) }
        if languages.source != .zh && languages.target != .zh && languages.source != languages.target {
            let cue=Cue(language:languages.target,start:0,end:1,text:"")
            if generated.style(for:cue) == SubtitleStyle.standard(languages.target) {
                var style=generated.style(for:cue); style.y=0.075; generated.applyStyle(style,to:languages.target)
            }
        }
        let generationProject=generated
        project=generated
        timeline.subtitleTracksRequested=true
        generation=job; retryDirectory=job.directory; UserDefaults.standard.set(job.directory.path,forKey:"pendingJob"); player.pause(); setBusy(true)
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            do {
                // On-screen subtitles read the picture; speech needs the edited audio.
                let transcriptionInput=picture != nil ? URL(fileURLWithPath:original.videoPath) : (try self?.prepareTranscriptionInput(project:original,job:job) ?? URL(fileURLWithPath:original.videoPath))
                let transcribed=try job.run(video:transcriptionInput,duration:original.duration,status:{ message in DispatchQueue.main.async { self?.statusLabel.stringValue=message } },partial:{ cues in DispatchQueue.main.async { guard let self, self.generation === job else { return }; self.project=generationProject; self.project.cues=cues+original.cues.filter{$0.trackID != nil}; self.selected=nil; self.refresh(); self.scheduleSave() } })
                let result=options.lyrics.map { LyricAligner.align(lines:$0,transcription:transcribed,language:languages.source,lower:original.music.map(\.start).min() ?? 0,upper:original.duration) } ?? transcribed
                if options.lyrics != nil,result.isEmpty { throw SubtitleError.invalid(L("歌词文本无法放到时间轴")) }
                let textTop=(try? String(contentsOf:textTopFile,encoding:.utf8)).flatMap(Double.init)
                DispatchQueue.main.async {
                    guard let self, self.generation === job else { return }; self.project=original; var next=generationProject; next.cues=result+original.cues.filter{$0.trackID != nil}
                    if picture != nil { next.placeScreenTranslation(languages,textTop:textTop,hadTarget:hadTarget) }
                    self.commit(next,name:picture != nil ? L("识别画面字幕") : L("生成字幕"))
                    let message=(options.lyrics.map { L("已按歌词文本放置 {0} / {1} 行", [String(result.count), String($0.count)]) } ?? L("字幕已生成 · {0} 条", [String(result.count)]))+(job.skippedTranslations>0 ? " · "+L("{0} 条未返回译文，已跳过", [String(job.skippedTranslations)]) : "")
                    self.generation=nil; self.retryDirectory=nil; UserDefaults.standard.removeObject(forKey:"pendingJob"); self.generateButton.title=L("生成字幕"); self.setBusy(false); self.statusLabel.stringValue=message; self.persistNow()
                    if let first=result.first { self.select(first.id) }
                    done?(.success(message))
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self, self.generation === job else { return }
                    let partial=self.project; self.project=original; self.commit(partial,name:L("生成部分字幕"))
                    self.generation=nil; self.setBusy(false); self.generateButton.title=L("继续字幕生成"); self.statusLabel.stringValue=L("生成已停止 · 已保留完成的字幕，可继续重试")
                    self.persistNow(); if interactive && !job.runner.isCancelled { self.showError(error) }
                    done?(.failure(error))
                }
            }
        }
    }
    func exportVideo() {
        guard !busy else { return }
        if project.isAudioOnly { exportLyrics(); return }
        guard !project.videoPath.isEmpty else { return }
        guard let choice=chooseExport() else { return }
        switch choice {
        case .subtitlesOnly:
            exportSubtitleFilesOnly(); return
        case let .splitVideos(color,subtitleFiles):
            presentSplitExportDialog(preferredColor:color,preferredSubtitles:subtitleFiles); return
        case let .video(color,subtitleFiles):
            let panel=NSSavePanel(); panel.allowedContentTypes=[.mpeg4Movie]; panel.nameFieldStringValue=URL(fileURLWithPath:project.videoPath).deletingPathExtension().lastPathComponent+"-subtitles.mp4"
            panel.directoryURL=videoOutputDirectory
            guard panel.runModal() == .OK,let url=panel.url else { return }
            UserDefaults.standard.set(url.deletingLastPathComponent().path,forKey:"editor.videoOutputDirectory")
            let snapshot=project, job=VideoExporter(); exporter=job; setBusy(true,indeterminate:false); progress.doubleValue=0; statusLabel.stringValue=L("正在导出 {0}…", [String(describing: color.title)])
            DispatchQueue.global(qos:.userInitiated).async { [weak self] in
                do {
                    var last=Date.distantPast
                    try job.run(project:snapshot,destination:url,color:color) { value in
                        if Date().timeIntervalSince(last)>0.15 || value == 1 { last=Date(); DispatchQueue.main.async { self?.progress.doubleValue=value; self?.statusLabel.stringValue=L("正在导出 · {0}%", [String(describing: Int(value*100))]) } }
                    }
                    let srt=subtitleFiles ? try EditorController.writeSubtitleFiles(project:snapshot,besides:url) : []
                    DispatchQueue.main.async { self?.exporter=nil; self?.setBusy(false); self?.statusLabel.stringValue=L("导出完成：{0}", [String(describing: url.lastPathComponent)])+(srt.isEmpty ? "" : " · "+L("字幕文件：{0}",[srt.map(\.lastPathComponent).joined(separator:"、")])); NSWorkspace.shared.activateFileViewerSelecting([url]+srt) }
                } catch { DispatchQueue.main.async { self?.exporter=nil; self?.setBusy(false); self?.statusLabel.stringValue=error.localizedDescription; self?.showError(error) } }
            }
        }
    }
    @objc func showSettings() {
        let alert=NSAlert(); alert.messageText=L("本机工具设置"); alert.informativeText=L("复用本机 Codex 或 Claude 登录。转写在本机进行，字幕文本发送到所选模型翻译，两者都使用 Skill 目录中的 SubtitleSkill；首次转写可能下载模型。")
        let box=NSView(frame:NSRect(x:0,y:0,width:530,height:317)); let settings=ToolSettings.current
        let languageTitle=label(L("界面语言"),size:12); languageTitle.frame=NSRect(x:0,y:244,width:150,height:24); box.addSubview(languageTitle)
        let language=NSPopUpButton(frame:NSRect(x:155,y:242,width:230,height:28)); language.addItems(withTitles:["中文", "English"])
        language.selectItem(at:InterfaceLanguage.preferred == .zh ? 0 : 1); box.addSubview(language)
        var fields: [NSTextField]=[]
        for (i,pair) in [("ffmpeg",settings.ffmpeg),("Python",settings.python),(L("Skill 目录"),settings.skill)].enumerated() {
            let y=170-i*48, l=label(pair.0,size:11,color:muted); l.frame=NSRect(x:0,y:y+25,width:520,height:17); box.addSubview(l)
            let f=NSTextField(string:pair.1); f.frame=NSRect(x:0,y:y,width:525,height:24); box.addSubview(f); fields.append(f)
        }
        // The translation model, its path and the Claude model are chosen in AI Account.
        for subview in box.subviews { subview.frame.origin.y += 37 }
        var localDirectory=UserDefaults.standard.string(forKey:"editor.localLibraryDirectory")
        let directoryLabel=label(L("本地素材库（递归扫描视频）"),size:11,color:muted)
        directoryLabel.frame=NSRect(x:0,y:57,width:530,height:20); box.addSubview(directoryLabel)
        let directoryField=NSTextField(labelWithString:localDirectory ?? L("未选择目录"))
        directoryField.lineBreakMode = .byTruncatingMiddle; directoryField.frame=NSRect(x:0,y:22,width:390,height:24); box.addSubview(directoryField)
        let choose=ActionButton(L("选择目录"),action:{
            let panel=NSOpenPanel(); panel.canChooseDirectories=true; panel.canChooseFiles=false; panel.allowsMultipleSelection=false
            if panel.runModal() == .OK,let url=panel.url { localDirectory=url.path; directoryField.stringValue=url.path }
        })
        choose.frame=NSRect(x:400,y:20,width:125,height:28); box.addSubview(choose)
        alert.accessoryView=box; alert.addButton(withTitle:L("保存并检查")); alert.addButton(withTitle:L("取消"))
        if alert.runModal() == .alertFirstButtonReturn {
            if let localDirectory { UserDefaults.standard.set(localDirectory,forKey:"editor.localLibraryDirectory"); reloadLocalLibrary() }
            let chosen: InterfaceLanguage=language.indexOfSelectedItem == 0 ? .zh : .en
            var s=ToolSettings.current; s.ffmpeg=fields[0].stringValue; s.python=fields[1].stringValue; s.skill=fields[2].stringValue; ToolSettings.current=s
            do { try s.validate(); statusLabel.stringValue=L("工具路径检查通过") } catch { showError(error) }
            if chosen != InterfaceLanguage.current { switchInterfaceLanguage(chosen) }
        }
    }
    @objc func undoAction() { guard !busy else { return }; history.undo() }
    @objc func redoAction() { guard !busy else { return }; history.redo() }
}
