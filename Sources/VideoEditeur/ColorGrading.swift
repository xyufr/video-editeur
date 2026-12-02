import AppKit
import UniformTypeIdentifiers
import SubtitleCore

/// Baked cubes for the compositor, keyed by look and (for files) modification date. Thread-safe.
final class LookCache {
    static let shared=LookCache()
    private let lock=NSLock()
    private var entries: [String:(stamp: Date?,size: Int,data: Data)]=[:]
    func cube(for look: ColorLook) -> (size: Int,data: Data)? {
        let key=look.builtIn.map { "builtin:"+$0.rawValue } ?? "file:"+(look.path ?? "")
        let stamp=look.path.flatMap { try? FileManager.default.attributesOfItem(atPath:$0)[.modificationDate] as? Date }
        lock.lock(); defer { lock.unlock() }
        if let hit=entries[key],hit.stamp == stamp { return (hit.size,hit.data) }
        let lut: CubeLUT
        if let builtIn=look.builtIn { lut=CubeLUT.bake(builtIn) }
        else {
            guard let path=look.path,let text=try? String(contentsOfFile:path,encoding:.utf8),let parsed=try? CubeLUT.parse(text) else { return nil }
            lut=parsed
        }
        let data=lut.data.withUnsafeBufferPointer { Data(buffer:$0) }
        entries[key]=(stamp,lut.size,data); return (lut.size,data)
    }
}

private final class PercentLabel: NSObject {
    let field: NSTextField
    init(_ field: NSTextField) { self.field=field }
    @objc func changed(_ sender: NSSlider) { field.stringValue="\(Int(sender.doubleValue.rounded()))%" }
}

extension EditorController {
    /// LUT colour grading for the selected clip (main track or extra track), or for every unlocked clip.
    @objc func editColorLook() {
        guard !busy else { return }
        let target: VideoClip
        if let layer=targetLayer { guard !layer.isLocked else { showError(SubtitleError.invalid(L("视频轨道已锁定，请先解锁"))); return }; target=layer.clip }
        else {
            guard let clip=targetClip else { showError(SubtitleError.invalid(L("请先选择视频片段"))); return }
            guard !project.isVideoLocked else { showError(SubtitleError.invalid(L("视频轨道已锁定，请先解锁"))); return }
            target=clip
        }
        pauseForEditing()
        let alert=NSAlert(); alert.messageText=L("LUT 调色")
        alert.informativeText=URL(fileURLWithPath:target.path).lastPathComponent+"\n"+L("内置风格由程序生成，也可载入 3D 或 1D .cube 文件。LUT 按 SDR（Rec.709）画面设计，HDR 高光会被限制在 SDR 范围。")
        let box=NSView(frame:NSRect(x:0,y:0,width:440,height:96))
        let choice=NSPopUpButton(frame:NSRect(x:0,y:66,width:440,height:28))
        choice.addItem(withTitle:L("无")); choice.lastItem?.representedObject="none"
        for look in BuiltInLook.allCases { choice.addItem(withTitle:look.title); choice.lastItem?.representedObject=look.rawValue }
        choice.menu?.addItem(.separator())
        if let path=target.look?.path { choice.addItem(withTitle:URL(fileURLWithPath:path).lastPathComponent); choice.lastItem?.representedObject=path }
        choice.addItem(withTitle:L("载入 .cube 文件…")); choice.lastItem?.representedObject="load"
        let selected=target.look.map { $0.builtIn?.rawValue ?? $0.path ?? "none" } ?? "none"
        if let item=choice.itemArray.first(where:{ $0.representedObject as? String == selected }) { choice.select(item) }
        choice.setAccessibilityLabel(L("LUT 调色")); box.addSubview(choice)
        let title=label(L("强度"),size:12); title.frame=NSRect(x:0,y:36,width:80,height:22); box.addSubview(title)
        let slider=NSSlider(value:(target.look?.intensity ?? 1)*100,minValue:0,maxValue:100,target:nil,action:nil)
        slider.frame=NSRect(x:84,y:36,width:290,height:22); slider.setAccessibilityLabel(L("强度")); box.addSubview(slider)
        let value=label("\(Int(slider.doubleValue.rounded()))%",size:12); value.frame=NSRect(x:380,y:36,width:60,height:22); box.addSubview(value)
        let updater=PercentLabel(value); slider.target=updater; slider.action=#selector(PercentLabel.changed(_:))
        let all=NSButton(checkboxWithTitle:L("应用到全部视频片段（跳过锁定轨道）"),target:nil,action:nil); all.frame=NSRect(x:0,y:4,width:440,height:22); box.addSubview(all)
        alert.accessoryView=box; alert.addButton(withTitle:L("应用")); alert.addButton(withTitle:L("取消"))
        let response=withExtendedLifetime(updater) { alert.runModal() }
        guard response == .alertFirstButtonReturn,let picked=choice.selectedItem?.representedObject as? String else { return }
        let intensity=min(1,max(0,slider.doubleValue/100))
        var look: ColorLook?
        do {
            switch picked {
            case "none": look=nil
            case "load":
                let panel=NSOpenPanel(); panel.title=L("载入 .cube 文件…")
                panel.allowedContentTypes=[UTType(filenameExtension:"cube") ?? .data]
                guard panel.runModal() == .OK,let url=panel.url else { return }
                _=try CubeLUT.parse(String(contentsOf:url,encoding:.utf8)); look=ColorLook(path:url.path,intensity:intensity)
            default:
                if let builtIn=BuiltInLook(rawValue:picked) { look=ColorLook(builtIn:builtIn,intensity:intensity) }
                else { _=try CubeLUT.parse(String(contentsOfFile:picked,encoding:.utf8)); look=ColorLook(path:picked,intensity:intensity) }
            }
            let ids: [UUID]=all.state == .on
                ? (project.isVideoLocked ? [] : project.clips.map(\.id))+project.layers.filter { !$0.isLocked }.map(\.id)
                : [target.id]
            var next=project
            try AgentTools.editClips(ids,in:&next) { $0.look=look }
            commit(next,name:L("LUT 调色"))
            statusLabel.stringValue=look.map { L("LUT 调色：{0} · {1}%",[$0.title,String(Int(($0.intensity*100).rounded()))]) } ?? L("已移除 LUT 调色")
        } catch { showError(error) }
    }
}
