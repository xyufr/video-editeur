import AppKit
import SubtitleCore

/// Calls a closure from controls and text fields so the dialog can show the new length while editing.
private final class SpeedDialogUpdater: NSObject, NSTextFieldDelegate {
    let update: ()->Void
    init(_ update: @escaping ()->Void) { self.update=update }
    @objc func changed(_ sender: Any?) { update() }
    func controlTextDidChange(_ notification: Notification) { update() }
}

extension EditorController {
    /// Per-clip speed: a constant rate or a speed ramp (presets on the clip's current source range).
    /// Captions on the main track follow the new timing; the sound keeps its pitch.
    @objc func editClipSpeed() {
        guard !busy else { return }
        let target: VideoClip
        if let layer=targetLayer { guard !layer.isLocked else { showError(SubtitleError.invalid(L("视频轨道已锁定，请先解锁"))); return }; target=layer.clip }
        else {
            guard let clip=targetClip else { showError(SubtitleError.invalid(L("请先选择视频片段"))); return }
            guard !project.isVideoLocked else { showError(SubtitleError.invalid(L("视频轨道已锁定，请先解锁"))); return }
            target=clip
        }
        pauseForEditing()
        let alert=NSAlert(); alert.messageText=L("变速")
        alert.informativeText=URL(fileURLWithPath:target.path).lastPathComponent+"\n"+L("常规变速整段同一速度；曲线变速按关键帧平滑加速或减速，关键帧跟随画面，分割和裁剪后保留。声音保持原音调。")
        let width: CGFloat=440
        let box=NSView(frame:NSRect(x:0,y:0,width:width,height:160))
        let mode=NSSegmentedControl(labels:[L("常规变速"),L("曲线变速")],trackingMode:.selectOne,target:nil,action:nil)
        mode.frame=NSRect(x:0,y:128,width:width,height:26); mode.setAccessibilityLabel(L("变速方式")); box.addSubview(mode)
        func row(_ title: String,_ y: CGFloat) -> NSTextField {
            let name=label(title,size:12); name.frame=NSRect(x:0,y:y,width:190,height:22); box.addSubview(name); return name
        }
        _=row(L("速度（0.1～10 倍）"),94)
        let speedField=NSTextField(string:String(format:"%g",target.playbackSpeed)); speedField.frame=NSRect(x:200,y:94,width:240,height:24)
        speedField.setAccessibilityLabel(L("速度（0.1～10 倍）")); box.addSubview(speedField)
        _=row(L("曲线"),60)
        let preset=NSPopUpButton(frame:NSRect(x:196,y:58,width:248,height:28))
        if target.speedRamp != nil { preset.addItem(withTitle:L("当前曲线")); preset.lastItem?.representedObject="current" }
        for value in SpeedRampPreset.allCases { preset.addItem(withTitle:value.title); preset.lastItem?.representedObject=value.rawValue }
        preset.setAccessibilityLabel(L("曲线")); box.addSubview(preset)
        _=row(L("曲线强度（0.2～5 倍）"),28)
        let strengthField=NSTextField(string:"1"); strengthField.frame=NSRect(x:200,y:28,width:240,height:24)
        strengthField.setAccessibilityLabel(L("曲线强度（0.2～5 倍）")); box.addSubview(strengthField)
        let result=label("",size:12); result.frame=NSRect(x:0,y:0,width:width,height:20); result.lineBreakMode = .byTruncatingTail; box.addSubview(result)
        mode.selectedSegment=target.speedRamp != nil ? 1 : 0

        /// The clip with the dialog's settings, or nil when the input is invalid.
        func edited() -> VideoClip? {
            if mode.selectedSegment == 0 {
                guard let speed=Double(speedField.stringValue.replacingOccurrences(of:",",with:".")),speed.isFinite,VideoClip.speedRange.contains(speed) else { return nil }
                return target.withSpeed(speed)
            }
            guard let scale=Double(strengthField.stringValue.replacingOccurrences(of:",",with:".")),scale.isFinite,(0.2...5).contains(scale),
                  let picked=preset.selectedItem?.representedObject as? String else { return nil }
            let clamp={ (s: Double) in min(VideoClip.speedRange.upperBound,max(VideoClip.speedRange.lowerBound,s)) }
            let points: [SpeedPoint]
            if picked == "current",let ramp=target.speedRamp { points=ramp.map { SpeedPoint(time:$0.time,speed:clamp($0.speed*scale)) } }
            else if let value=SpeedRampPreset(rawValue:picked) { points=value.points(sourceStart:target.sourceStart,sourceEnd:target.sourceEnd,scale:scale) }
            else { return nil }
            let clip=target.withRamp(points)
            return clip.isSpeedValid ? clip : nil
        }
        func seconds(_ ms: Int64) -> String { String(format:"%.2f",Double(ms)/1000) }
        let updater=SpeedDialogUpdater {
            let curve=mode.selectedSegment == 1
            speedField.isEnabled = !curve; preset.isEnabled=curve; strengthField.isEnabled=curve
            if let clip=edited() { result.stringValue=L("时长 {0} 秒 → {1} 秒",[seconds(target.duration),seconds(clip.duration)]); result.textColor = .secondaryLabelColor }
            else { result.stringValue=L("请输入有效数值"); result.textColor = .systemRed }
        }
        for control in [mode,preset] as [NSControl] { control.target=updater; control.action=#selector(SpeedDialogUpdater.changed(_:)) }
        speedField.delegate=updater; strengthField.delegate=updater
        updater.update()
        alert.accessoryView=box
        alert.addButton(withTitle:L("应用"))
        let reset=alert.addButton(withTitle:L("恢复原速")); reset.isEnabled=target.hasSpeedChange
        alert.addButton(withTitle:L("取消")).keyEquivalent="\u{1b}"
        alert.window.initialFirstResponder=target.speedRamp != nil ? strengthField : speedField
        let response=withExtendedLifetime(updater) { alert.runModal() }
        let clip: VideoClip
        switch response {
        case .alertFirstButtonReturn:
            guard let value=edited() else { showError(SubtitleError.invalid(L("变速参数无效：速度须在 0.1–10 倍，曲线关键帧按时间递增"))); return }
            clip=value
        case .alertSecondButtonReturn: clip=target.withSpeed(1)
        default: return
        }
        guard clip != target else { return }
        do {
            var next=project
            try AgentTools.editClips([target.id],in:&next) { $0=clip }
            commit(next,name:L("变速"))
            statusLabel.stringValue=L("变速：{0} · 时长 {1} 秒",[clip.speedDescription,seconds(clip.duration)])
        } catch { showError(error) }
    }
}

extension VideoClip {
    /// Short label for the timeline and status: "2×", "曲线变速" or "1×".
    var speedDescription: String {
        if speedRamp != nil { return L("曲线变速") }
        return String(format:"%g×",playbackSpeed)
    }
}
