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
        if item.action == #selector(toggleMediaPanel) { item.state=isPanelShown(0) ? .on : .off }
        if item.action == #selector(toggleInspectorPanel) { item.state=isPanelShown(2) ? .on : .off }
        if item.action == #selector(toggleTimelinePanel) { item.state=panelToggles.isSelected(forSegment:1) ? .on : .off }
        return true
    }
}

/// Preview placeholder while nothing is on the timeline: a calm themed surface with a dashed drop outline,
/// instead of the player's black.
final class EmptyPreviewView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        let p=Theme.palette
        Theme.mix(p.window,p.panel,0.45).setFill(); NSBezierPath(roundedRect:bounds,xRadius:6,yRadius:6).fill()
        let outline=NSBezierPath(roundedRect:bounds.insetBy(dx:14,dy:14),xRadius:10,yRadius:10)
        outline.lineWidth=1.5; outline.setLineDash([6,4],count:2,phase:0)
        p.text.withAlphaComponent(0.25).setStroke(); outline.stroke()
        let config=NSImage.SymbolConfiguration(pointSize:40,weight:.light)
        if let icon=NSImage(systemSymbolName:"video",accessibilityDescription:nil)?.withSymbolConfiguration(config) {
            let tinted=NSImage(size:icon.size,flipped:false) { r in icon.draw(in:r); p.accent.set(); r.fill(using:.sourceAtop); return true }
            tinted.draw(in:NSRect(x:bounds.midX-icon.size.width/2,y:bounds.midY+52,width:icon.size.width,height:icon.size.height))
        }
    }
}
