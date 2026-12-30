import AppKit
import AVKit
import SubtitleCore

let accent=Theme.color { $0.accent }
let panelColor=Theme.color { $0.panel }
let muted=Theme.color { $0.muted }
/// Foreground ink of the theme (white on dark themes), for overlays drawn on panels and the timeline.
let themeText=Theme.color { $0.text }
func label(_ text: String, size: CGFloat = 12, color: NSColor = .labelColor, bold: Bool = false) -> NSTextField {
    let l=NSTextField(labelWithString:text); l.font=bold ? .systemFont(ofSize:size,weight:.semibold) : .systemFont(ofSize:size); l.textColor=color; return l
}
final class ActionButton: NSButton {
    var actionBlock: (()->Void)?
    enum Appearance { case plain, toggle, secondary, prominent }
    private var appearanceStyle: Appearance?
    private var hoverArea: NSTrackingArea?
    private var hovered=false { didSet { needsDisplay=true } }

    /// Workspace tools have fixed icon slots. Keep the localized title for VoiceOver
    /// and the native hover tip, unless the caller supplied more detailed help.
    func style(_ style: Appearance, iconSize: CGFloat = 14) {
        appearanceStyle=style
        isBordered=false
        imagePosition = .imageOnly
        symbolConfiguration = .init(pointSize:iconSize,weight:.medium)
        if !title.isEmpty {
            if toolTip == nil { toolTip=title }
            setAccessibilityLabel(title)
        }
        updateTint()
        needsDisplay=true
    }
    override var isEnabled: Bool { didSet { if isEnabled != oldValue { updateTint() } } }
    private func updateTint() {
        guard appearanceStyle == .prominent else { return }
        contentTintColor = isEnabled ? Theme.color { _ in Theme.current.dark ? Theme.rgb(0x102029) : .white } : nil
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard appearanceStyle != nil else { return }
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area=NSTrackingArea(rect:.zero,options:[.inVisibleRect,.activeInKeyWindow,.mouseEnteredAndExited],owner:self)
        addTrackingArea(area); hoverArea=area
    }
    override func mouseEntered(with event: NSEvent) { hovered=true }
    override func mouseExited(with event: NSEvent) { hovered=false }
    private static let truncatingParagraph: NSParagraphStyle = {
        let p=NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail; return p
    }()
    private static let mono10Font=NSFont.monospacedSystemFont(ofSize:10,weight:.medium)
    private static let captionFont=NSFont.systemFont(ofSize:11,weight:.medium)
    private static let headerFont=NSFont.systemFont(ofSize:11,weight:.semibold)
    private static let whiteCaptionAttrs: [NSAttributedString.Key:Any]=[.font:captionFont,.foregroundColor:NSColor.white,.paragraphStyle:truncatingParagraph]
    private static let dimWhiteCaptionAttrs: [NSAttributedString.Key:Any]=[.font:captionFont,.foregroundColor:NSColor.white.withAlphaComponent(0.5),.paragraphStyle:truncatingParagraph]
    private static let whiteMonoAttrs: [NSAttributedString.Key:Any]=[.font:mono10Font,.foregroundColor:NSColor.white,.paragraphStyle:truncatingParagraph]

    override func draw(_ dirtyRect: NSRect) {
        if let style=appearanceStyle {
            let p=Theme.palette
            let shape=NSBezierPath(roundedRect:bounds.insetBy(dx:0.5,dy:0.5),xRadius:7,yRadius:7)
            // Momentary actions such as the panel pin can retain .on after a click.
            let active=isEnabled && (style == .prominent || (style == .toggle && state == .on))
            if active {
                p.accent.setFill(); shape.fill()
            } else if style == .secondary || style == .prominent {
                p.text.withAlphaComponent(isEnabled ? 0.075 : 0.035).setFill(); shape.fill()
                p.text.withAlphaComponent(0.08).setStroke(); shape.stroke()
            }
            if isEnabled && (isHighlighted || hovered) {
                (active ? NSColor.black : p.text).withAlphaComponent(isHighlighted ? 0.17 : 0.08).setFill()
                shape.fill()
            }
        }
        super.draw(dirtyRect)
    }
    convenience init(_ title: String, symbol: String? = nil, action: @escaping ()->Void) {
        self.init(frame:.zero); self.title=title; if InterfaceLanguage.current == .en { font = .systemFont(ofSize:11) }; bezelStyle = .rounded; target=self; self.action=#selector(invoke); actionBlock=action
        if let symbol { image=NSImage(systemSymbolName:symbol,accessibilityDescription:title); imagePosition = .imageLeading }
    }
    @objc func invoke() { actionBlock?() }
    override var title: String {
        didSet {
            guard appearanceStyle != nil else { return }
            // NSButton can restore imageLeading when a nonempty title is assigned.
            imagePosition = .imageOnly
            guard title != oldValue else { return }
            if toolTip == oldValue { toolTip=title }
            setAccessibilityLabel(title)
        }
    }
}
final class ActionPopUp: NSPopUpButton {
    var actionBlock: (()->Void)?
    convenience init(frame: NSRect, items: [String], action: @escaping ()->Void) {
        self.init(frame:frame,pullsDown:false); addItems(withTitles:items); target=self; self.action=#selector(invoke); actionBlock=action
    }
    @objc func invoke() { actionBlock?() }
}
final class PanelDivider: NSView {
    var onResize: ((CGFloat,Bool)->Void)?
    var onReset: (()->Void)?
    var isVertical=false
    private var previousY: CGFloat?
    private func coordinate(_ event:NSEvent) -> CGFloat { isVertical ? event.locationInWindow.x : event.locationInWindow.y }
    override init(frame:NSRect) {
        super.init(frame:frame)
        toolTip=L("上下拖动调整预览与时间轴高度；双击恢复默认")
        setAccessibilityElement(true); setAccessibilityRole(.splitter)
        setAccessibilityLabel(L("调整预览与时间轴高度"))
    }
    required init?(coder:NSCoder) { fatalError() }
    override func resetCursorRects() { addCursorRect(bounds,cursor:isVertical ? .resizeLeftRight : .resizeUpDown) }
    override func draw(_ dirtyRect:NSRect) {
        themeText.withAlphaComponent(0.35).setFill()
        let grip=isVertical ? CGRect(x:bounds.midX-1.5,y:bounds.midY-24,width:3,height:48) : CGRect(x:bounds.midX-24,y:bounds.midY-1.5,width:48,height:3)
        NSBezierPath(roundedRect:grip,xRadius:1.5,yRadius:1.5).fill()
    }
    override func mouseDown(with event:NSEvent) {
        if event.clickCount == 2 { previousY=nil; onReset?(); return }
        previousY=coordinate(event)
    }
    override func mouseDragged(with event:NSEvent) {
        guard let y=previousY else { return }
        previousY=coordinate(event)
        onResize?(coordinate(event)-y,false)
    }
    override func mouseUp(with event:NSEvent) {
        guard previousY != nil else { return }
        previousY=nil; onResize?(0,true)
    }
}
final class LayoutView: NSView {
    var onLayout: (()->Void)?
    override func layout() { super.layout(); onLayout?() }
}
/// A wrapping editor must never horizontally scroll its first character away.
final class TextEditorClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect=super.constrainBoundsRect(proposedBounds)
        rect.origin.x=0
        return rect
    }
}
/// Keep gutters hidden even when macOS prefers always-visible scrollers.
class AutoHidingScrollView: NSScrollView {
    private var hideScroller: DispatchWorkItem?
    private var scrolling=false
    override var scrollerStyle: NSScroller.Style {
        get { super.scrollerStyle }
        set { super.scrollerStyle = .overlay }
    }
    override func tile() {
        super.tile()
        verticalScroller?.alphaValue=scrolling ? 1 : 0
        horizontalScroller?.alphaValue=scrolling ? 1 : 0
    }
    override func scrollWheel(with event: NSEvent) {
        scrolling=true
        verticalScroller?.alphaValue=1
        horizontalScroller?.alphaValue=1
        super.scrollWheel(with:event)
        hideScroller?.cancel()
        let work=DispatchWorkItem { [weak self] in
            self?.scrolling=false
            self?.verticalScroller?.alphaValue=0
            self?.horizontalScroller?.alphaValue=0
        }
        hideScroller=work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.8,execute:work)
    }
    deinit { hideScroller?.cancel() }
}

/// The bottom scroller stays hidden until a video is on the timeline, then remains visible.
/// No right scroller is shown; vertical scrolling still works with the wheel/trackpad.
/// Legacy style is required: AppKit fades overlay scrollers on its own.
final class TimelineScrollView: NSScrollView {
    var showsScrollers=false { didSet { if showsScrollers != oldValue { applyScrollers() } } }
    func applyScrollers() {
        scrollerStyle = showsScrollers ? .legacy : .overlay
        scrollerKnobStyle = .light
        autohidesScrollers = !showsScrollers
        hasHorizontalScroller=showsScrollers; hasVerticalScroller=false
        tile()
    }
}

