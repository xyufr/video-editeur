import AppKit
import SubtitleCore

/// Use native menu items so selection, keyboard navigation and VoiceOver stay intact.
final class EffectPopUpButton: NSPopUpButton, NSMenuDelegate {
    private var sampleText: String?
    private var sampleColor: RGBA?
    private var showsCaret=true
    private var previewsDirty=true
    private var previewTimer: Timer?
    private static let loopDuration: Int64=1800

    func configure() {
        addItem(withTitle:L("无"))
        for animated in [true,false] {
            if !animated { menu?.addItem(.separator()) }
            for effect in SubtitleEffect.allCases where effect.isAnimated == animated {
                addItem(withTitle:effect.title)
                lastItem?.representedObject=effect
            }
        }
        menu?.delegate=self
        toolTip=L("预览并选择花字效果")
        // Keep the 32-point previews out of the compact inspector row.
        if let popup=cell as? NSPopUpButtonCell {
            popup.usesItemFromMenu=false
            popup.menuItem=NSMenuItem()
        }
    }

    var selectedEffect: SubtitleEffect? {
        selectedItem?.representedObject as? SubtitleEffect
    }

    func showStyle(_ style: SubtitleStyle) {
        let sample=L("花字示例")
        if sampleText != sample || sampleColor != style.effectColor || showsCaret != style.showsTypewriterCursor {
            sampleText=sample
            sampleColor=style.effectColor
            showsCaret=style.showsTypewriterCursor
            previewsDirty=true
        }
        selectItem(at:itemArray.firstIndex { ($0.representedObject as? SubtitleEffect) == style.effect } ?? 0)
        (cell as? NSPopUpButtonCell)?.menuItem?.title=titleOfSelectedItem ?? ""
    }

    private func ensurePreviewImages() {
        guard previewsDirty else { return }
        let sample=sampleText ?? L("花字示例")
        sampleText=sample
        previewsDirty=false
        for item in itemArray where !item.isSeparatorItem {
            let effect=item.representedObject as? SubtitleEffect
            item.image=Self.preview(sample,effect:effect,color:sampleColor,showsCaret:showsCaret,at:720)
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        previewTimer?.invalidate()
        ensurePreviewImages()
        guard let sample=sampleText,!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let start=ProcessInfo.processInfo.systemUptime
        let timer=Timer(timeInterval:1.0/15,repeats:true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let ms=Int64((ProcessInfo.processInfo.systemUptime-start)*1000)%Self.loopDuration
            for item in self.itemArray {
                guard let effect=item.representedObject as? SubtitleEffect,effect.isAnimated else { continue }
                item.image=Self.preview(sample,effect:effect,color:self.sampleColor,showsCaret:self.showsCaret,at:ms)
            }
        }
        previewTimer=timer
        RunLoop.main.add(timer,forMode:.eventTracking)
    }

    func menuDidClose(_ menu: NSMenu) {
        previewTimer?.invalidate()
        previewTimer=nil
    }

    /// One consistent typeface and backdrop make the effect itself easy to compare.
    /// Draw on demand at the display scale, using the same layers as video export.
    private static func preview(_ sample: String,effect: SubtitleEffect?,color: RGBA?,showsCaret: Bool,at ms: Int64) -> NSImage {
        NSImage(size:NSSize(width:104,height:32),flipped:false) { rect in
            guard let context=NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            defer { context.restoreGState() }
            Theme.rgb(0x323B4C).setFill()
            NSBezierPath(roundedRect:rect,xRadius:5,yRadius:5).fill()
            var style=SubtitleStyle()
            style.bold=true
            style.size=effect?.isAnimated == true ? 68 : 80
            style.y=0.5; style.width=1
            style.effect=effect; style.effectColor=color
            style.showTypewriterCursor=showsCaret
            let cue=Cue(language:.zh,start:0,end:loopDuration,text:sample,style:style)
            // Four layout units per point provide space for the glyphs and their halos.
            let canvas=CGSize(width:rect.width*4,height:1080)
            context.translateBy(x:rect.midX,y:rect.midY)
            context.scaleBy(x:0.25,y:0.25)
            context.translateBy(x:-canvas.width/2,y:-canvas.height/2)
            SubtitleRenderer.draw(cues:[cue],project:Project(),at:ms,size:canvas,context:context)
            return true
        }
    }
}
