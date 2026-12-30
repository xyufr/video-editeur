import AppKit
import SubtitleCore

/// Narrow vertical tab at the window edge for an auto-hidden side panel; a click brings the panel back.
final class PanelTab: NSView {
    var title=""
    var onClick: (()->Void)?
    override var isFlipped: Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        panelColor.setFill(); NSBezierPath(roundedRect:bounds,xRadius:6,yRadius:6).fill()
        let attrs: [NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:12,weight:.semibold),.foregroundColor:themeText.withAlphaComponent(0.85)]
        // Chinese reads top to bottom with upright characters; Latin text turns sideways, like Visual Studio's tabs.
        if title.unicodeScalars.contains(where: { $0.value >= 0x2E80 }) {
            var y=bounds.maxY-12
            for ch in title where ch != " " {
                let s=String(ch) as NSString; let size=s.size(withAttributes:attrs)
                y-=size.height; s.draw(at:NSPoint(x:bounds.midX-size.width/2,y:y),withAttributes:attrs)
            }
            return
        }
        let size=(title as NSString).size(withAttributes:attrs)
        guard let ctx=NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.translateBy(x:bounds.midX-size.height/2,y:bounds.maxY-12)
        ctx.rotate(by:-.pi/2)
        (title as NSString).draw(at:NSPoint(x:0,y:0),withAttributes:attrs)
        ctx.restoreGState()
    }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func resetCursorRects() { addCursorRect(bounds,cursor:.pointingHand) }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { title }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
    override func isAccessibilityElement() -> Bool { true }
}

/// Side panels (segment 0 = media, 2 = inspector) can be auto-hidden with the pin or closed with ✕.
extension EditorController {
    static let autoHideKeys=[0:"editor.mediaAutoHide",2:"editor.inspectorAutoHide"]
    static let panelTabWidth: CGFloat=26

    func isAutoHidden(_ segment: Int) -> Bool {
        guard let key=Self.autoHideKeys[segment] else { return false }
        return panelToggles.isSelected(forSegment:segment) && UserDefaults.standard.bool(forKey:key)
    }
    func isPanelShown(_ segment: Int) -> Bool { panelToggles.isSelected(forSegment:segment) && !isAutoHidden(segment) }

    /// Adds the pin and ✕ buttons to the top right of a side panel.
    func addPanelButtons(to pane: NSView, segment: Int) {
        func button(_ symbol: String,_ tip: String,_ id: String,_ action: @escaping ()->Void) {
            let b=ActionButton("",symbol:symbol,action:action)
            b.imagePosition = .imageOnly; b.isBordered=false; b.contentTintColor=muted
            b.toolTip=tip; b.setAccessibilityLabel(tip); b.identifier=NSUserInterfaceItemIdentifier(id)
            pane.addSubview(b)
        }
        button("pin",L("自动隐藏"),"panelPin") { [weak self] in self?.setAutoHide(segment,true) }
        button("xmark",L("关闭"),"panelClose") { [weak self] in self?.setPanel(segment,visible:false) }
    }
    func layoutPanelButtons(in pane: NSView, top: CGFloat) {
        pane.subviews.first { $0.identifier?.rawValue == "panelPin" }?.frame=NSRect(x:pane.bounds.width-58,y:top,width:24,height:22)
        pane.subviews.first { $0.identifier?.rawValue == "panelClose" }?.frame=NSRect(x:pane.bounds.width-32,y:top,width:24,height:22)
    }

    func setAutoHide(_ segment: Int,_ on: Bool) {
        view.window?.makeFirstResponder(nil)
        guard let key=Self.autoHideKeys[segment] else { return }
        UserDefaults.standard.set(on,forKey:key)
        root.needsLayout=true; root.layoutSubtreeIfNeeded()
    }
    func setPanel(_ segment: Int, visible: Bool) {
        // The timeline (segment 1) has no auto-hide.
        if visible, let key=Self.autoHideKeys[segment] { UserDefaults.standard.set(false,forKey:key) }
        panelToggles.setSelected(visible,forSegment:segment)
        panelsChanged(panelToggles)
    }
    @objc func toggleMediaPanel() { setPanel(0,visible:!isPanelShown(0)) }
    @objc func toggleInspectorPanel() { setPanel(2,visible:!isPanelShown(2)) }
    @objc func toggleTimelinePanel() { setPanel(1,visible:!panelToggles.isSelected(forSegment:1)) }
}

extension EditorController: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(chooseProject) { return !busy }
        if item.action == #selector(saveProject) { return canSaveProject }
        if item.action == #selector(undoAction) { return !busy && NSApp.modalWindow == nil && history.canUndo }
        if item.action == #selector(redoAction) { return !busy && NSApp.modalWindow == nil && history.canRedo }
        if item.action == #selector(addSplitMarkAtPlayhead) { return !busy && NSApp.modalWindow == nil && !project.allClips.isEmpty && current > 0 && current < project.duration }
        if item.action == #selector(showTextSplitMarks) { return !busy && NSApp.modalWindow == nil && !project.allClips.isEmpty && project.duration > 1 }
        if item.action == #selector(showBatchSplitMarks) { return !busy && NSApp.modalWindow == nil && !project.allClips.isEmpty && project.duration > 1 }
        if item.action == #selector(clearAllSplitMarks) { return !busy && NSApp.modalWindow == nil && project.hasSplitMarks }
        if item.action == #selector(jumpToPreviousSplitMark) { return !busy && NSApp.modalWindow == nil && project.previousSplitMark(before: current) != nil }
        if item.action == #selector(jumpToNextSplitMark) { return !busy && NSApp.modalWindow == nil && project.nextSplitMark(after: current) != nil }
        if item.action == #selector(exportSplitVideos) { return !busy && NSApp.modalWindow == nil && !project.allClips.isEmpty && project.duration > 0 }
        if item.action == #selector(toggleMediaPanel) { item.state=isPanelShown(0) ? .on : .off }
        if item.action == #selector(toggleInspectorPanel) { item.state=isPanelShown(2) ? .on : .off }
        if item.action == #selector(toggleTimelinePanel) { item.state=panelToggles.isSelected(forSegment:1) ? .on : .off }
        return true
    }
}

