import AppKit
import SubtitleCore
import UniformTypeIdentifiers

let mediaClipDragType=NSPasteboard.PasteboardType("local.videoediteur.media-clip")

final class MediaCard: NSButton, NSDraggingSource {
    override var isFlipped: Bool { false }
    var thumbnail: NSImage? { didSet { if thumbnail !== oldValue { needsDisplay=true } } }
    var fileURL: URL?
    var isAdded=true
    var filename=""
    var duration=""
    var isMusic=false
    var picked=false { didSet { if picked != oldValue { needsDisplay=true } } }
    var doubleClick: (()->Void)?
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { context == .withinApplication ? .copy : [] }
    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        if isMusic { super.mouseDown(with:event); if event.clickCount == 2 { doubleClick?() }; return }
        guard let window else { return }
        let origin=convert(event.locationInWindow,from:nil)
        while let next=window.nextEvent(matching:[.leftMouseDragged,.leftMouseUp]) {
            let point=convert(next.locationInWindow,from:nil)
            if next.type == .leftMouseUp {
                if bounds.contains(point) { sendAction(action,to:target); if event.clickCount == 2 { doubleClick?() } }
                return
            }
            if hypot(point.x-origin.x,point.y-origin.y)>4,let id=identifier?.rawValue {
                let item=NSPasteboardItem(); item.setString(id,forType:mediaClipDragType)
                let dragging=NSDraggingItem(pasteboardWriter:fileURL.map { $0 as NSURL as NSPasteboardWriting } ?? item)
                dragging.setDraggingFrame(bounds,contents:thumbnail ?? NSImage(systemSymbolName:"film",accessibilityDescription:nil)!)
                beginDraggingSession(with:[dragging],event:next,source:self); return
            }
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        let box=CGRect(x:1,y:22,width:bounds.width-2,height:bounds.height-24)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect:box,xRadius:5,yRadius:5).addClip()
        NSColor(white:0.07,alpha:1).setFill(); box.fill()
        if let image=thumbnail {
            let scale=min(box.width/image.size.width,box.height/image.size.height)
            let size=NSSize(width:image.size.width*scale,height:image.size.height*scale)
            image.draw(in:CGRect(x:box.midX-size.width/2,y:box.midY-size.height/2,width:size.width,height:size.height),from:.zero,operation:.sourceOver,fraction:isEnabled ? 1 : 0.5)
        } else {
            let p=Theme.palette
            Theme.mix(p.timeline,p.accent,0.12).setFill(); box.fill()
            if let icon=NSImage(systemSymbolName:isMusic ? "music.note" : "film",accessibilityDescription:nil) {
                let tinted=NSImage(size:icon.size,flipped:false) { rect in
                    icon.draw(in:rect); p.accent.setFill(); rect.fill(using:.sourceAtop); return true
                }
                tinted.draw(in:CGRect(x:box.midX-11,y:box.midY-11,width:22,height:22))
            }
        }
        func badge(_ value: String, right: Bool) {
            let attrs: [NSAttributedString.Key:Any]=[.font:NSFont.monospacedDigitSystemFont(ofSize:9,weight:.medium),.foregroundColor:NSColor.white]
            let width=min(box.width,(value as NSString).size(withAttributes:attrs).width+6)
            let r=CGRect(x:right ? box.maxX-width-4 : box.minX+4,y:right ? box.minY+4 : box.maxY-19,width:width,height:15)
            NSColor.black.withAlphaComponent(0.72).setFill(); NSBezierPath(roundedRect:r,xRadius:4,yRadius:4).fill()
            (value as NSString).draw(in:r.insetBy(dx:3,dy:1),withAttributes:attrs)
        }
        if isAdded { badge(L("已添加"),right:false) }; badge(duration,right:true)
        NSGraphicsContext.restoreGraphicsState()
        if picked {
            accent.setStroke(); let outline=NSBezierPath(roundedRect:box.insetBy(dx:1,dy:1),xRadius:5,yRadius:5); outline.lineWidth=2; outline.stroke()
        }
        let paragraph=NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
        (filename as NSString).draw(in:CGRect(x:2,y:1,width:bounds.width-4,height:18),withAttributes:[.font:NSFont.systemFont(ofSize:11),.foregroundColor:picked ? themeText : muted,.paragraphStyle:paragraph])
    }
}
/// Shared validation for Finder file drops in the library and timeline.
func mediaFileURLs(from pasteboard: NSPasteboard) -> [URL] {
    let urls=(pasteboard.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL]) ?? []
    guard !urls.isEmpty,urls.allSatisfy({ url in
        var isDirectory: ObjCBool=false
        guard FileManager.default.fileExists(atPath:url.path,isDirectory:&isDirectory), !isDirectory.boolValue,
              let type=try? url.resourceValues(forKeys:[.contentTypeKey]).contentType else { return false }
        return type.conforms(to:.movie) || type.conforms(to:.audio)
    }) else { return [] }
    return urls
}