final class TextEditorScrollView: AutoHidingScrollView {
    override func tile() {
        super.tile()
        guard let text=documentView as? NSTextView else { return }
        let width=max(1,contentSize.width)
        if text.frame.width != width || text.frame.minX != 0 {
            text.setFrameOrigin(NSPoint(x:0,y:text.frame.minY))
            text.setFrameSize(NSSize(width:width,height:text.frame.height))
        }
        if contentView.bounds.minX != 0 {
            contentView.scroll(to:NSPoint(x:0,y:contentView.bounds.minY))
        }
    }
}
final class SubtitleTableView: NSTableView {
    var onDeselect: (()->Void)?
    override func mouseDown(with event: NSEvent) {
        let blank=row(at:convert(event.locationInWindow,from:nil)) < 0
        super.mouseDown(with:event)
        if blank { onDeselect?() }
    }
}
final class DropView: NSView {
    var drop: ((URL)->Void)?
    override init(frame: NSRect) { super.init(frame:frame); registerForDraggedTypes([.fileURL]) }
    required init?(coder: NSCoder) { fatalError() }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url=(sender.draggingPasteboard.readObjects(forClasses:[NSURL.self],options:nil) as? [URL])?.first else { return false }; drop?(url); return true
    }
}
final class PreviewOverlay: NSView {
    var project=Project(); var time: Int64=0; var videoSize=CGSize(width:16,height:9)
    var editingEnabled=true
    var onDeselect: (()->Void)?
    var selected: UUID?; var onSelect: ((UUID)->Void)?
    var onGestureBegan: (()->Void)?
    var onStyleChange: ((UUID,SubtitleStyle,Bool)->Void)?
    var onGestureCancelled: (()->Void)?
    var eraseMode=false
    var eraseRect: CGRect?
    private var eraseAnchor: CGPoint?
    var onEraseStarted: ((CGPoint)->Void)?
    var onEraseSelected: (()->Void)?
    var onEraseCancelled: (()->Void)?
    var hitBoxes: [(UUID,CGRect)] = []
    private var lastCursorHitBoxes: [(UUID,CGRect)] = []
    private var lastCursorDividers: [SplitDivider] = []
    /// Split-screen dividers are draggable only while paused, like subtitle selection boxes.
    var showsDividers=true
    var onDividerMoved: ((SplitDivider,Double)->Void)?
    private var dividerDrag: (divider: SplitDivider,position: Double)?
    var dividers: [SplitDivider] { showsDividers && editingEnabled && !eraseMode ? project.splitDividers(at:time) : [] }
    /// The divider's line segment in view coordinates.
    func dividerLine(_ d: SplitDivider,position: Double?=nil) -> (CGPoint,CGPoint) {
        let r=videoRect,p=position ?? d.position
        return d.vertical
            ? (CGPoint(x:r.minX+p*r.width,y:r.minY+d.from*r.height),CGPoint(x:r.minX+p*r.width,y:r.minY+d.to*r.height))
            : (CGPoint(x:r.minX+d.from*r.width,y:r.minY+p*r.height),CGPoint(x:r.minX+d.to*r.width,y:r.minY+p*r.height))
    }
    private func dividerBand(_ d: SplitDivider) -> CGRect {
        let (a,b)=dividerLine(d)
        return CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(b.x-a.x),height:abs(b.y-a.y)).insetBy(dx:d.vertical ? -6 : 0,dy:d.vertical ? 0 : -6)
    }
    func divider(at location: CGPoint) -> SplitDivider? { dividers.first { dividerBand($0).contains(location) } }
    private struct Gesture {
        var id: UUID
        var style: SubtitleStyle
        var origin: CGPoint
        var center: CGPoint
        var resizing: Bool
        var widthEdge: Int?
        var box: CGRect
        var changed=false
    }
    private var gesture: Gesture?
    override var acceptsFirstResponder: Bool { true }
    private func handles(_ rect: CGRect) -> [CGPoint] {
        let r=rect.insetBy(dx:-4,dy:-4)
        return [CGPoint(x:r.minX,y:r.minY),CGPoint(x:r.maxX,y:r.minY),CGPoint(x:r.minX,y:r.maxY),CGPoint(x:r.maxX,y:r.maxY)]
    }
    private func sideHandles(_ box: CGRect) -> [CGPoint] {
        [CGPoint(x:box.minX-4,y:box.midY),CGPoint(x:box.maxX+4,y:box.midY)]
    }
    private func resizeTarget(at point: CGPoint, box: CGRect) -> (corner: Bool, edge: Int?)? {
        // Small text brings corner and side hit areas together. Choose the nearest
        // visible control instead of letting a side handle steal corner drags.
        let corners=handles(box).map { ($0,true,Optional<Int>.none) }
        let sides=sideHandles(box).enumerated().map { ($0.element,false,Optional($0.offset)) }
        guard let target=(corners+sides).filter({ abs($0.0.x-point.x)<=10 && abs($0.0.y-point.y)<=10 })
            .min(by:{ hypot($0.0.x-point.x,$0.0.y-point.y) < hypot($1.0.x-point.x,$1.0.y-point.y) }) else { return nil }
        return (target.1,target.2)
    }
    var videoRect: CGRect {
        VideoGeometry.aspectFit(video:videoSize, container:bounds)
    }
    private static let truncatingParagraph: NSParagraphStyle = {
        let p=NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail; return p
    }()
    private static let mono10Font=NSFont.monospacedSystemFont(ofSize:10,weight:.medium)
    private static let captionFont=NSFont.systemFont(ofSize:11,weight:.medium)
    private static let headerFont=NSFont.systemFont(ofSize:11,weight:.semibold)
    private static let whiteCaptionAttrs: [NSAttributedString.Key:Any]=[.font:captionFont,.foregroundColor:NSColor.white,.paragraphStyle:truncatingParagraph]
    private static let dimWhiteCaptionAttrs: [NSAttributedString.Key:Any]=[.font:captionFont,.foregroundColor:NSColor.white.withAlphaComponent(0.5),.paragraphStyle:truncatingParagraph]
    private static let whiteMonoAttrs: [NSAttributedString.Key:Any]=[.font:mono10Font,.foregroundColor:NSColor.white,.paragraphStyle:truncatingParagraph]

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx=NSGraphicsContext.current?.cgContext else { return }
        let rect=videoRect
        ctx.saveGState(); ctx.translateBy(x:rect.minX,y:rect.minY)
        hitBoxes=SubtitleRenderer.draw(project:project,at:time,size:rect.size,context:ctx)
        if let item=hitBoxes.first(where: { $0.0 == selected }) {
            ctx.saveGState()
            ctx.setShadow(offset:CGSize(width:0,height:-1),blur:2,color:NSColor.black.withAlphaComponent(0.35).cgColor)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.95).cgColor)
            ctx.setLineWidth(1); ctx.stroke(item.1.insetBy(dx:-4,dy:-4))
            ctx.setFillColor(NSColor.white.cgColor)
            // A locked subtitle row shows only the outline: it cannot be moved or resized.
            let locked=project.cues.first { $0.id == item.0 }.map { project.isLocked($0) } ?? false
            for point in handles(item.1) where !locked {
                ctx.fillEllipse(in:CGRect(x:point.x-4.5,y:point.y-4.5,width:9,height:9))
            }
            for point in sideHandles(item.1) where !locked {
                let grip=CGRect(x:point.x-2.5,y:point.y-5,width:5,height:10)
                ctx.addPath(CGPath(roundedRect:grip,cornerWidth:2.5,cornerHeight:2.5,transform:nil)); ctx.fillPath()
            }
            ctx.restoreGState()
        }
        ctx.restoreGState(); ctx.saveGState()
        let currentDividers=dividers
        for d in currentDividers {
            let dragging=dividerDrag?.divider == d
            let (a,b)=dividerLine(d,position:dragging ? dividerDrag!.position : nil)
            ctx.setStrokeColor((dragging ? accent : NSColor.white.withAlphaComponent(0.55)).cgColor); ctx.setLineWidth(dragging ? 2 : 1)
            ctx.move(to:a); ctx.addLine(to:b); ctx.strokePath()
            // A pill-shaped grip in the middle marks the line as draggable.
            let mid=CGPoint(x:(a.x+b.x)/2,y:(a.y+b.y)/2)
            let grip=d.vertical ? CGRect(x:mid.x-3,y:mid.y-14,width:6,height:28) : CGRect(x:mid.x-14,y:mid.y-3,width:28,height:6)
            ctx.setFillColor((dragging ? accent : NSColor.white).cgColor)
            ctx.setShadow(offset:CGSize(width:0,height:-1),blur:2,color:NSColor.black.withAlphaComponent(0.5).cgColor)
            ctx.addPath(CGPath(roundedRect:grip,cornerWidth:3,cornerHeight:3,transform:nil)); ctx.fillPath()
            ctx.setShadow(offset:.zero,blur:0,color:nil)
        }
        ctx.restoreGState(); ctx.saveGState(); ctx.translateBy(x:rect.minX,y:rect.minY)
        if eraseMode,let region=eraseRect {
            let box=CGRect(x:region.minX*rect.width,y:region.minY*rect.height,width:region.width*rect.width,height:region.height*rect.height)
            ctx.setFillColor(accent.withAlphaComponent(0.13).cgColor); ctx.fill(box)
            ctx.setStrokeColor(NSColor.white.cgColor); ctx.setLineWidth(1.5); ctx.setLineDash(phase:0,lengths:[5,3]); ctx.stroke(box)
            ctx.setLineDash(phase:0,lengths:[]); ctx.setFillColor(NSColor.white.cgColor)
            for point in [CGPoint(x:box.minX,y:box.minY),CGPoint(x:box.maxX,y:box.minY),CGPoint(x:box.minX,y:box.maxY),CGPoint(x:box.maxX,y:box.maxY)] { ctx.fillEllipse(in:CGRect(x:point.x-3,y:point.y-3,width:6,height:6)) }
        }
        ctx.restoreGState()
        let boxesChanged = hitBoxes.count != lastCursorHitBoxes.count || zip(hitBoxes,lastCursorHitBoxes).contains { $0.0 != $1.0 || $0.1 != $1.1 }
        if boxesChanged || currentDividers != lastCursorDividers {
            lastCursorHitBoxes=hitBoxes
            lastCursorDividers=currentDividers
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.window?.invalidateCursorRects(for:self)
            }
        }
    }
    override func resetCursorRects() {
        guard editingEnabled else { return }
        let r=videoRect
        if eraseMode { addCursorRect(r,cursor:.crosshair); return }
        for d in dividers { addCursorRect(dividerBand(d),cursor:d.vertical ? .resizeLeftRight : .resizeUpDown) }
        guard !hitBoxes.isEmpty else { return }
        let hitIDs=Set(hitBoxes.map(\.0))
        var locked=Set<UUID>()
        for cue in project.cues where hitIDs.contains(cue.id) && project.isLocked(cue) { locked.insert(cue.id) }
        for (id,box) in hitBoxes where !locked.contains(id) { addCursorRect(box.offsetBy(dx:r.minX,dy:r.minY),cursor:.openHand) }
        if let hit=hitBoxes.first(where:{$0.0 == selected}),!locked.contains(hit.0) {
            let band=min(6,(hit.1.height+8)/4)
            for p in sideHandles(hit.1) { addCursorRect(CGRect(x:p.x+r.minX-10,y:p.y+r.minY-band,width:20,height:band*2),cursor:.resizeLeftRight) }
            for p in handles(hit.1) { addCursorRect(CGRect(x:p.x+r.minX-10,y:p.y+r.minY-band,width:20,height:band*2),cursor:.crosshair) }
        }
    }
    override func mouseDown(with event: NSEvent) {
        guard editingEnabled else { return }
        window?.makeFirstResponder(self)
        let location=convert(event.locationInWindow,from:nil),r=videoRect
        let point=CGPoint(x:location.x-r.minX,y:location.y-r.minY)
        if eraseMode {
            guard r.contains(location),r.width>0,r.height>0 else { return }
            eraseAnchor=CGPoint(x:point.x/r.width,y:point.y/r.height); eraseRect=nil; onEraseStarted?(eraseAnchor!); needsDisplay=true; return
        }
        let selectedHit=hitBoxes.first(where:{$0.0 == selected})
        let target=selectedHit.flatMap { resizeTarget(at:point,box:$0.1) }
        // The selected subtitle's handles win; otherwise a divider takes the click before subtitle text.
        if target == nil,let d=divider(at:location) { dividerDrag=(d,d.position); needsDisplay=true; return }
        let widthEdge=target?.edge
        let onHandle=target?.corner ?? false
        let hit=(onHandle || widthEdge != nil) ? selectedHit : hitBoxes.reversed().first(where:{$0.1.insetBy(dx:-6,dy:-6).contains(point)})
        guard let hit,let cue=project.cues.first(where:{$0.id == hit.0}) else { onDeselect?(); return }
        onSelect?(hit.0)
        guard !project.isLocked(cue) else { return }
        gesture=Gesture(id:hit.0,style:project.style(for:cue),origin:point,center:CGPoint(x:hit.1.midX,y:hit.1.midY),resizing:onHandle,widthEdge:widthEdge,box:hit.1)
    }
    override func mouseDragged(with event: NSEvent) {
        if eraseMode,editingEnabled,let anchor=eraseAnchor {
            let location=convert(event.locationInWindow,from:nil),r=videoRect
            guard r.width>0,r.height>0 else { return }
            let x=max(0,min(1,(location.x-r.minX)/r.width)),y=max(0,min(1,(location.y-r.minY)/r.height))
            eraseRect=CGRect(x:min(anchor.x,x),y:min(anchor.y,y),width:abs(anchor.x-x),height:abs(anchor.y-y)); needsDisplay=true; return
        }
        if let drag=dividerDrag {
            let location=convert(event.locationInWindow,from:nil),r=videoRect
            guard r.width>0,r.height>0 else { return }
            let value=drag.divider.vertical ? (location.x-r.minX)/r.width : (location.y-r.minY)/r.height
            dividerDrag=(drag.divider,max(0,min(1,Double(value)))); needsDisplay=true; return
        }
        guard editingEnabled,var g=gesture, let cue=project.cues.first(where:{$0.id == g.id}) else { return }
        let location=convert(event.locationInWindow,from:nil),r=videoRect
        guard r.width>0,r.height>0 else { return }
        let point=CGPoint(x:location.x-r.minX,y:location.y-r.minY)
        if !g.changed { onGestureBegan?(); g.changed=true; gesture=g }
        var style=g.style
        if let edge=g.widthEdge {
            let box=VideoGeometry.resizedTextBox(g.box,delta:point.x-g.origin.x,leftEdge:edge == 0,videoWidth:r.width)
            style.width=box.width/r.width; style.x=box.midX/r.width
        } else if g.resizing {
            style.size=VideoGeometry.resizedFontSize(initial:g.style.size,anchor:g.center,handle:g.origin,pointer:point)
        } else {
            style.x=max(0,min(1,g.style.x+(point.x-g.origin.x)/r.width))
            style.y=max(0,min(1,g.style.y+(point.y-g.origin.y)/r.height))
        }
        project.applyStyle(style,for:cue)
        onStyleChange?(g.id,style,false); needsDisplay=true
    }
    override func mouseUp(with event: NSEvent) {
        if eraseMode {
            // Include the final pointer position even when drag events were coalesced.
            if eraseAnchor != nil { mouseDragged(with:event) }
            eraseAnchor=nil
            if let box=eraseRect,box.width*videoRect.width>=3,box.height*videoRect.height>=3 { onEraseSelected?() } else { eraseRect=nil }
            needsDisplay=true; return
        }
        if dividerDrag != nil {
            mouseDragged(with:event)
            if let drag=dividerDrag,abs(drag.position-drag.divider.position)>0.001 { onDividerMoved?(drag.divider,drag.position) }
            dividerDrag=nil; needsDisplay=true; window?.invalidateCursorRects(for:self); return
        }
        if let g=gesture,g.changed,let cue=project.cues.first(where:{$0.id == g.id}) { onStyleChange?(g.id,project.style(for:cue),true) }
        gesture=nil; window?.invalidateCursorRects(for:self)
    }
    override func cancelOperation(_ sender: Any?) {
        if eraseMode { eraseAnchor=nil; eraseRect=nil; eraseMode=false; onEraseCancelled?(); needsDisplay=true; return }
        if dividerDrag != nil { dividerDrag=nil; needsDisplay=true; return }
        if gesture?.changed == true { onGestureCancelled?() }; gesture=nil; needsDisplay=true
    }

}
private final class TimelinePlayheadView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    private static let truncatingParagraph: NSParagraphStyle = {
        let p=NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail; return p
    }()
    private static let mono10Font=NSFont.monospacedSystemFont(ofSize:10,weight:.medium)
    private static let captionFont=NSFont.systemFont(ofSize:11,weight:.medium)
    private static let headerFont=NSFont.systemFont(ofSize:11,weight:.semibold)
    private static let whiteCaptionAttrs: [NSAttributedString.Key:Any]=[.font:captionFont,.foregroundColor:NSColor.white,.paragraphStyle:truncatingParagraph]
    private static let dimWhiteCaptionAttrs: [NSAttributedString.Key:Any]=[.font:captionFont,.foregroundColor:NSColor.white.withAlphaComponent(0.5),.paragraphStyle:truncatingParagraph]
    private static let whiteMonoAttrs: [NSAttributedString.Key:Any]=[.font:mono10Font,.foregroundColor:NSColor.white,.paragraphStyle:truncatingParagraph]

    override func draw(_ dirtyRect: NSRect) {
        let px: CGFloat=6
        accent.setFill()
        CGRect(x:px,y:29,width:1.5,height:max(0,bounds.height-29)).fill()
        let head=NSBezierPath()
        head.move(to:CGPoint(x:px-5,y:25))
        head.line(to:CGPoint(x:px+5,y:25))
        head.line(to:CGPoint(x:px,y:33))
        head.close()
        head.fill()
    }
}
final class TimelineView: NSView {
    var canDropFiles: (([URL])->Bool)?
    /// The time is set when files are dropped on the "new video track" zone.
    var dropFiles: (([URL],Int64?)->Bool)?
    private var fileDropHighlighted=false { didSet { needsDisplay=true } }
    func acceptsFileDrop(_ pasteboard: NSPasteboard) -> Bool {
        let urls=mediaFileURLs(from:pasteboard)
        return editingEnabled && !urls.isEmpty && canDropFiles?(urls) == true
    }
    /// Files over the "new video track" zone go to a new track when a main video exists.
    private func fileDropNewTrackTime(_ sender: NSDraggingInfo) -> Int64? {
        let point=convert(sender.draggingLocation,from:nil)
        guard !project.clips.isEmpty,point.x>=leading,point.y>=newLayerY else { return nil }
        return max(0,Int64((point.x-leading)/pointsPerSecond*1000))
    }
    func importFileDrop(_ pasteboard: NSPasteboard, newTrackAt: Int64? = nil) -> Bool {
        guard acceptsFileDrop(pasteboard) else { return false }
        return dropFiles?(mediaFileURLs(from:pasteboard),newTrackAt) ?? false
    }

