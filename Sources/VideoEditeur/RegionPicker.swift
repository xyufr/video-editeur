import AppKit
import SubtitleCore

/// Settings for reading subtitles already in the picture (Generate Subtitles › on-screen subtitles).
enum PictureSubtitleSettings {
    static let enabledKey="editor.pictureSubtitles", regionKey="editor.pictureRegion"
    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey:enabledKey) }
        set { UserDefaults.standard.set(newValue,forKey:enabledKey) }
    }
    /// The area last framed in Generate Subtitles; nil before the first one.
    static var region: PictureRegion? {
        get { UserDefaults.standard.data(forKey:regionKey).flatMap { try? JSONDecoder().decode(PictureRegion.self,from:$0) }?.clamped }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) },forKey:regionKey) }
    }
}

/// A frame of the video with the OCR region drawn on it: drag to frame a new region; outside is dimmed.
/// Without a frame (still loading or unreadable) the same area is shown on a dark surface.
final class RegionPicker: NSView {
    private(set) var region: PictureRegion
    var image: CGImage? { didSet { needsDisplay=true } }
    var isActive=true { didSet { needsDisplay=true } }
    private var anchor: CGPoint?
    init(frame: NSRect, region: PictureRegion) { self.region=region.clamped; super.init(frame:frame) }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    // NSAlert panels are movable by their background: without these a drag on the picture moves the dialog instead.
    override var mouseDownCanMoveWindow: Bool { false }
    override var isOpaque: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    func reset() { region = .default; needsDisplay=true }

    /// The picture fitted in the view.
    var pictureRect: CGRect {
        let aspect=image.map { CGFloat($0.width)/CGFloat(max(1,$0.height)) } ?? 16/9
        return VideoGeometry.aspectFit(video:CGSize(width:aspect,height:1),container:bounds)
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill(); bounds.fill()
        let picture=pictureRect
        if let image, let ctx=NSGraphicsContext.current?.cgContext {
            ctx.saveGState(); ctx.translateBy(x:0,y:picture.maxY+picture.minY); ctx.scaleBy(x:1,y:-1)
            ctx.draw(image,in:picture); ctx.restoreGState()
        }
        let box=CGRect(x:picture.minX+region.x*picture.width,y:picture.minY+region.y*picture.height,width:region.width*picture.width,height:region.height*picture.height)
        let dim=NSBezierPath(rect:picture); dim.append(NSBezierPath(rect:box)); dim.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(isActive ? 0.55 : 0.7).setFill(); dim.fill()
        let outline=NSBezierPath(rect:box.insetBy(dx:1,dy:1)); outline.lineWidth=2; outline.setLineDash([4,2],count:2,phase:0)
        (isActive ? accent : NSColor.gray).setStroke(); outline.stroke()
    }
    override func resetCursorRects() { if isActive { addCursorRect(pictureRect,cursor:.crosshair) } }
    func normalized(_ point: CGPoint) -> CGPoint {
        let r=pictureRect
        return CGPoint(x:min(1,max(0,(point.x-r.minX)/max(1,r.width))),y:min(1,max(0,(point.y-r.minY)/max(1,r.height))))
    }
    override func mouseDown(with event: NSEvent) { guard isActive else { return }; anchor=normalized(convert(event.locationInWindow,from:nil)) }
    override func mouseDragged(with event: NSEvent) { track(event) }
    override func mouseUp(with event: NSEvent) { track(event); anchor=nil }
    private func track(_ event: NSEvent) {
        guard let a=anchor else { return }
        let b=normalized(convert(event.locationInWindow,from:nil))
        // A click without a drag keeps the previous region.
        guard abs(b.x-a.x) >= PictureRegion.minimumSide || abs(b.y-a.y) >= PictureRegion.minimumSide else { return }
        region=PictureRegion.corners(a.x,a.y,b.x,b.y); needsDisplay=true
    }
    override func accessibilityRole() -> NSAccessibility.Role? { .image }
    override func accessibilityLabel() -> String? { L("在画面上拖动鼠标框选字幕所在区域") }
    override func isAccessibilityElement() -> Bool { true }
}