final class MediaGridView: NSView {
    var canDrop: (([URL])->Bool)?
    var dropFiles: (([URL])->Bool)?
    private var dropHighlighted=false { didSet { needsDisplay=true } }
    override init(frame: NSRect) { super.init(frame:frame); registerForDraggedTypes([.fileURL]) }
    required init?(coder: NSCoder) { super.init(coder:coder); registerForDraggedTypes([.fileURL]) }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls=mediaFileURLs(from:sender.draggingPasteboard)
        dropHighlighted = !urls.isEmpty && (canDrop?(urls) ?? false)
        return dropHighlighted ? .copy : []
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { dropHighlighted=false }
    override func draggingEnded(_ sender: NSDraggingInfo) { dropHighlighted=false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { dropHighlighted=false }
        let urls=mediaFileURLs(from:sender.draggingPasteboard)
        guard !urls.isEmpty,canDrop?(urls) == true else { return false }
        return dropFiles?(urls) ?? false
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if dropHighlighted {
            accent.withAlphaComponent(0.12).setFill(); visibleRect.fill()
            accent.setStroke(); let border=NSBezierPath(roundedRect:visibleRect.insetBy(dx:2,dy:2),xRadius:6,yRadius:6); border.lineWidth=2; border.stroke()
        }
    }

    override var isFlipped: Bool { true }
    var cards: [MediaCard]=[]
    func arrange(width: CGFloat, minimumHeight: CGFloat) {
        for placeholder in subviews.compactMap({$0 as? PanelPlaceholder}) {
            placeholder.frame=CGRect(x:0,y:0,width:width,height:minimumHeight)
        }
        let columns=max(1,Int((width+10)/118)),gap: CGFloat=10
        let cardWidth=max(1,(width-CGFloat(columns-1)*gap)/CGFloat(columns))
        let cardHeight=cardWidth*0.6+24
        for (i,card) in cards.enumerated() {
            card.frame=CGRect(x:CGFloat(i%columns)*(cardWidth+gap),y:CGFloat(i/columns)*(cardHeight+10),width:cardWidth,height:cardHeight)
        }
        frame=CGRect(x:0,y:0,width:width,height:max(minimumHeight,CGFloat((cards.count+columns-1)/columns)*(cardHeight+10)))
    }
}
enum MediaGridSignature: Equatable {
    struct ProjectItem: Equatable {
        let id: UUID
        let path: String
        let duration: Int64
        let isMusic: Bool
    }
    struct LocalItem: Equatable {
        let path: String
        let duration: Int64
        let isAdded: Bool
    }
    case project(items: [ProjectItem], searching: Bool, busy: Bool)
    case local(items: [LocalItem], message: String, busy: Bool)
}
extension EditorController {
    @objc func mediaSearchChanged(_ sender: NSSearchField) { refreshMediaGrid() }
    @objc func mediaCardClicked(_ sender: MediaCard) {
        guard !busy,let raw=sender.identifier?.rawValue,let id=UUID(uuidString:raw) else { return }
        if sender.isMusic { selectMusicClip(id) } else { selectVideoClip(id) }
        updateMediaGridSelection()
    }
    func updateMediaGridSelection() {
        if showsLocalLibrary { for card in mediaGrid.cards { card.picked=card.fileURL == selectedLocalVideo }; return }
        for card in mediaGrid.cards { card.picked=card.identifier?.rawValue == (card.isMusic ? selectedMusic : selectedClip)?.uuidString }
    }
    func refreshMediaGrid() {
        guard showsGrid else { return }
        if showsLocalLibrary { refreshLocalLibraryGrid(); return }
        let query=mediaSearch.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        let entries=project.allClips.map { MediaGridSignature.ProjectItem(id:$0.id,path:$0.path,duration:$0.duration,isMusic:false) } + project.music.map { MediaGridSignature.ProjectItem(id:$0.id,path:$0.path,duration:$0.duration,isMusic:true) }
        let filtered=entries.filter { query.isEmpty || URL(fileURLWithPath:$0.path).lastPathComponent.localizedCaseInsensitiveContains(query) }
        let signature=MediaGridSignature.project(items:filtered,searching:!query.isEmpty,busy:busy)
        if mediaGridSignature == signature {
            updateMediaGridSelection()
            return
        }
        mediaGridSignature=signature
        for view in mediaGrid.subviews { view.removeFromSuperview() }
        mediaGrid.cards=[]
        if filtered.isEmpty {
            let placeholder=PanelPlaceholder(symbol:query.isEmpty ? "film.stack" : "magnifyingglass",
                                             title:query.isEmpty ? L("拖入视频或音乐") : L("没有匹配的素材"),
                                             detail:query.isEmpty ? "⌘I" : "")
            mediaGrid.addSubview(placeholder)
        }
        for item in filtered {
            let name=URL(fileURLWithPath:item.path).lastPathComponent
            let card=MediaCard(); card.filename=name; card.duration=String(format:"%02lld:%02lld",item.duration/60000,(item.duration/1000)%60)
            card.isMusic=item.isMusic; card.identifier=NSUserInterfaceItemIdentifier(item.id.uuidString)
            card.thumbnail=timeline.clipThumbnails[item.id]?.first(where:{ $0 != nil }) ?? nil
            card.title=name; card.setAccessibilityLabel(name+", "+card.duration); card.toolTip=name
            card.isBordered=false; card.target=self; card.action=#selector(mediaCardClicked(_:)); card.isEnabled = !busy
            card.doubleClick={[weak self] in self?.editSelectedVideo()}
            mediaGrid.cards.append(card); mediaGrid.addSubview(card)
        }
        updateMediaGridSelection()
        mediaGrid.arrange(width:tableScroll.contentSize.width,minimumHeight:tableScroll.contentSize.height)
    }
}