    var subtitleTracksRequested = false
    var subtitleRowCount: Int { subtitleTracksRequested || project.cues.contains(where: { $0.trackID == nil }) ? project.subtitleLanguages.count : 0 }
    var transferVideoClip: ((UUID,VideoTrackDestination,Int64)->Void)?
    private var bodyDrag: (id:UUID,origin:CGFloat,originY:CGFloat,start:Int64,base:Project)?
    private var pendingTransfer: (VideoTrackDestination,Int64)?
    private var transferGhost: CGRect?
    private var validTransfer=false
    private var bodyHasDragged=false
    var insertMediaClip: ((UUID,Int)->Bool)?
    var addVideoLayer: ((UUID,Int64,UUID?)->Bool)?
    private var dropTrackID: UUID?
    var moveVideoLayer: ((VideoLayer)->Void)?
    private var layerDrag: (VideoLayer,CGFloat,Int)?
    private var pendingLayerMove: VideoLayer?
    private var layerDropTime: Int64? { didSet { needsDisplay=true } }
    private var dropIndex: Int? { didSet { needsDisplay=true } }
    private let playheadView=TimelinePlayheadView()
    private static var symbolCache: [String:NSImage]=[:]
    override init(frame: NSRect) { super.init(frame:frame); registerForDraggedTypes([mediaClipDragType,.fileURL]); addSubview(playheadView) }
    required init?(coder: NSCoder) { super.init(coder:coder); registerForDraggedTypes([mediaClipDragType,.fileURL]); addSubview(playheadView) }
    func updatePlayheadPosition() {
        let nextFrame=CGRect(x:x(current)-6,y:0,width:12,height:bounds.height)
        if playheadView.frame != nextFrame { playheadView.frame=nextFrame }
    }
    private func mediaDrop(_ sender: NSDraggingInfo) -> (UUID,Int)? {
        let point=convert(sender.draggingLocation,from:nil)
        guard editingEnabled,point.x>=leading,
              point.y>=layerY,
              let raw=sender.draggingPasteboard.string(forType:mediaClipDragType),let id=UUID(uuidString:raw),
              project.allClips.contains(where:{$0.id == id}) else { return nil }
        if point.y>=newLayerY { return (id,-1) }
        if let track=project.layerTracks.first(where:{ let y=videoRowY($0[0].id); return point.y>=y && point.y<y+videoHeight }),!track[0].isLocked {
            let time=max(0,Int64((point.x-leading)/pointsPerSecond*1000))
            guard (try? project.addingLayer(from:id,at:time,trackID:track[0].trackIdentifier)) != nil else { return nil }
            return (id,-2)
        }
        guard !project.isVideoLocked,point.y>=videoY-8,point.y<=videoY+videoHeight+8 else { return nil }
        let places=project.placements
        let index=places.firstIndex(where:{point.x < x($0.start+($0.end-$0.start)/2)}) ?? places.count
        return (id,index)
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if let event=NSApp.currentEvent { autoscroll(with:event) }
        if sender.draggingPasteboard.availableType(from:[mediaClipDragType]) == nil {
            dropIndex=nil; layerDropTime=nil; dropTrackID=nil
            fileDropHighlighted=acceptsFileDrop(sender.draggingPasteboard)
            if fileDropHighlighted { layerDropTime=fileDropNewTrackTime(sender) }
            return fileDropHighlighted ? .copy : []
        }
        fileDropHighlighted=false
        let drop=mediaDrop(sender)
        dropIndex=drop?.1
        dropTrackID=drop?.1 == -2 ? trackID(at:convert(sender.draggingLocation,from:nil).y) : nil
        layerDropTime=(drop?.1 ?? 0)<0 ? max(0,Int64((convert(sender.draggingLocation,from:nil).x-leading)/pointsPerSecond*1000)) : nil
        return drop == nil ? [] : .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { dropIndex=nil; layerDropTime=nil; dropTrackID=nil; fileDropHighlighted=false }
    override func draggingEnded(_ sender: NSDraggingInfo) { dropIndex=nil; layerDropTime=nil; dropTrackID=nil; fileDropHighlighted=false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { dropIndex=nil; layerDropTime=nil; dropTrackID=nil; fileDropHighlighted=false }
        if sender.draggingPasteboard.availableType(from:[mediaClipDragType]) == nil { return importFileDrop(sender.draggingPasteboard,newTrackAt:fileDropNewTrackTime(sender)) }
        guard let (id,index)=mediaDrop(sender) else { return false }
        if index<0 {
            let time=max(0,Int64((convert(sender.draggingLocation,from:nil).x-leading)/pointsPerSecond*1000))
            return addVideoLayer?(id,time,index == -2 ? trackID(at:convert(sender.draggingLocation,from:nil).y) : nil) ?? false
        }
        return insertMediaClip?(id,index) ?? false
    }

    var project=Project() { didSet { needsLayout=true } }
    var current: Int64=0 { didSet { if current != oldValue { updatePlayheadPosition() } } }
    var isPlaying=false {
        didSet {
            if oldValue && !isPlaying {
                window?.invalidateCursorRects(for:self)
            }
        }
    }
    var selected: UUID? {
        didSet {
            guard selected != oldValue else { return }
            invalidateCueSelection(from:oldValue,to:selected)
            if !isPlaying { window?.invalidateCursorRects(for:self) }
        }
    }
    private func invalidateCueSelection(from oldID: UUID?, to newID: UUID?) {
        var dirty: [CGRect]=[]
        for id in [oldID,newID].compactMap({ $0 }) {
            guard let cue=project.cues.first(where:{ $0.id == id }) else {
                needsDisplay=true; return
            }
            let r=rect(cue)
            dirty.append(CGRect(x:0,y:r.minY-6,width:bounds.width,height:r.height+12))
        }
        if dirty.isEmpty { needsDisplay=true }
        else { for r in dirty { setNeedsDisplay(r) } }
    }
    var pointsPerSecond: CGFloat=65 { didSet { if pointsPerSecond != oldValue { updatePlayheadPosition() } } }
    var clipThumbnails: [UUID:[NSImage?]]=[:]
    /// Cover image shown on every video tile while it replaces the picture.
    var pictureOverride: NSImage?
    var clipWaveforms: [UUID:[Float]]=[:]
    /// Peaks over each music file's whole source (by path), so trims and moves slice them without re-reading.
    var musicWaveforms: [String:[Float]]=[:]
    var requestMusicWaveform: ((BackgroundMusic)->Void)?
    /// Footage search results: marked under the ruler and over the matching part of each clip.
    var searchHits: [FootageHit]=[] { didSet { needsDisplay=true } }
    let videoHeight: CGFloat=76
    var selectedMusic: UUID?
    var selectMusic: ((UUID)->Void)?
    var editMusic: (()->Void)?
    var moveMusic: ((BackgroundMusic)->Void)?
    private var musicDrag: (BackgroundMusic,CGFloat,Int)?
    var selectedClip: UUID?
    var selectVideo: ((UUID)->Void)?
    var editVideo: (()->Void)?
    var editVideoRange: ((UUID,Int64,Int64)->Void)?
    var editVideoTrack: ((UUID,Int)->Void)?
    private var videoDrag: (VideoClip,CGFloat,Int)?
    var editingEnabled=true { didSet { needsLayout=true } }
    var onDeselect: (()->Void)?
    var select: ((UUID)->Void)?; var seek: ((Int64)->Void)?; var edit: ((UUID,Int64,Int64)->Void)?
    private var drag: (Cue,CGFloat,Int)?
    var toggleVideoTrackControl: ((Int)->Void)?
    var toggleLayerTrackControl: ((UUID,Int)->Void)?
    /// Double-click on an empty spot of a subtitle language row or text track: (language, track, time).
    var addCue: ((Language,UUID?,Int64)->Void)?
    /// Language row (language set) or text track (id set), then 0 for the lock or 1 for the eye.
    var toggleSubtitleTrackControl: ((Language?,UUID?,Int)->Void)?
    var selectedSplitMark: Int64? { didSet { if selectedSplitMark != oldValue { needsDisplay=true } } }
    var selectSplitMark: ((Int64?)->Void)?
    var moveSplitMark: ((Int64,Int64)->Void)?
    var addSplitMark: ((Int64)->Void)?
    var removeSplitMark: ((Int64)->Void)?
    var clearSplitMarks: (()->Void)?
    var openTextSplitMarks: (()->Void)?
    var openBatchSplitMarks: (()->Void)?
    var openSplitExport: (()->Void)?
    private var splitMarkDrag: (original: Int64, current: Int64, originX: CGFloat, moved: Bool)?
    private var displayedSplitMarks: [Int64] {
        guard let drag=splitMarkDrag else { return project.splitPoints }
        return project.splitPoints.map { $0 == drag.original ? drag.current : $0 }.sorted()
    }
    func splitMark(at point: CGPoint, allowBody: Bool = false) -> Int64? {
        guard editingEnabled,point.x>=leading-8,!project.splitPoints.isEmpty else { return nil }
        let tolerance: CGFloat
        if point.y <= 36 { tolerance = 8.5 }
        else if allowBody { tolerance = 5 }
        else { return nil }
        return project.splitPoints
            .filter { abs(x($0)-point.x) <= tolerance }
            .min { abs(x($0)-point.x) < abs(x($1)-point.x) }
    }
    private var layerButtons: [UUID:[NSButton]]=[:]
    private var subtitleButtons: [String:[NSButton]]=[:]
    private var trackButtons: [NSButton]=[]
    override func layout() {
        super.layout()
        if trackButtons.isEmpty {
            for index in 0..<3 {
                let button=NSButton(); button.tag=index; button.isBordered=false
                button.setButtonType(.toggle); button.target=self; button.action=#selector(trackControlPressed(_:))
                button.imagePosition = .imageOnly; addSubview(button); trackButtons.append(button)
            }
        }
        let tracks=project.tracks
        let subLanguages=project.subtitleLanguages
        let subCount=subtitleTracksRequested || project.cues.contains(where: { $0.trackID == nil }) ? subLanguages.count : 0
        let baseLayerY=51+CGFloat(subCount+tracks.count)*44
        let layerTracks=project.layerTracks
        let mainVideoY=baseLayerY+CGFloat(layerTracks.count)*(videoHeight+11)
        let activeTrackIDs=Set(layerTracks.map { $0[0].trackIdentifier })
        for id in Array(layerButtons.keys) where !activeTrackIDs.contains(id) {
            layerButtons.removeValue(forKey:id)?.forEach{$0.removeFromSuperview()}
        }
        for (row,track) in layerTracks.enumerated() {
            let layer=track[0],id=layer.trackIdentifier
            let rowY=baseLayerY+CGFloat(row)*(videoHeight+11)
            if layerButtons[id] == nil {
                layerButtons[id]=(0..<3).map { index in
                    let button=NSButton(); button.tag=index; button.identifier=NSUserInterfaceItemIdentifier(id.uuidString)
                    button.isBordered=false; button.setButtonType(.toggle); button.target=self; button.action=#selector(layerControlPressed(_:))
                    button.imagePosition = .imageOnly; addSubview(button); return button
                }
            }
            let states=[layer.isLocked,layer.hidden,layer.muted]
            let symbols=[layer.isLocked ? "lock.fill" : "lock.open",layer.hidden ? "eye.slash" : "eye",layer.muted ? "speaker.slash.fill" : "speaker.wave.2"]
            let labels=[L(layer.isLocked ? "解锁视频轨道" : "锁定视频轨道"),L(layer.hidden ? "显示视频轨道" : "隐藏视频轨道"),L(layer.muted ? "恢复视频原声" : "静音原视频")]
            for (i,button) in (layerButtons[id] ?? []).enumerated() {
                button.frame=headerButtonFrame(i,row:rowY,height:videoHeight)
                let title=L("视频")+" \(layerTracks.count-row+1) · "+labels[i]
                button.image=headerSymbol(symbols[i],title)
                button.toolTip=title; button.setAccessibilityLabel(title)
                button.state=states[i] ? .on : .off; button.contentTintColor=states[i] ? accent : muted
                button.isEnabled=editingEnabled
            }
        }
        // Subtitle language rows and text tracks have a lock and an eye, keyed by language code or track ID.
        var subtitleRows: [(key:String,title:String,locked:Bool,hidden:Bool)]=[]
        if subCount > 0 { for language in subLanguages { subtitleRows.append((language.rawValue,language.rawValue.uppercased()+" · "+language.title,project.isLocked(language),!project.visible(language))) } }
        for track in tracks { subtitleRows.append((track.id.uuidString,track.name,track.isLocked,track.isHidden)) }
        let activeSubtitleKeys=Set(subtitleRows.map(\.key))
        for key in Array(subtitleButtons.keys) where !activeSubtitleKeys.contains(key) {
            subtitleButtons.removeValue(forKey:key)?.forEach { $0.removeFromSuperview() }
        }
        for (row,entry) in subtitleRows.enumerated() {
            if subtitleButtons[entry.key] == nil {
                subtitleButtons[entry.key]=(0..<2).map { index in
                    let button=NSButton(); button.tag=index; button.identifier=NSUserInterfaceItemIdentifier(entry.key)
                    button.isBordered=false; button.setButtonType(.toggle); button.target=self; button.action=#selector(subtitleControlPressed(_:))
                    button.imagePosition = .imageOnly; addSubview(button); return button
                }
            }
            let states=[entry.locked,entry.hidden]
            let symbols=[entry.locked ? "lock.fill" : "lock.open",entry.hidden ? "eye.slash" : "eye"]
            let labels=[L(entry.locked ? "解锁字幕轨道" : "锁定字幕轨道"),L(entry.hidden ? "显示字幕轨道" : "隐藏字幕轨道")]
            for (i,button) in (subtitleButtons[entry.key] ?? []).enumerated() {
                button.frame=headerButtonFrame(i,row:subtitleRowY(row),height:40)
                let title=entry.title+" · "+labels[i]
                button.image=headerSymbol(symbols[i],title)
                button.toolTip=title; button.setAccessibilityLabel(title)
                button.state=states[i] ? .on : .off; button.contentTintColor=states[i] ? accent : muted
                button.isEnabled=editingEnabled
            }
        }
        let symbols=[project.isVideoLocked ? "lock.fill" : "lock.open",project.isVideoHidden ? "eye.slash" : "eye",project.isVideoMuted ? "speaker.slash.fill" : "speaker.wave.2"]
        let labels=[L(project.isVideoLocked ? "解锁视频轨道" : "锁定视频轨道"),L(project.isVideoHidden ? "显示视频轨道" : "隐藏视频轨道"),L(project.isVideoMuted ? "恢复视频原声" : "静音原视频")]
        for (i,button) in trackButtons.enumerated() {
            button.frame=headerButtonFrame(i,row:mainVideoY,height:videoHeight)
            button.image=headerSymbol(symbols[i],labels[i])
            button.toolTip=labels[i]; button.setAccessibilityLabel(labels[i])
            let on=[project.isVideoLocked,project.isVideoHidden,project.isVideoMuted][i]
            button.state=on ? .on : .off; button.contentTintColor=on ? accent : muted
            button.isEnabled=editingEnabled && !project.clips.isEmpty
        }
        if subviews.last !== playheadView { addSubview(playheadView,positioned:.above,relativeTo:nil) }
        updatePlayheadPosition()
    }
    override func cancelOperation(_ sender: Any?) {
        if splitMarkDrag != nil { splitMarkDrag=nil; needsDisplay=true; return }
        if bodyDrag != nil { bodyDrag=nil; pendingTransfer=nil; transferGhost=nil; needsDisplay=true }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        guard editingEnabled else { return nil }
        let p=convert(event.locationInWindow,from:nil)
        if let mark=splitMark(at:p,allowBody:true) {
            selectedSplitMark=mark; selectSplitMark?(mark)
            let menu=NSMenu(); menu.autoenablesItems=false
            let jump=NSMenuItem(title:L("跳转到此分割线"),action:#selector(splitMarkMenuAction(_:)),keyEquivalent:"")
            jump.target=self; jump.tag=0; jump.representedObject=NSNumber(value:mark); menu.addItem(jump)
            let remove=NSMenuItem(title:L("删除此分割线"),action:#selector(splitMarkMenuAction(_:)),keyEquivalent:"")
            remove.target=self; remove.tag=1; remove.representedObject=NSNumber(value:mark); menu.addItem(remove)
            menu.addItem(.separator())
            let textInput=NSMenuItem(title:L("输入多行切点…"),action:#selector(splitMarkMenuAction(_:)),keyEquivalent:"")
            textInput.target=self; textInput.tag=6; menu.addItem(textInput)
            let batch=NSMenuItem(title:L("批量添加分割线…"),action:#selector(splitMarkMenuAction(_:)),keyEquivalent:"")
            batch.target=self; batch.tag=3; menu.addItem(batch)
            let clear=NSMenuItem(title:L("清除全部分割线"),action:#selector(splitMarkMenuAction(_:)),keyEquivalent:"")
            clear.target=self; clear.tag=4; menu.addItem(clear)
            menu.addItem(.separator())
            let export=NSMenuItem(title:L("分段导出…"),action:#selector(splitMarkMenuAction(_:)),keyEquivalent:"")
            export.target=self; export.tag=5; export.isEnabled = !project.allClips.isEmpty; menu.addItem(export)
            return menu
        }
        if p.y <= 34,p.x >= leading,!project.allClips.isEmpty,project.duration > 1 {
            let time=ms(p.x)
            let menu=NSMenu(); menu.autoenablesItems=false
            let add=NSMenuItem(title:L("在此处添加分割线"),action:#selector(splitMarkMenuAction(_:)),keyEquivalent:"")
            add.target=self; add.tag=2; add.representedObject=NSNumber(value:time)
            add.isEnabled = time > 0 && time < project.duration; menu.addItem(add)
            let textInput=NSMenuItem(title:L("输入多行切点…"),action:#selector(splitMarkMenuAction(_:)),keyEquivalent:"")
            textInput.target=self; textInput.tag=6; menu.addItem(textInput)
            let batch=NSMenuItem(title:L("批量添加分割线…"),action:#selector(splitMarkMenuAction(_:)),keyEquivalent:"")
            batch.target=self; batch.tag=3; menu.addItem(batch)
            if project.hasSplitMarks {
                let clear=NSMenuItem(title:L("清除全部分割线"),action:#selector(splitMarkMenuAction(_:)),keyEquivalent:"")
                clear.target=self; clear.tag=4; menu.addItem(clear)
            }
            menu.addItem(.separator())
            let export=NSMenuItem(title:L("分段导出…"),action:#selector(splitMarkMenuAction(_:)),keyEquivalent:"")
            export.target=self; export.tag=5; menu.addItem(export)
            return menu
        }
        guard let id=trackID(at:p.y),
              let index=project.layerTracks.firstIndex(where:{$0[0].trackIdentifier == id}) else { return nil }
        let menu=NSMenu(); menu.autoenablesItems=false
        for (action,title) in [L("删除轨道"),L("上移轨道"),L("下移轨道")].enumerated() {
            let item=NSMenuItem(title:title,action:#selector(videoTrackMenuAction(_:)),keyEquivalent:"")
            item.target=self; item.tag=action; item.representedObject=id.uuidString
            item.isEnabled = !project.layerTracks[index][0].isLocked
            if action>0 {
                let adjacent=index+(action == 1 ? -1 : 1)
                item.isEnabled = item.isEnabled && project.layerTracks.indices.contains(adjacent) && !project.layerTracks[adjacent][0].isLocked
            }
            menu.addItem(item)
        }
        return menu
    }
    @objc private func splitMarkMenuAction(_ sender: NSMenuItem) {
        let time=(sender.representedObject as? NSNumber)?.int64Value
        switch sender.tag {
        case 0: if let time { seek?(time) }
        case 1: if let time { removeSplitMark?(time) }
        case 2: if let time { addSplitMark?(time) }
        case 3: openBatchSplitMarks?()
        case 4: clearSplitMarks?()
        case 5: openSplitExport?()
        case 6: openTextSplitMarks?()
        default: break
        }
    }
    @objc private func videoTrackMenuAction(_ sender: NSMenuItem) {
        guard let raw=sender.representedObject as? String,let id=UUID(uuidString:raw) else { return }
        editVideoTrack?(id,sender.tag)
    }
    @objc private func layerControlPressed(_ sender: NSButton) {
        guard let raw=sender.identifier?.rawValue,let id=UUID(uuidString:raw) else { return }
        toggleLayerTrackControl?(id,sender.tag)
    }
    /// Track header: each row has a card holding a coloured dot, the name and, below it, the track buttons,
    /// centred vertically in the row.
    func subtitleRowY(_ row: Int) -> CGFloat { 43+CGFloat(row)*44 }
    /// The subtitle language or text track whose 40 pt row contains `y`.
    func subtitleRow(at y: CGFloat) -> (language: Language,trackID: UUID?)? {
        let row=Int(floor((y-43)/44))
        guard y>=43,y-subtitleRowY(row)<40 else { return nil }
        if row<subtitleRowCount { return project.subtitleLanguages.indices.contains(row) ? (project.subtitleLanguages[row],nil) : nil }
        let track=row-subtitleRowCount
        return project.tracks.indices.contains(track) ? (.zh,project.tracks[track].id) : nil
    }
    private func headerCard(row: CGFloat, height: CGFloat) -> CGRect { CGRect(x:4,y:row,width:leading-10,height:height) }
    private func headerContentTop(row: CGFloat, height: CGFloat, buttons: Bool) -> CGFloat { row+(height-(buttons ? 36 : 15))/2 }
    private func headerButtonFrame(_ index: Int, row: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x:9+CGFloat(index)*21,y:headerContentTop(row:row,height:height,buttons:true)+18,width:20,height:18)
    }
    private func headerSymbol(_ name: String, _ description: String) -> NSImage? {
        if let cached=Self.symbolCache[name] { return cached }
        guard let image=NSImage(systemSymbolName:name,accessibilityDescription:description)?.withSymbolConfiguration(.init(pointSize:11,weight:.regular)) else { return nil }
        Self.symbolCache[name]=image
        return image
    }
    @objc private func trackControlPressed(_ sender: NSButton) { toggleVideoTrackControl?(sender.tag) }
    @objc private func subtitleControlPressed(_ sender: NSButton) {
        guard let key=sender.identifier?.rawValue else { return }
        if let language=Language(rawValue:key) { toggleSubtitleTrackControl?(language,nil,sender.tag) }
        else if let id=UUID(uuidString:key) { toggleSubtitleTrackControl?(nil,id,sender.tag) }
    }
    var leading: CGFloat=InterfaceLanguage.current == .en ? 128 : 116
    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }
    func x(_ ms: Int64) -> CGFloat { leading+CGFloat(ms)/1000*pointsPerSecond }
    func ms(_ x: CGFloat) -> Int64 { max(0,min(project.duration,Int64(max(0,x-leading)/pointsPerSecond*1000))) }
    var layerY: CGFloat { 51+CGFloat(subtitleRowCount+project.tracks.count)*44 }
    var videoY: CGFloat { layerY+CGFloat(project.layerTracks.count)*(videoHeight+11) }
    func videoRowY(_ id: UUID) -> CGFloat { project.layerTracks.firstIndex(where:{$0.contains(where:{$0.id == id})}).map{layerY+CGFloat($0)*(videoHeight+11)} ?? videoY }
    func trackID(at y: CGFloat) -> UUID? {
        project.layerTracks.first(where:{ let row=videoRowY($0[0].id); return y>=row && y<row+videoHeight })?.first?.trackIdentifier
    }
    var newLayerY: CGFloat { videoY+videoHeight+11+CGFloat(project.music.count)*44 }
    var contentHeight: CGFloat { newLayerY+60 }
    func rect(_ cue: Cue) -> CGRect {
        let row=cue.trackID.flatMap { id in project.tracks.firstIndex(where:{$0.id == id}) }.map{$0+subtitleRowCount} ?? (project.subtitleLanguages.firstIndex(of:cue.language) ?? 0)
        return CGRect(x:x(cue.start),y:47+CGFloat(row)*44,width:max(2,x(cue.end)-x(cue.start)),height:32)
    }
    private func edgeHandle(_ cue: Cue, left: Bool) -> CGRect {
        let r=rect(cue)
        return CGRect(x:(left ? r.minX : r.maxX)-5,y:r.minY-2,width:10,height:r.height+4)
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        guard editingEnabled else { return }
        let subLanguages=project.subtitleLanguages
        let subCount=subtitleTracksRequested || project.cues.contains(where: { $0.trackID == nil }) ? subLanguages.count : 0
        let tracks=project.tracks
        let trackRowMap=Dictionary(uniqueKeysWithValues:tracks.enumerated().map { ($0.element.id,$0.offset+subCount) })
        let languageRowMap=Dictionary(uniqueKeysWithValues:subLanguages.enumerated().map { ($0.element,$0.offset) })
        let hiddenTrackIDs=Set(tracks.compactMap { $0.isHidden ? $0.id : nil })
        func cueRect(_ cue: Cue) -> CGRect {
            let row=cue.trackID.flatMap { trackRowMap[$0] } ?? (languageRowMap[cue.language] ?? 0)
            return CGRect(x:x(cue.start),y:47+CGFloat(row)*44,width:max(2,x(cue.end)-x(cue.start)),height:32)
        }
        var selectedCueRect: CGRect?
        for cue in project.cues {
            let isVisible=cue.trackID.map { !hiddenTrackIDs.contains($0) } ?? project.visible(cue.language)
            guard isVisible else { continue }
            let r=cueRect(cue)
            addCursorRect(r,cursor:.openHand)
            if cue.id == selected { selectedCueRect=r }
        }
        if let r=selectedCueRect {
            addCursorRect(CGRect(x:r.minX-5,y:r.minY-2,width:10,height:r.height+4),cursor:.resizeLeftRight)
            addCursorRect(CGRect(x:r.maxX-5,y:r.minY-2,width:10,height:r.height+4),cursor:.resizeLeftRight)
        }
        for mark in project.splitPoints {
            addCursorRect(CGRect(x:x(mark)-8,y:10,width:16,height:26),cursor:.resizeLeftRight)
        }
    }
    private static let truncatingParagraph: NSParagraphStyle = {
        let p=NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail; return p
    }()
    private static let mono10Font=NSFont.monospacedSystemFont(ofSize:10,weight:.medium)
    private static let captionFont=NSFont.systemFont(ofSize:11,weight:.medium)
    private static let headerFont=NSFont.systemFont(ofSize:11,weight:.semibold)
    private static let whiteCaptionAttrs: [NSAttributedString.Key:Any]=[.font:captionFont,.foregroundColor:NSColor.white,.paragraphStyle:truncatingParagraph]
    private static let dimWhiteCaptionAttrs: [NSAttributedString.Key:Any]=[.font:captionFont,.foregroundColor:NSColor.white.withAlphaComponent(0.5),.paragraphStyle:truncatingParagraph]
    private static let whiteMonoAttrs: [NSAttributedString.Key:Any]=[.font:mono10Font,.foregroundColor:NSColor.white,.paragraphStyle:truncatingParagraph]

    override func draw(_ dirtyRect: NSRect) {
        Theme.palette.timeline.setFill(); dirtyRect.fill()
        let subLanguages=project.subtitleLanguages
        let subCount=subtitleTracksRequested || project.cues.contains(where: { $0.trackID == nil }) ? subLanguages.count : 0
        let tracks=project.tracks
        let trackRowMap=Dictionary(uniqueKeysWithValues:tracks.enumerated().map { ($0.element.id,$0.offset+subCount) })
        let languageRowMap=Dictionary(uniqueKeysWithValues:subLanguages.enumerated().map { ($0.element,$0.offset) })
        let hiddenTrackIDs=Set(tracks.compactMap { $0.isHidden ? $0.id : nil })
        let layerTracks=project.layerTracks
        let baseLayerY=51+CGFloat(subCount+tracks.count)*44
        let mainVideoY=baseLayerY+CGFloat(layerTracks.count)*(videoHeight+11)
        var videoRowMap: [UUID:CGFloat]=[:]
        for (i,track) in layerTracks.enumerated() {
            let rowY=baseLayerY+CGFloat(i)*(videoHeight+11)
            for layer in track { videoRowMap[layer.id]=rowY }
        }
        let renderPlacements=project.renderPlacements
        let musicList=project.music
        let bottomNewLayerY=mainVideoY+videoHeight+11+CGFloat(musicList.count)*44
        func cueRect(_ cue: Cue) -> CGRect {
            let row=cue.trackID.flatMap { trackRowMap[$0] } ?? (languageRowMap[cue.language] ?? 0)
            return CGRect(x:x(cue.start),y:47+CGFloat(row)*44,width:max(2,x(cue.end)-x(cue.start)),height:32)
        }
        func cueVisible(_ cue: Cue) -> Bool {
            cue.trackID.map { !hiddenTrackIDs.contains($0) } ?? project.visible(cue.language)
        }
        func rowYForClip(_ id: UUID) -> CGFloat { videoRowMap[id] ?? mainVideoY }
        // Rows holding the selected cue or video clip get a band and an accent bar in the header.
        var selectedRows: [ClosedRange<CGFloat>]=[]
        let selectedCue=selected.flatMap { id in project.cues.first(where:{ $0.id == id && cueVisible($0) }) }
        if let cue=selectedCue { let r=cueRect(cue); selectedRows.append(r.minY-4...r.maxY+4) }
        let selectedPlacement=selectedClip.flatMap { id in renderPlacements.first(where:{ $0.clip.id == id }) }
        if let p=selectedPlacement { let y=rowYForClip(p.clip.id); selectedRows.append(y...y+videoHeight) }
        for row in selectedRows {
            let band=CGRect(x:leading,y:row.lowerBound,width:bounds.width-leading,height:row.upperBound-row.lowerBound)
            if band.intersects(dirtyRect) {
                themeText.withAlphaComponent(0.04).setFill(); band.fill()
            }
        }
        let paragraph=Self.truncatingParagraph
        let mono10=Self.mono10Font
        let captionFont=Self.captionFont
        let headerFont=Self.headerFont
        let mutedMonoAttrs: [NSAttributedString.Key:Any]=[.font:mono10,.foregroundColor:muted,.paragraphStyle:paragraph]
        func text(_ s: String, _ rect: CGRect, _ color: NSColor = muted, _ size: CGFloat=10) {
            (s as NSString).draw(in:rect,withAttributes:[.font:size == 11 ? captionFont : mono10,.foregroundColor:color,.paragraphStyle:paragraph])
        }
        let cueColors: [Language:NSColor]=[.fr:Theme.rgb(0x6153AB),.zh:Theme.rgb(0xA45237),.en:Theme.rgb(0x3764A7)]
        let textTrackColor=Theme.rgb(0x107575)
        if dirtyRect.minX < leading {
            Theme.palette.timelineHeader.setFill(); CGRect(x:0,y:0,width:leading-2,height:bounds.height).fill()
            themeText.withAlphaComponent(0.06).setFill(); CGRect(x:leading-2,y:0,width:1,height:bounds.height).fill()
            func header(_ title: String, row: CGFloat, height: CGFloat, color: NSColor, buttons: Bool, dimmed: Bool=false) {
                let card=headerCard(row:row,height:height)
                guard card.intersects(dirtyRect) else { return }
                let selected=selectedRows.contains { abs($0.lowerBound-row)<6 }
                (selected ? accent.withAlphaComponent(0.16) : themeText.withAlphaComponent(0.035)).setFill()
                NSBezierPath(roundedRect:card,xRadius:6,yRadius:6).fill()
                if selected { accent.setFill(); NSBezierPath(roundedRect:CGRect(x:card.minX,y:card.minY+6,width:3,height:card.height-12),xRadius:1.5,yRadius:1.5).fill() }
                let top=headerContentTop(row:row,height:height,buttons:buttons)
                color.withAlphaComponent(dimmed ? 0.4 : 1).setFill(); NSBezierPath(ovalIn:CGRect(x:card.minX+8,y:top+4.5,width:6,height:6)).fill()
                let label=Theme.palette.text.withAlphaComponent(selected ? 1 : dimmed ? 0.4 : 0.8)
                (title as NSString).draw(in:CGRect(x:card.minX+19,y:top,width:card.width-23,height:15),withAttributes:[.font:headerFont,.foregroundColor:label,.paragraphStyle:paragraph])
            }
            let videoColor=NSColor(srgbRed:0.20,green:0.77,blue:0.79,alpha:1)
            if subCount > 0 {
                for (i,language) in subLanguages.enumerated() {
                    header(language.rawValue.uppercased()+" · "+language.title,row:subtitleRowY(i),height:40,color:Theme.mix(cueColors[language] ?? textTrackColor,Theme.palette.text,0.28),buttons:true,dimmed:!project.visible(language))
                }
            }
            for (i,track) in tracks.enumerated() { header(track.name,row:subtitleRowY(subCount+i),height:40,color:.systemTeal,buttons:true,dimmed:track.isHidden) }
            header(L("视频")+" 1",row:mainVideoY,height:videoHeight,color:videoColor,buttons:true,dimmed:project.isVideoHidden)
            for (i,track) in layerTracks.enumerated() {
                header(L("视频")+" \(layerTracks.count-i+1)",row:baseLayerY+CGFloat(i)*(videoHeight+11),height:videoHeight,color:videoColor,buttons:true,dimmed:track[0].hidden)
            }
            for i in musicList.indices { header(L("音乐")+" \(i+1)",row:mainVideoY+videoHeight+11+CGFloat(i)*44,height:32,color:.systemGreen,buttons:false) }
        }
        let step: Int = pointsPerSecond > 45 ? 1 : (pointsPerSecond > 15 ? 5 : 10)
        // Continue the ruler through the unused canvas without extending project duration.
        let first=max(0,Int((dirtyRect.minX-leading-55)/pointsPerSecond)/step*step)
        let last=Int((dirtyRect.maxX-leading)/pointsPerSecond)+1
        if first <= last {
            let tickColor=Theme.palette.grid
            var tickRects: [CGRect]=[]
            tickRects.reserveCapacity((last-first)/step+1)
            for sec in stride(from:first,through:last,by:step) {
                let px=x(Int64(sec)*1000)
                tickRects.append(CGRect(x:px,y:28,width:1,height:bounds.height-28))
            }
            tickColor.setFill()
            if let cg=NSGraphicsContext.current?.cgContext { cg.fill(tickRects) }
            if dirtyRect.minY < 34 {
                let spacing=CGFloat(step)*pointsPerSecond/5
                for sec in stride(from:first,through:last,by:step) {
                    let px=x(Int64(sec)*1000)
                    (String(format:"%02d:%02d",sec/60,sec%60) as NSString).draw(in:CGRect(x:px+4,y:8,width:55,height:16),withAttributes:mutedMonoAttrs)
                    muted.withAlphaComponent(0.45).setFill()
                    for i in 1...4 {
                        CGRect(x:round(px+CGFloat(i)*spacing),y:28,width:1,height:4).fill()
                    }
                }
            }
        }
        // Hidden rows stay on the timeline, dimmed, like hidden video tracks.
        for cue in project.cues where cue.trackID != nil || subCount > 0 {
            let r=cueRect(cue)
            guard r.intersects(dirtyRect) else { continue }
            let visible=cueVisible(cue)
            let fill=cue.trackID == nil ? cueColors[cue.language] ?? textTrackColor : textTrackColor
            fill.withAlphaComponent(visible ? 1 : 0.35).setFill()
            NSBezierPath(roundedRect:r,xRadius:5,yRadius:5).fill()
            (cue.text as NSString).draw(in:r.insetBy(dx:7,dy:8),withAttributes:visible ? Self.whiteCaptionAttrs : Self.dimWhiteCaptionAttrs)
        }
        let clipBgColor=NSColor(srgbRed:0.02,green:0.29,blue:0.31,alpha:1)
        let waveBgColor=NSColor(srgbRed:0.02,green:0.36,blue:0.38,alpha:1)
        let waveBarColor=NSColor(srgbRed:0.20,green:0.77,blue:0.79,alpha:1)
        let cgContext=NSGraphicsContext.current?.cgContext
        for p in renderPlacements {
            let videoY=rowYForClip(p.clip.id)
            let r=CGRect(x:x(p.start),y:videoY,width:max(2,x(p.end)-x(p.start)),height:videoHeight)
            guard r.intersects(dirtyRect) else { continue }
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect:r.insetBy(dx:1,dy:0),xRadius:4,yRadius:4).addClip()
            clipBgColor.setFill(); r.fill()
            if let images=pictureOverride.map({ [$0] }) ?? clipThumbnails[p.clip.id],!images.isEmpty {
                let fallbackImage=images.first(where:{ $0 != nil }) ?? nil
                NSGraphicsContext.saveGraphicsState(); NSBezierPath(rect:r).addClip()
                let firstTile=max(0,Int((dirtyRect.minX-r.minX)/90)),lastTile=min(Int(r.width/90),Int((dirtyRect.maxX-r.minX)/90))
                if firstTile<=lastTile { for i in firstTile...lastTile {
                    let ratio=min(0.999,(CGFloat(i)*90+45)/max(1,r.width))
                    let index=min(images.count-1,Int(ratio*CGFloat(images.count)))
                    guard let image=images[index] ?? fallbackImage else { continue }
                    let tile=CGRect(x:r.minX+CGFloat(i)*90,y:videoY+19,width:89,height:40)
                    // Fill each tile without stretching portrait footage.
                    let scale=max(tile.width/image.size.width,tile.height/image.size.height)
                    let sourceSize=CGSize(width:tile.width/scale,height:tile.height/scale)
                    let source=CGRect(x:(image.size.width-sourceSize.width)/2,y:(image.size.height-sourceSize.height)/2,width:sourceSize.width,height:sourceSize.height)
                    image.draw(in:tile,from:source,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
                } }
                NSGraphicsContext.restoreGraphicsState()
            }
            let title=URL(fileURLWithPath:p.clip.path).lastPathComponent+"  "+SRT.timestamp(p.clip.duration).replacingOccurrences(of:",",with:".")+(p.clip.hasSpeedChange ? "  ⏩ "+p.clip.speedDescription : "")
            (title as NSString).draw(in:CGRect(x:r.minX+5,y:videoY+2,width:max(1,r.width-10),height:16),withAttributes:Self.whiteMonoAttrs)
            let wave=CGRect(x:r.minX,y:videoY+60,width:r.width,height:16)
            waveBgColor.setFill(); wave.fill()
            waveBarColor.setFill()
            CGRect(x:wave.minX,y:wave.midY,width:wave.width,height:0.5).fill()
            if let peaks=clipWaveforms[p.clip.id],!peaks.isEmpty {
                let start=max(0,Int((dirtyRect.minX-r.minX)/2)),end=min(Int(ceil(r.width/2)),Int(ceil((dirtyRect.maxX-r.minX)/2)))
                if start<end {
                    let peakCount=peaks.count
                    let invWidth=CGFloat(peakCount)/max(1,r.width)
                    var bars: [CGRect]=[]
                    bars.reserveCapacity(end-start)
                    for bar in start..<end {
                        let lo=min(peakCount-1,Int(CGFloat(bar*2)*invWidth))
                        let hi=min(peakCount,max(lo+1,Int(CGFloat(bar*2+2)*invWidth)))
                        var maxAmp: Float=0
                        for idx in lo..<hi { let v=peaks[idx]; if v>maxAmp { maxAmp=v } }
                        let height=max(0.5,min(14,sqrt(CGFloat(maxAmp))*14))
                        bars.append(CGRect(x:r.minX+CGFloat(bar*2),y:wave.midY-height/2,width:1,height:height))
                    }
                    cgContext?.fill(bars)
                }
            }
            if p.clip.transition>0 {
                let transition=CGRect(x:r.minX,y:videoY,width:CGFloat(p.clip.transition)/1000*pointsPerSecond,height:videoHeight)
                NSColor.systemOrange.withAlphaComponent(0.45).setFill(); transition.fill()
                text(L("叠化"),transition.insetBy(dx:3,dy:5),.white)
            }
            NSGraphicsContext.restoreGraphicsState()
        }
        let dropRect=CGRect(x:leading+8,y:bottomNewLayerY,width:max(10,bounds.width-leading-16),height:44)
        if dropRect.intersects(dirtyRect) {
            let path=NSBezierPath(roundedRect:dropRect,xRadius:7,yRadius:7)
            accent.withAlphaComponent(layerDropTime == nil ? 0.055 : 0.18).setFill(); path.fill()
            accent.withAlphaComponent(0.32).setStroke(); path.setLineDash([5,4],count:2,phase:0); path.stroke()
            let hint=project.clips.isEmpty ? L("拖入视频或音乐") : L("拖动视频到此处新建视频轨道")
            text(hint,dropRect.insetBy(dx:12,dy:14),accent,11)
        }
        if let time=layerDropTime {
            let row=dropTrackID.flatMap{ id in project.layers.first{$0.trackIdentifier == id} }.map{rowYForClip($0.id)} ?? bottomNewLayerY
            accent.setFill(); CGRect(x:x(time)-2,y:row,width:4,height:videoHeight).fill()
        }
        if let ghost=transferGhost {
            let color=validTransfer ? accent : NSColor.systemRed
            color.withAlphaComponent(0.35).setFill(); ghost.fill(); color.setStroke()
            let border=NSBezierPath(rect:ghost.insetBy(dx:1,dy:1)); border.lineWidth=2; border.stroke()
        }
        // Dark seams distinguish actual cuts from individual thumbnail tiles.
        var seamRects: [CGRect]=[]
        for p in renderPlacements {
            let videoY=rowYForClip(p.clip.id)
            let r=CGRect(x:x(p.start),y:videoY,width:max(2,x(p.end)-x(p.start)),height:videoHeight)
            guard r.insetBy(dx:-2,dy:-1).intersects(dirtyRect) else { continue }
            seamRects.append(CGRect(x:r.minX-1,y:r.minY,width:2,height:r.height))
            seamRects.append(CGRect(x:r.maxX-1,y:r.minY,width:2,height:r.height))
        }
        if !seamRects.isEmpty {
            Theme.palette.timeline.setFill()
            cgContext?.fill(seamRects)
        }
        // Selection is drawn last so adjoining clips cannot obscure its outline.
        if let p=selectedPlacement {
            let videoY=rowYForClip(p.clip.id)
            let r=CGRect(x:x(p.start),y:videoY,width:max(2,x(p.end)-x(p.start)),height:videoHeight)
            if r.insetBy(dx:-2,dy:-2).intersects(dirtyRect) {
                NSColor.white.setStroke()
                let border=NSBezierPath(roundedRect:r.insetBy(dx:1,dy:1),xRadius:4,yRadius:4)
                border.lineWidth=2; border.stroke()
                NSColor.white.setFill()
                for px in [r.minX+1,r.maxX-3] { CGRect(x:px,y:r.midY-8,width:2,height:16).fill() }
            }
        }
        // Draw selection after all clips so adjacent clips cannot cover its handles.
        if let cue=selectedCue {
            let r=cueRect(cue)
            if r.insetBy(dx:-8,dy:-4).intersects(dirtyRect) {
                themeText.setStroke()
                let border=NSBezierPath(roundedRect:r.insetBy(dx:-1,dy:-1),xRadius:4,yRadius:4)
                border.lineWidth=2; border.stroke()
                if !project.isLocked(cue) {
                    for left in [true,false] {
                        let handle=CGRect(x:(left ? r.minX : r.maxX)-5,y:r.minY-2,width:10,height:r.height+4)
                        NSColor.white.setFill(); NSBezierPath(roundedRect:handle,xRadius:3,yRadius:3).fill()
                        NSColor.black.withAlphaComponent(0.65).setFill()
                        CGRect(x:handle.midX-1,y:handle.midY-6,width:2,height:12).fill()
                    }
                }
            }
        }
        for (index,music) in musicList.enumerated() {
            let r=CGRect(x:x(music.start),y:mainVideoY+videoHeight+11+CGFloat(index)*44,width:max(2,x(music.start+music.duration)-x(music.start)),height:32)
            guard r.intersects(dirtyRect) else { continue }
            NSColor.systemGreen.withAlphaComponent(0.55).setFill(); NSBezierPath(roundedRect:r,xRadius:4,yRadius:4).fill()
            if let peaks=musicWaveforms[music.path],!peaks.isEmpty,music.sourceDuration>0 {
                drawMusicWaveform(peaks,music:music,in:r,dirty:dirtyRect)
            } else { requestMusicWaveform?(music) }
            text(URL(fileURLWithPath:music.path).lastPathComponent,r.insetBy(dx:7,dy:7),.white,11)
            if music.id == selectedMusic { NSColor.white.setStroke(); let border=NSBezierPath(rect:r.insetBy(dx:1,dy:1)); border.lineWidth=2; border.stroke() }
        }
        if !searchHits.isEmpty {
            let placementIDs=Set(renderPlacements.map(\.clip.id))
            var bands: [CGRect]=[], tiles: [CGRect]=[]
            for hit in searchHits {
                let band=CGRect(x:x(hit.start),y:24,width:max(3,x(hit.end)-x(hit.start)),height:4)
                if band.intersects(dirtyRect) { bands.append(band) }
                guard let id=hit.clipID,placementIDs.contains(id) else { continue }
                let tile=CGRect(x:band.minX,y:rowYForClip(id),width:band.width,height:videoHeight)
                if tile.intersects(dirtyRect) { tiles.append(tile) }
            }
            let mark=NSColor.systemYellow
            if !bands.isEmpty { mark.setFill(); cgContext?.fill(bands) }
            if !tiles.isEmpty {
                mark.withAlphaComponent(0.22).setFill(); cgContext?.fill(tiles)
                mark.setStroke()
                for tile in tiles { let edge=NSBezierPath(rect:tile.insetBy(dx:0.5,dy:0.5)); edge.lineWidth=1; edge.stroke() }
            }
        }
        if let index=dropIndex,index>=0 {
            let placements=project.placements
            let time=index<placements.count ? placements[index].start : (placements.last?.end ?? 0)
            let px=x(time); accent.setFill()
            CGRect(x:px-2,y:mainVideoY-6,width:4,height:videoHeight+12).fill()
            CGRect(x:px-6,y:mainVideoY-6,width:12,height:4).fill()
        }
        let splitMarks=displayedSplitMarks
        if !splitMarks.isEmpty,project.duration > 0 {
            let orange=NSColor.systemOrange
            let boundaries=[0]+splitMarks+[project.duration]
            if dirtyRect.minY < 34 {
                let badgeAttrs: [NSAttributedString.Key:Any]=[.font:NSFont.monospacedDigitSystemFont(ofSize:9.5,weight:.semibold),.foregroundColor:orange.withAlphaComponent(0.9)]
                for (i,pair) in zip(boundaries,boundaries.dropFirst()).enumerated() {
                    let leftX=x(pair.0), rightX=x(pair.1), width=rightX-leftX
                    guard width >= 38, rightX >= dirtyRect.minX, leftX <= dirtyRect.maxX else { continue }
                    let labelStr="#\(i+1)" as NSString
                    let size=labelStr.size(withAttributes:badgeAttrs)
                    labelStr.draw(at:NSPoint(x:leftX+(width-size.width)/2,y:20),withAttributes:badgeAttrs)
                }
            }
            for mark in splitMarks {
                let px=x(mark)
                guard px >= dirtyRect.minX-80 && px <= dirtyRect.maxX+80 else { continue }
                let dragging = splitMarkDrag?.current == mark
                let isSelected = dragging || (splitMarkDrag == nil && selectedSplitMark == mark)
                let line=NSBezierPath()
                line.lineWidth=isSelected ? 2 : 1.5
                line.setLineDash([5,4],count:2,phase:0)
                line.move(to:NSPoint(x:px,y:28))
                line.line(to:NSPoint(x:px,y:bounds.height))
                (isSelected ? orange : orange.withAlphaComponent(0.88)).setStroke()
                line.stroke()
                let tag=NSBezierPath()
                tag.move(to:NSPoint(x:px-5.5,y:14))
                tag.line(to:NSPoint(x:px+5.5,y:14))
                tag.line(to:NSPoint(x:px+5.5,y:23))
                tag.line(to:NSPoint(x:px,y:29))
                tag.line(to:NSPoint(x:px-5.5,y:23))
                tag.close()
                orange.setFill(); tag.fill()
                if isSelected {
                    NSColor.white.setStroke(); tag.lineWidth=1.4; tag.stroke()
                }
                NSColor.black.withAlphaComponent(0.45).setFill()
                CGRect(x:px-0.5,y:16.5,width:1,height:6).fill()
                if dragging {
                    let stamp=String(SRT.timestamp(mark).replacingOccurrences(of:",",with:".").prefix(10))
                    let attrs: [NSAttributedString.Key:Any]=[.font:mono10,.foregroundColor:NSColor.white]
                    let size=(stamp as NSString).size(withAttributes:attrs)
                    let pillX=min(bounds.width-size.width-14,px+9)
                    let pill=CGRect(x:max(leading,pillX),y:3,width:size.width+10,height:16)
                    orange.setFill(); NSBezierPath(roundedRect:pill,xRadius:4,yRadius:4).fill()
                    (stamp as NSString).draw(at:NSPoint(x:pill.minX+5,y:pill.minY+2),withAttributes:attrs)
                }
            }
        }
        if fileDropHighlighted {
            accent.withAlphaComponent(0.12).setFill(); visibleRect.fill()
            accent.setStroke(); let border=NSBezierPath(roundedRect:visibleRect.insetBy(dx:2,dy:2),xRadius:6,yRadius:6); border.lineWidth=2; border.stroke()
        }
    }
    /// Mirrored bars for the used source range [sourceStart, sourceEnd), one bar per 2 pt, scaled by volume
    /// (with a floor so quiet music stays visible).
    private func drawMusicWaveform(_ peaks: [Float],music: BackgroundMusic,in r: CGRect,dirty: CGRect) {
        let start=max(0,Int((dirty.minX-r.minX)/2)),end=min(Int(ceil(r.width/2)),Int(ceil((dirty.maxX-r.minX)/2)))
        guard start<end,music.duration>0 else { return }
        let perMs=Double(peaks.count)/Double(music.sourceDuration)
        let msPerBar=Double(music.duration)/Double(max(1,r.width/2))
        let maxHeight=(r.height-6)*CGFloat(0.35+0.65*min(1,max(0,music.volume)))
        var bars: [CGRect]=[]; bars.reserveCapacity(end-start)
        for bar in start..<end {
            let a=Double(music.sourceStart)+Double(bar)*msPerBar
            let lo=min(peaks.count-1,max(0,Int(a*perMs))),hi=min(peaks.count,max(lo+1,Int((a+msPerBar)*perMs)))
            var amp: Float=0
            for i in lo..<hi where peaks[i]>amp { amp=peaks[i] }
            let height=max(0.5,min(maxHeight,sqrt(CGFloat(amp))*maxHeight))
            bars.append(CGRect(x:r.minX+CGFloat(bar*2),y:r.midY-height/2,width:1,height:height))
        }
        NSColor.white.withAlphaComponent(0.45).setFill()
        NSGraphicsContext.current?.cgContext.fill(bars)
    }
    /// Clicking a track name selects that row's clip at the playhead, or its first clip.
    func selectRow(at y: CGFloat) {
        let cues=project.cues.filter { project.visible($0) && (rect($0).minY-6..<rect($0).maxY+6).contains(y) }.sorted { $0.start<$1.start }
        if let cue=cues.first(where:{ $0.start<=current && current<$0.end }) ?? cues.first { select?(cue.id); return }
        let clips=project.renderPlacements.filter { (videoRowY($0.clip.id)..<videoRowY($0.clip.id)+videoHeight).contains(y) }.sorted { $0.start<$1.start }
        if let p=clips.first(where:{ $0.start<=current && current<$0.end }) ?? clips.first { selectVideo?(p.clip.id); selectedClip=p.clip.id; needsDisplay=true }
    }
    func musicRect(_ music: BackgroundMusic) -> CGRect {
        let index=project.music.firstIndex(where:{$0.id == music.id}) ?? 0
        return CGRect(x:x(music.start),y:videoY+videoHeight+11+CGFloat(index)*44,width:max(2,x(music.start+music.duration)-x(music.start)),height:32)
    }
    override func mouseDown(with event: NSEvent) {
        let p=convert(event.locationInWindow,from:nil)
        guard editingEnabled else { return }
        window?.makeFirstResponder(self)
        if let mark=splitMark(at:p,allowBody:false) {
            selectedSplitMark=mark; selectSplitMark?(mark)
            if event.clickCount == 2 { seek?(mark); return }
            splitMarkDrag=(mark,mark,p.x,false); needsDisplay=true; return
        }
        if event.clickCount == 2,p.y <= 32,p.x >= leading,!project.allClips.isEmpty,project.duration > 1 {
            addSplitMark?(ms(p.x)); return
        }
        if let music=project.music.first(where:{ musicRect($0).contains(p) || (p.x<leading && (musicRect($0).minY...musicRect($0).maxY).contains(p.y)) }) {
            if p.x>=leading { seek?(ms(p.x)) }; selectMusic?(music.id); selectedMusic=music.id
            if event.clickCount == 2 { editMusic?(); return }
            let r=musicRect(music); musicDrag=(music,p.x,p.x-r.minX<8 ? -1 : r.maxX-p.x<8 ? 1 : 0); needsDisplay=true; return
        }
        if let p=project.renderPlacements.reversed().first(where:{CGRect(x:x($0.start),y:videoRowY($0.clip.id),width:x($0.end)-x($0.start),height:videoHeight).contains(p)}) {
            selectVideo?(p.clip.id); selectedClip=p.clip.id
            let point=convert(event.locationInWindow,from:nil)
            seek?(ms(point.x))
            if event.clickCount == 2 { if project.layers.contains(where:{$0.id == p.clip.id}) || !project.isVideoLocked { editVideo?() }; return }
            let mode=abs(point.x-x(p.start))<8 ? -1 : abs(point.x-x(p.end))<8 ? 1 : 0
            if mode == 0 {
                let locked=project.layers.first(where:{$0.id == p.clip.id})?.isLocked ?? project.isVideoLocked
                if !locked { bodyDrag=(p.clip.id,point.x,point.y,p.start,project); bodyHasDragged=false; pendingTransfer=nil; transferGhost=nil }
                needsDisplay=true; return
            }
            if let layer=project.layers.first(where:{$0.id == p.clip.id}) { if !layer.isLocked { layerDrag=(layer,point.x,mode); pendingLayerMove=nil } }
            else if !project.isVideoLocked { videoDrag=(p.clip,point.x,mode) }
            needsDisplay=true; return
        }
        if p.x<leading,p.y>32 { selectRow(at:p.y); return }
        if let cue=project.cues.first(where:{$0.id == selected && project.visible($0)}),
           edgeHandle(cue,left:true).contains(p) || edgeHandle(cue,left:false).contains(p) {
            let left=abs(p.x-rect(cue).minX) <= abs(p.x-rect(cue).maxX)
            select?(cue.id); if !project.isLocked(cue) { drag=(cue,p.x,left ? -1 : 1) }
        } else if let cue=project.cues.first(where:{project.visible($0) && rect($0).contains(p)}) {
            select?(cue.id); let r=rect(cue)
            let edge=min(7,r.width/3)
            if !project.isLocked(cue) { drag=(cue,p.x,p.x-r.minX < edge ? -1 : (r.maxX-p.x < edge ? 1 : 0)) }
        } else if event.clickCount == 2,p.x>=leading,let row=subtitleRow(at:p.y) {
            addCue?(row.language,row.trackID,ms(p.x))
        } else if let mark=splitMark(at:p,allowBody:true) {
            selectedSplitMark=mark; selectSplitMark?(mark)
            if event.clickCount == 2 { seek?(mark); return }
            splitMarkDrag=(mark,mark,p.x,false); needsDisplay=true
        } else { seek?(ms(p.x)); if p.y>32 { onDeselect?() } }
    }
    override func mouseDragged(with event: NSEvent) {
        guard editingEnabled else { return }
        let p=convert(event.locationInWindow,from:nil)
        if let drag=splitMarkDrag {
            let moved=drag.moved || abs(p.x-drag.originX)>2
            guard moved else { return }
            let raw=drag.original+Int64((p.x-drag.originX)/pointsPerSecond*1000)
            let clamped=max(1,min(max(1,project.duration-1),raw))
            splitMarkDrag=(drag.original,clamped,drag.originX,true)
            seek?(clamped)
            needsDisplay=true; autoscroll(with:event); return
        }
        if let g=bodyDrag {
            guard bodyHasDragged || hypot(p.x-g.origin,p.y-g.originY)>2 else { return }; bodyHasDragged=true
            let destination:VideoTrackDestination
            let row:CGFloat
            if p.y>=newLayerY { destination = .newTrack; row=newLayerY }
            else if p.y>=videoY && p.y<videoY+videoHeight { destination = .main; row=videoY }
            else if let id=trackID(at:p.y),let track=project.layers.first(where:{$0.trackIdentifier == id}) { destination = .track(id); row=videoRowY(track.id) }
            else { pendingTransfer=nil; transferGhost=nil; needsDisplay=true; return }
            let time=max(0,g.start+Int64((p.x-g.origin)/pointsPerSecond*1000))
            let duration=g.base.allClips.first(where:{$0.id == g.id})?.duration ?? 0
            transferGhost=CGRect(x:x(time),y:row,width:max(2,CGFloat(duration)/1000*pointsPerSecond),height:videoHeight)
            validTransfer=(try? g.base.transferringClip(g.id,to:destination,at:time)) != nil
            pendingTransfer=validTransfer ? (destination,time) : nil
            frame.size.width=max(frame.width,x(time+duration)+120)
            frame.size.height=max(frame.height,row+videoHeight+12)
            needsDisplay=true; autoscroll(with:event); return
        }
        if let (original,origin,mode)=musicDrag,let index=project.music.firstIndex(where:{$0.id == original.id}) {
            let delta=Int64((p.x-origin)/pointsPerSecond*1000); var value=original
            if mode == 0 { value.start=max(0,min(max(0,project.duration-1),original.start+delta)) }
            else if mode == -1 {
                let change=max(-min(original.start,original.sourceStart),min(original.duration-1,delta)); value.start+=change; value.sourceStart+=change
            } else { value.sourceEnd=max(original.sourceStart+1,min(original.sourceDuration,original.sourceEnd+delta)) }
            project.backgroundMusic?[index]=value; needsDisplay=true; return
        }
        if let (original,origin,mode)=layerDrag {
            let delta=Int64((p.x-origin)/pointsPerSecond*1000); var value=original
            if mode == -1 {
                // Speed-aware: the drag distance is timeline time, the trim is in source time.
                let (clip,change)=original.clip.movingStart(by:max(-original.start,delta))
                value.clip=clip; value.start=max(0,original.start+change)
            } else { value.clip=original.clip.movingEnd(by:delta) }
            if let next=try? project.replacingLayer(value) {
                pendingLayerMove=value
                if value.trackIdentifier == original.trackIdentifier { project=next }
                needsDisplay=true
            }
            return
        }
        if let (original,origin,mode)=videoDrag {
            let delta=Int64((p.x-origin)/pointsPerSecond*1000)
            var clips=project.clips
            guard let i=clips.firstIndex(where:{$0.id == original.id}) else { return }
            clips[i]=mode == -1 ? original.movingStart(by:delta).0 : original.movingEnd(by:delta)
            if let next=try? project.replacingClips(clips) { project=next; needsDisplay=true }
            return
        }
        guard let (original,origin,mode)=drag,let index=project.cues.firstIndex(where:{$0.id == original.id}) else { seek?(ms(p.x)); return }
        let delta=Int64((p.x-origin)/pointsPerSecond*1000), range=project.allowedRange(for:original)
        var cue=original
        if mode == -1 { cue.start=max(range.lowerBound,min(original.end-1,original.start+delta)) }
        else if mode == 1 { cue.end=min(range.upperBound,max(original.start+1,original.end+delta)) }
        else { cue.start=max(range.lowerBound,min(range.upperBound-(original.end-original.start),original.start+delta)); cue.end=cue.start+(original.end-original.start) }
        project.cues[index]=cue; needsDisplay=true
    }
    override func mouseUp(with event: NSEvent) {
        if let drag=splitMarkDrag {
            splitMarkDrag=nil
            if drag.moved && drag.current != drag.original { moveSplitMark?(drag.original,drag.current) }
            needsDisplay=true; window?.invalidateCursorRects(for:self); return
        }
        if let g=bodyDrag {
            guard bodyHasDragged else { bodyDrag=nil; return }
            mouseDragged(with:event)
            let pending=pendingTransfer
            bodyDrag=nil; pendingTransfer=nil; transferGhost=nil
            if let (destination,time)=pending { transferVideoClip?(g.id,destination,time) }
            needsDisplay=true; return
        }
        if layerDrag != nil { layerDrag=nil; if let value=pendingLayerMove { moveVideoLayer?(value) }; pendingLayerMove=nil; needsDisplay=true; return }
        if let (music,_,_)=musicDrag,let value=project.music.first(where:{$0.id == music.id}) { musicDrag=nil; moveMusic?(value); return }
        if let (clip,_,_)=videoDrag,let value=project.clips.first(where:{$0.id == clip.id}) {
            videoDrag=nil; editVideoRange?(clip.id,value.sourceStart,value.sourceEnd); return
        }
        if let (cue,_,_)=drag,let value=project.cues.first(where:{$0.id == cue.id}) { if value.start != cue.start || value.end != cue.end { edit?(cue.id,value.start,value.end) } }; drag=nil; window?.invalidateCursorRects(for:self)
    }
}

/// Brackets with a center cut; dotted brackets indicate the side being removed.
func timelineCutIcon(_ mode: Int) -> NSImage {
    let image=NSImage(size:NSSize(width:20,height:18),flipped:false) { _ in
        NSColor.labelColor.setStroke()
        let cut=NSBezierPath(); cut.lineWidth=1.5
        cut.move(to:NSPoint(x:10,y:2)); cut.line(to:NSPoint(x:10,y:16)); cut.stroke()
        for isLeft in [true,false] {
            let path=NSBezierPath(); path.lineWidth=1.5
            let edge: CGFloat=isLeft ? 3 : 17, inner: CGFloat=isLeft ? 7 : 13
            path.move(to:NSPoint(x:inner,y:3)); path.line(to:NSPoint(x:edge,y:3))
            path.line(to:NSPoint(x:edge,y:15)); path.line(to:NSPoint(x:inner,y:15))
            if (mode == 1 && isLeft) || (mode == 2 && !isLeft) { path.setLineDash([1.5,1.5],count:2,phase:0) }
            path.stroke()
        }
        return true
    }
    image.isTemplate=true; return image
}

/// Dashed split line with top marker diamond and a small plus sign.
func timelineSplitMarkIcon() -> NSImage {
    let image=NSImage(size:NSSize(width:20,height:18),flipped:false) { _ in
        NSColor.labelColor.setStroke(); NSColor.labelColor.setFill()
        let line=NSBezierPath(); line.lineWidth=1.5
        line.setLineDash([2.5,2],count:2,phase:0)
        line.move(to:NSPoint(x:7,y:2)); line.line(to:NSPoint(x:7,y:12)); line.stroke()
        let diamond=NSBezierPath()
        diamond.move(to:NSPoint(x:7,y:16.5)); diamond.line(to:NSPoint(x:10.5,y:13.5))
        diamond.line(to:NSPoint(x:7,y:10.5)); diamond.line(to:NSPoint(x:3.5,y:13.5)); diamond.close()
        diamond.fill()
        let plus=NSBezierPath(); plus.lineWidth=1.5
        plus.move(to:NSPoint(x:14.5,y:5)); plus.line(to:NSPoint(x:14.5,y:11))
        plus.move(to:NSPoint(x:11.5,y:8)); plus.line(to:NSPoint(x:17.5,y:8))
        plus.stroke()
        return true
    }
    image.isTemplate=true; return image
}

/// Two split video frames with an export arrow, representing batch split export.
func timelineSplitExportIcon() -> NSImage {
    let image=NSImage(size:NSSize(width:20,height:18),flipped:false) { _ in
        NSColor.labelColor.setStroke()
        let left=NSBezierPath(roundedRect:NSRect(x:2,y:2.5,width:6.5,height:9),xRadius:1.5,yRadius:1.5)
        left.lineWidth=1.4; left.stroke()
        let right=NSBezierPath(roundedRect:NSRect(x:11.5,y:2.5,width:6.5,height:9),xRadius:1.5,yRadius:1.5)
        right.lineWidth=1.4; right.stroke()
        let arrow=NSBezierPath(); arrow.lineWidth=1.5; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
        arrow.move(to:NSPoint(x:10,y:9.5)); arrow.line(to:NSPoint(x:10,y:16))
        arrow.move(to:NSPoint(x:7,y:13.2)); arrow.line(to:NSPoint(x:10,y:16.2)); arrow.line(to:NSPoint(x:13,y:13.2))
        arrow.stroke()
        return true
    }
    image.isTemplate=true; return image
}

/// Three timestamp lines next to a dashed split line, representing multi-line split point input.
func timelineTextSplitIcon() -> NSImage {
    let image=NSImage(size:NSSize(width:20,height:18),flipped:false) { _ in
        NSColor.labelColor.setStroke()
        let line=NSBezierPath(); line.lineWidth=1.5
        line.setLineDash([2.5,2],count:2,phase:0)
        line.move(to:NSPoint(x:4.5,y:2.5)); line.line(to:NSPoint(x:4.5,y:15.5)); line.stroke()
        let rows=NSBezierPath(); rows.lineWidth=1.5; rows.lineCapStyle = .round
        for y in [13.5,9.0,4.5] as [CGFloat] {
            rows.move(to:NSPoint(x:8.5,y:y)); rows.line(to:NSPoint(x:17,y:y))
        }
        rows.stroke()
        return true
    }
    image.isTemplate=true; return image
}
