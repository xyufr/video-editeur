import AppKit
import SubtitleCore

/// "Find a moment": type what you are looking for (things in the picture, on-screen text, or words in the
/// subtitles); results list timeline moments, clicking one moves the playhead there and selects the clip.
final class FootageSearchPanel: NSPanel, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    weak var editor: EditorController?
    let field=NSSearchField()
    let status=NSTextField(labelWithString:"")
    let table=NSTableView()
    var hits: [FootageHit]=[]
    private var pendingSearch: DispatchWorkItem?
    private var searchGeneration=0
    private var clipNameByID: [UUID:String]=[:]
    private static let kindIcons: [FootageHit.Kind:NSImage?]=[
        .visual: NSImage(systemSymbolName:"eye",accessibilityDescription:L("画面")),
        .onScreenText: NSImage(systemSymbolName:"textformat",accessibilityDescription:L("画面文字")),
        .speech: NSImage(systemSymbolName:"quote.bubble",accessibilityDescription:L("字幕"))
    ]

    init(editor: EditorController) {
        self.editor=editor
        super.init(contentRect:NSRect(x:0,y:0,width:440,height:420),styleMask:[.titled,.closable,.resizable,.utilityWindow],backing:.buffered,defer:true)
        title=L("查找画面"); isFloatingPanel=true; hidesOnDeactivate=true; isReleasedWhenClosed=false
        minSize=NSSize(width:360,height:260)
        let root=NSView(); contentView=root
        field.placeholderString=L("例如：海边日落、狗、人、BONJOUR、某句台词")
        field.delegate=self; field.sendsSearchStringImmediately=false; field.sendsWholeSearchString=false
        field.target=self; field.action=#selector(searchNow); field.setAccessibilityLabel(L("查找画面"))
        status.font = .systemFont(ofSize:11); status.textColor = .secondaryLabelColor; status.lineBreakMode = .byTruncatingTail
        let column=NSTableColumn(identifier:NSUserInterfaceItemIdentifier("hit")); column.resizingMask = .autoresizingMask
        table.addTableColumn(column); table.headerView=nil; table.rowHeight=38; table.usesAlternatingRowBackgroundColors=true
        table.dataSource=self; table.delegate=self; table.target=self; table.action=#selector(open); table.setAccessibilityLabel(L("查找结果"))
        let scroll=NSScrollView(); scroll.documentView=table; scroll.hasVerticalScroller=true; scroll.borderType = .bezelBorder
        let reanalyze=NSButton(title:L("重新分析画面"),target:self,action:#selector(reanalyze)); reanalyze.bezelStyle = .rounded; reanalyze.controlSize = .small
        reanalyze.toolTip=L("忽略缓存，重新分析工程中所有视频的画面")
        reanalyze.setContentHuggingPriority(.required,for:.horizontal); reanalyze.setContentCompressionResistancePriority(.required,for:.horizontal)
        status.setContentHuggingPriority(.defaultLow,for:.horizontal); status.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        for v in [field,status,scroll,reanalyze] as [NSView] { v.translatesAutoresizingMaskIntoConstraints=false; root.addSubview(v) }
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo:root.topAnchor,constant:12),
            field.leadingAnchor.constraint(equalTo:root.leadingAnchor,constant:12),
            field.trailingAnchor.constraint(equalTo:root.trailingAnchor,constant:-12),
            scroll.topAnchor.constraint(equalTo:field.bottomAnchor,constant:8),
            scroll.leadingAnchor.constraint(equalTo:field.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo:field.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo:status.topAnchor,constant:-8),
            status.leadingAnchor.constraint(equalTo:field.leadingAnchor),
            status.trailingAnchor.constraint(equalTo:reanalyze.leadingAnchor,constant:-8),
            status.centerYAnchor.constraint(equalTo:reanalyze.centerYAnchor),
            reanalyze.trailingAnchor.constraint(equalTo:field.trailingAnchor),
            reanalyze.bottomAnchor.constraint(equalTo:root.bottomAnchor,constant:-10)
        ])
        initialFirstResponder=field
    }

    override func close() { super.close(); pendingSearch?.cancel(); searchGeneration &+= 1; editor?.timeline.searchHits=[] }
    func controlTextDidChange(_ obj: Notification) { scheduleSearch() }
    func scheduleSearch(delay: TimeInterval=0.25) {
        pendingSearch?.cancel()
        let work=DispatchWorkItem { [weak self] in self?.searchNow() }
        pendingSearch=work; DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:work)
    }
    @objc func searchNow() {
        pendingSearch?.cancel(); pendingSearch=nil
        searchGeneration &+= 1
        let generation=searchGeneration
        guard let editor else { return }
        let text=field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        if text.isEmpty {
            hits=[]; clipNameByID=[:]
            table.reloadData(); editor.timeline.searchHits=[]
            updateStatus(nil)
            return
        }
        let project=editor.project
        let indexes=FootageIndexer.shared.snapshot()
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let found=FootageSearch.search(FootageIndexer.query(text),project:project,indexes:indexes)
            let names=Dictionary(uniqueKeysWithValues:project.allClips.map { ($0.id,"  ·  "+URL(fileURLWithPath:$0.path).lastPathComponent) })
            DispatchQueue.main.async {
                guard let self,self.searchGeneration == generation,let editor=self.editor else { return }
                self.hits=found
                self.clipNameByID=names
                self.table.reloadData(); editor.timeline.searchHits=found
                self.updateStatus(nil)
            }
        }
    }
    func updateStatus(_ progress: FootageIndexer.Progress?) {
        guard let editor else { return }
        let paths=Set(editor.project.allClips.map(\.path)),ready=FootageIndexer.shared.snapshot().filter { paths.contains($0.key) }
        var parts: [String]=[]
        if !field.stringValue.isEmpty { parts.append(L("{0} 个结果",[String(hits.count)])) }
        if let progress {
            parts.append(L("正在分析画面 {0} · {1}%{2}",[URL(fileURLWithPath:progress.path).lastPathComponent,String(progress.done*100/max(1,progress.total)),
                                                       progress.filesLeft>0 ? L("（另有 {0} 个视频）",[String(progress.filesLeft)]) : ""]))
        } else if paths.isEmpty { parts.append(L("工程中没有视频，只能查找字幕")) }
        else { parts.append(L("已分析 {0}/{1} 个视频",[String(ready.count),String(paths.count)])) }
        status.stringValue=parts.joined(separator:" · ")
    }
    @objc func reanalyze() {
        guard let editor else { return }
        FootageIndexer.shared.prepare(paths:editor.project.allClips.map(\.path),force:true); searchNow()
    }
    @objc func open() {
        guard let editor,table.clickedRow >= 0 || table.selectedRow >= 0 else { return }
        let hit=hits[table.clickedRow >= 0 ? table.clickedRow : table.selectedRow]
        if let id=hit.clipID,editor.project.allClips.contains(where:{ $0.id == id }) { editor.selectVideoClip(id,seek:false) }
        editor.pauseForEditing(); editor.seek(hit.start)
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76,firstResponder === table { open(); return }
        super.keyDown(with:event)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { hits.count }
    func tableView(_ tableView: NSTableView,viewFor tableColumn: NSTableColumn?,row: Int) -> NSView? {
        let hit=hits[row]
        let cell=tableView.makeView(withIdentifier:NSUserInterfaceItemIdentifier("hitCell"),owner:self) as? NSTableCellView ?? {
            let c=NSTableCellView(); c.identifier=NSUserInterfaceItemIdentifier("hitCell")
            let icon=NSImageView(); let text=NSTextField(labelWithString:""); text.lineBreakMode = .byTruncatingTail; text.maximumNumberOfLines=2
            for v in [icon,text] as [NSView] { v.translatesAutoresizingMaskIntoConstraints=false; c.addSubview(v) }
            NSLayoutConstraint.activate([icon.leadingAnchor.constraint(equalTo:c.leadingAnchor,constant:4),icon.centerYAnchor.constraint(equalTo:c.centerYAnchor),
                                         icon.widthAnchor.constraint(equalToConstant:18),text.leadingAnchor.constraint(equalTo:icon.trailingAnchor,constant:6),
                                         text.trailingAnchor.constraint(equalTo:c.trailingAnchor,constant:-4),text.centerYAnchor.constraint(equalTo:c.centerYAnchor)])
            c.imageView=icon; c.textField=text; return c
        }()
        let kind: String
        switch hit.kind {
        case .visual: kind=L("画面")
        case .onScreenText: kind=L("画面文字")
        case .speech: kind=L("字幕")
        }
        cell.imageView?.image=Self.kindIcons[hit.kind] ?? nil
        func time(_ ms: Int64) -> String { String(format:"%02lld:%02lld.%lld",ms/60000,(ms/1000)%60,(ms%1000)/100) }
        let clip=hit.clipID.flatMap { clipNameByID[$0] } ?? ""
        let line=NSMutableAttributedString(string:"\(time(hit.start))–\(time(hit.end))  \(kind)\(clip)\n",attributes:[.font:NSFont.monospacedDigitSystemFont(ofSize:11,weight:.medium),.foregroundColor:NSColor.labelColor])
        line.append(NSAttributedString(string:hit.detail,attributes:[.font:NSFont.systemFont(ofSize:11),.foregroundColor:NSColor.secondaryLabelColor]))
        cell.textField?.attributedStringValue=line
        return cell
    }
}

