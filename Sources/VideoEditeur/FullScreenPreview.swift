import AppKit
import SubtitleCore

/// Keep the player, subtitle overlay and cover together when AppKit moves the
/// preview to a full-screen window on the current display.
final class PreviewStage: NSView {
    private let controls=NSVisualEffectView()
    private var hideTimer: Timer?
    private var tracking: NSTrackingArea?

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize:oldSize)
        // AppKit's autoresizing masks round fractional pane sizes to whole pixels.
        // Use the same exact rectangle for video, subtitle hit testing and the cover.
        for layer in subviews where layer !== controls { layer.frame=bounds }
    }

    func showControls(_ play: NSButton, _ slider: NSSlider, _ time: NSTextField, _ exit: NSButton) {
        controls.material = .hudWindow
        controls.blendingMode = .withinWindow
        controls.state = .active
        controls.appearance=NSAppearance(named:.darkAqua)
        controls.wantsLayer=true
        controls.layer?.cornerRadius=15
        controls.layer?.masksToBounds=true
        let width=min(680,bounds.width-40)
        controls.frame=NSRect(x:(bounds.width-width)/2,y:24,width:width,height:52)
        controls.autoresizingMask=[.minXMargin,.maxXMargin,.maxYMargin]
        addSubview(controls)
        for view in [play,slider,time,exit] as [NSView] { controls.addSubview(view) }
        play.frame=NSRect(x:10,y:10,width:34,height:32)
        slider.frame=NSRect(x:56,y:16,width:width-304,height:20)
        time.frame=NSRect(x:width-230,y:16,width:178,height:20)
        exit.frame=NSRect(x:width-44,y:10,width:34,height:32)
        let area=NSTrackingArea(rect:.zero,options:[.activeInKeyWindow,.inVisibleRect,.mouseMoved,.mouseEnteredAndExited],owner:self)
        addTrackingArea(area); tracking=area
        revealControls()
    }

    func dismissControls() {
        hideTimer?.invalidate(); hideTimer=nil
        if let tracking { removeTrackingArea(tracking); self.tracking=nil }
        controls.removeFromSuperview()
    }

    override func mouseMoved(with event: NSEvent) { revealControls() }
    override func mouseEntered(with event: NSEvent) { revealControls() }
    override func mouseExited(with event: NSEvent) { revealControls() }

    private func revealControls() {
        guard isInFullScreenMode else { return }
        controls.isHidden=false
        hideTimer?.invalidate()
        hideTimer=Timer.scheduledTimer(withTimeInterval:2,repeats:false) { [weak self] _ in
            guard let self,let window=self.window,self.isInFullScreenMode else { return }
            let point=self.convert(window.mouseLocationOutsideOfEventStream,from:nil)
            if !self.controls.frame.contains(point) { self.controls.isHidden=true }
        }
    }
}

extension EditorController {
    func toggleFullScreenPreview() {
        if previewStage.isInFullScreenMode {
            previewStage.dismissControls()
            previewStage.exitFullScreenMode(options:nil)
            for control in [playButton!,scrub,timeLabel,fullScreenButton] as [NSView] { center.addSubview(control) }
            timeLabel.textColor=accent
            fullScreenButton.contentTintColor=nil
            fullScreenButton.title=L("全屏预览")
            fullScreenButton.image=NSImage(systemSymbolName:"arrow.up.left.and.arrow.down.right",accessibilityDescription:fullScreenButton.title)
            layoutEditor()
        } else {
            guard hasTimelineMedia,let window=view.window,let screen=window.screen,
                  window.attachedSheet == nil,NSApp.modalWindow == nil,window.makeFirstResponder(nil) else { return }
            guard previewStage.enterFullScreenMode(screen,withOptions:[.fullScreenModeAllScreens:false]) else { return }
            if overlay.eraseMode { cancelRegionErase() }
            fullScreenButton.title=L("退出全屏（Esc）")
            fullScreenButton.image=NSImage(systemSymbolName:"arrow.down.right.and.arrow.up.left",accessibilityDescription:fullScreenButton.title)
            fullScreenButton.contentTintColor = .white
            timeLabel.textColor = .white
            previewStage.showControls(playButton,scrub,timeLabel,fullScreenButton)
        }
        overlay.editingEnabled = !busy && !previewStage.isInFullScreenMode
        overlay.needsDisplay=true
        refreshPlayback()
    }
}