/// Non-interactive so Finder drops and blank clicks reach the panel underneath.
final class PanelPlaceholder: NSView {
    private let icon=NSImageView()
    private let titleField=label("",size:13,color:themeText,bold:true)
    private let hint=label("",size:12,color:muted)
    init(symbol: String, title: String, detail: String) {
        super.init(frame:.zero)
        icon.image=NSImage(systemSymbolName:symbol,accessibilityDescription:nil)
        icon.symbolConfiguration = .init(pointSize:25,weight:.regular)
        icon.contentTintColor=muted
        titleField.stringValue=title; hint.stringValue=detail
        for field in [titleField,hint] { field.alignment = .center }
        for item in [icon,titleField,hint] { addSubview(item) }
    }
    required init?(coder:NSCoder) { fatalError() }
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
    override func layout() {
        super.layout()
        icon.frame=NSRect(x:0,y:bounds.midY+9,width:bounds.width,height:36)
        titleField.frame=NSRect(x:0,y:bounds.midY-21,width:bounds.width,height:20)
        hint.frame=NSRect(x:0,y:bounds.midY-43,width:bounds.width,height:18)
    }
}

/// A stack of captioned video frames drawn only in the empty player.
final class EmptyPreviewView: NSView {
    let choose=ActionButton(L("导入视频"),symbol:"plus",action:{})
    private let title=label(L("让每一句话，都被看见"),size:23,color:themeText,bold:true)
    private let hint=label(L("拖入视频，或从本机选择文件"),size:13,color:muted)
    private var compact: Bool { bounds.height < 270 }
    override init(frame:NSRect) {
        super.init(frame:frame)
        choose.style(.prominent,iconSize:18)
        title.alignment = .center; hint.alignment = .center
        for item in [title,hint,choose] { addSubview(item) }
    }
    required init?(coder:NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        let y=round(bounds.midY)+(compact ? 30 : -30)
        title.frame=NSRect(x:6,y:y-14,width:bounds.width-12,height:32)
        hint.frame=NSRect(x:6,y:y-41,width:bounds.width-12,height:21)
        choose.frame=NSRect(x:round(bounds.midX)-24,y:y-98,width:48,height:38)
    }
    override func draw(_ dirtyRect: NSRect) {
        let p=Theme.palette
        let surface=NSBezierPath(roundedRect:bounds,xRadius:8,yRadius:8)
        surface.addClip()
        let base=Theme.mix(p.window,p.panel,0.34)
        base.setFill(); surface.fill()
        let center=CGPoint(x:bounds.midX,y:bounds.midY+51)
        NSGradient(starting:Theme.mix(base,p.accent,0.10),ending:base)?.draw(
            fromCenter:center,radius:0,toCenter:center,radius:max(150,min(360,bounds.width*0.55)),options:[])
        let outline=NSBezierPath(roundedRect:bounds.insetBy(dx:12,dy:12),xRadius:9,yRadius:9)
        outline.setLineDash([5,5],count:2,phase:0)
        p.muted.withAlphaComponent(0.35).setStroke(); outline.stroke()
        guard !compact,let context=NSGraphicsContext.current?.cgContext else { return }
        context.translateBy(x:center.x,y:center.y)
        for side in [-1,1] {
            context.saveGState()
            context.translateBy(x:CGFloat(side)*30,y:7)
            context.rotate(by:CGFloat(side)*0.20)
            let frame=NSBezierPath(roundedRect:CGRect(x:-46,y:-31,width:92,height:62),xRadius:10,yRadius:10)
            Theme.mix(base,p.accent,side == -1 ? 0.20 : 0.35).setFill(); frame.fill()
            p.accent.withAlphaComponent(0.55).setStroke(); frame.stroke()
            context.restoreGState()
        }
        let front=NSBezierPath(roundedRect:CGRect(x:-51,y:-38,width:102,height:70),xRadius:11,yRadius:11)
        NSGradient(starting:Theme.mix(p.accent,.white,0.26),ending:p.accent)?.draw(in:front,angle:-65)
        base.setFill()
        let play=NSBezierPath()
        play.move(to:CGPoint(x:-7,y:-10)); play.line(to:CGPoint(x:-7,y:14)); play.line(to:CGPoint(x:12,y:2)); play.close()
        play.fill()
        for x: CGFloat in [-30, -5] {
            NSBezierPath(roundedRect:CGRect(x:x,y:-26,width:x < -5 ? 21 : 35,height:4),xRadius:2,yRadius:2).fill()
        }
    }
}