private var footagePanel: FootageSearchPanel?

extension EditorController {
    /// AI › Find a Moment… (⌘F): opens the search panel and analyses footage that is not analysed yet.
    @objc func showFootageSearch() {
        let panel=footagePanel ?? FootageSearchPanel(editor:self)
        footagePanel=panel
        let queued=prepareFootage()
        if !panel.isVisible,let window=view.window {
            let frame=window.frame
            panel.setFrameTopLeftPoint(NSPoint(x:frame.maxX-panel.frame.width-24,y:frame.maxY-80))
        }
        panel.makeKeyAndOrderFront(nil); panel.makeFirstResponder(panel.field)
        panel.searchNow()
        if queued>0 { statusLabel.stringValue=L("正在本机分析 {0} 个视频的画面（Apple Vision，不上传）…",[String(queued)]) }
    }
    /// AI › Analyse Footage: analyses all project videos in the background (cached afterwards).
    @objc func analyzeFootage() {
        let queued=prepareFootage()
        statusLabel.stringValue=queued>0 ? L("正在本机分析 {0} 个视频的画面（Apple Vision，不上传）…",[String(queued)]) : L("所有视频的画面都已分析")
    }
    /// Starts analysing the project's videos that have no cached analysis; progress goes to the panel or status bar.
    @discardableResult func prepareFootage() -> Int {
        FootageIndexer.shared.onProgress={ [weak self] progress in
            guard let self else { return }
            if let panel=footagePanel,panel.isVisible {
                panel.updateStatus(progress)
                if !panel.field.stringValue.isEmpty { panel.scheduleSearch(delay:progress == nil ? 0 : 0.6) }
            } else { self.footageIndexChanged(progress) }
        }
        return FootageIndexer.shared.prepare(paths:project.allClips.map(\.path))
    }
    func footageIndexChanged(_ progress: FootageIndexer.Progress?) {
        if let progress { statusLabel.stringValue=L("正在分析画面 {0} · {1}%{2}",[URL(fileURLWithPath:progress.path).lastPathComponent,String(progress.done*100/max(1,progress.total)),progress.filesLeft>0 ? L("（另有 {0} 个视频）",[String(progress.filesLeft)]) : ""]) }
        else if !FootageIndexer.shared.isAnalyzing() { statusLabel.stringValue=L("画面分析完成，可用 ⌘F 查找画面") }
    }
    /// Timeline edits move moments; refresh visible results.
    func footageSearchProjectChanged() {
        guard let panel=footagePanel else { return }
        if panel.isVisible { panel.scheduleSearch() } else if !timeline.searchHits.isEmpty { timeline.searchHits=[] }
    }
    func closeFootageSearch() { footagePanel?.orderOut(nil); timeline.searchHits=[] }
}
