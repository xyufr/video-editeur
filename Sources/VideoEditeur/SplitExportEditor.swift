import AppKit
import AVFoundation
import SubtitleCore

enum SplitExportMode: Equatable {
    case lossless
    case reencode(VideoColor)
}

/// Exports multiple timeline segments sequentially with shared cancellation and overall progress.
final class SplitVideoExporter {
    private let lock = NSLock()
    private var cancelled = false
    private var currentExporter: VideoExporter?
    private var currentSession: AVAssetExportSession?

    func cancel() {
        lock.lock()
        cancelled = true
        let activeExporter = currentExporter
        let activeSession = currentSession
        lock.unlock()
        activeExporter?.cancel()
        activeSession?.cancelExport()
    }

    private var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    private func runPassthrough(
        slice: PassthroughSlice,
        destination: URL,
        progress: @escaping (Double) -> Void
    ) throws {
        let sourceURL = URL(fileURLWithPath: slice.path)
        let asset = AVURLAsset(url: sourceURL)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw SubtitleError.invalid(L("无法创建无损分割会话，请切换为“重新编码”模式"))
        }
        guard session.supportedFileTypes.contains(.mp4) else {
            throw SubtitleError.invalid(L("该视频编码格式不支持 MP4 无损直通封装，请切换为“重新编码”模式"))
        }
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: temporary) }
        session.outputURL = temporary
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        session.timeRange = CMTimeRange(
            start: CMTime(value: slice.sourceStart, timescale: 1000),
            duration: CMTime(value: slice.duration, timescale: 1000)
        )
        lock.lock()
        let stopped = cancelled
        if !stopped { currentSession = session }
        lock.unlock()
        guard !stopped else { throw SubtitleError.invalid(L("分段导出已取消")) }
        defer {
            lock.lock()
            if currentSession === session { currentSession = nil }
            lock.unlock()
        }
        let done = DispatchSemaphore(value: 0)
        session.exportAsynchronously { done.signal() }
        while done.wait(timeout: .now() + 0.05) == .timedOut {
            if isCancelled {
                session.cancelExport()
                throw SubtitleError.invalid(L("分段导出已取消"))
            }
            progress(min(0.99, Double(session.progress)))
        }
        guard !isCancelled else { throw SubtitleError.invalid(L("分段导出已取消")) }
        guard session.status == .completed else {
            throw session.error ?? SubtitleError.invalid(L("无损分割失败，请尝试切换为“重新编码”模式"))
        }
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: destination)
        }
        progress(1)
    }

    func run(
        project: Project,
        segments: [SplitSegment],
        destinations: [URL],
        mode: SplitExportMode = .reencode(.sdr),
        subtitleFiles: Bool = false,
        progress: @escaping (_ part: Int, _ total: Int, _ overall: Double) -> Void
    ) throws -> (videos: [URL], subtitles: [URL]) {
        guard !segments.isEmpty, segments.count == destinations.count else {
            throw SubtitleError.invalid(L("请选择至少一个分段"))
        }
        try project.validate()
        let protected = Set((project.allClips.map(\.path) + project.music.map(\.path)).map {
            URL(fileURLWithPath: $0).resolvingSymlinksInPath().standardizedFileURL
        })
        for url in destinations {
            if protected.contains(url.resolvingSymlinksInPath().standardizedFileURL) {
                throw SubtitleError.invalid(L("不能覆盖源视频"))
            }
        }
        // Validate every slice before writing any output file.
        let slices: [Project] = try segments.map { segment in
            do {
                return try project.sliced(from: segment.start, to: segment.end)
            } catch {
                throw SubtitleError.invalid(L("第 {0} 段（{1} – {2}）无法导出：{3}", [
                    String(segment.index),
                    EditorController.formatSplitTime(segment.start),
                    EditorController.formatSplitTime(segment.end),
                    error.localizedDescription
                ]))
            }
        }
        var passthroughSlices: [PassthroughSlice] = []
        if case .lossless = mode {
            for (segment, slice) in zip(segments, slices) {
                guard let direct = slice.passthroughSlice else {
                    let reason = slice.losslessSplitUnavailableReason ?? L("当前工程包含需要重新编码的编辑")
                    throw SubtitleError.invalid(L("第 {0} 段无法无损分割：{1}", [String(segment.index), reason]))
                }
                passthroughSlices.append(direct)
            }
        }
        let total = slices.count
        var exportedVideos: [URL] = []
        var exportedSubtitles: [URL] = []
        for (index, (slice, destination)) in zip(slices, destinations).enumerated() {
            guard !isCancelled else { throw SubtitleError.invalid(L("分段导出已取消")) }
            progress(index + 1, total, Double(index) / Double(total))
            switch mode {
            case .lossless:
                try runPassthrough(slice: passthroughSlices[index], destination: destination) { partProgress in
                    let overall = (Double(index) + partProgress) / Double(total)
                    progress(index + 1, total, min(1, overall))
                }
            case .reencode(let color):
                let job = VideoExporter()
                lock.lock()
                let stopped = cancelled
                if !stopped { currentExporter = job }
                lock.unlock()
                guard !stopped else { throw SubtitleError.invalid(L("分段导出已取消")) }
                defer {
                    lock.lock()
                    if currentExporter === job { currentExporter = nil }
                    lock.unlock()
                }
                try job.run(project: slice, destination: destination, color: color) { partProgress in
                    let overall = (Double(index) + partProgress) / Double(total)
                    progress(index + 1, total, min(1, overall))
                }
            }
            exportedVideos.append(destination)
            if subtitleFiles {
                exportedSubtitles.append(contentsOf: try EditorController.writeSubtitleFiles(project: slice, besides: destination))
            }
        }
        progress(total, total, 1)
        return (exportedVideos, exportedSubtitles)
    }
}

extension EditorController {
    static func formatSplitTime(_ ms: Int64) -> String {
        String(SRT.timestamp(max(0, ms)).replacingOccurrences(of: ",", with: ".").prefix(10))
    }

    func refreshSplitMarkButtons() {
        let hasVideo = !project.allClips.isEmpty && project.duration > 0
        let canAdd = !busy && hasVideo && current > 0 && current < project.duration
        if let addButton = bottom.subviews.first(where: { $0.identifier?.rawValue == "addSplitMark" }) as? NSButton {
            if addButton.isEnabled != canAdd { addButton.isEnabled = canAdd }
        }
        if let textButton = bottom.subviews.first(where: { $0.identifier?.rawValue == "textSplitMarks" }) as? NSButton {
            let canBatch = !busy && hasVideo && project.duration > 1
            if textButton.isEnabled != canBatch { textButton.isEnabled = canBatch }
        }
        if let exportButton = bottom.subviews.first(where: { $0.identifier?.rawValue == "splitExport" }) as? NSButton {
            let canExport = !busy && hasVideo
            if exportButton.isEnabled != canExport { exportButton.isEnabled = canExport }
            let tip = project.hasSplitMarks
                ? L("分段导出（共 {0} 段 · ⇧⌘E）", [String(project.splitSegments.count)])
                : L("分段导出（⇧⌘E）· 添加分割线后可一次导出多个视频")
            if exportButton.toolTip != tip { exportButton.toolTip = tip }
        }
    }

    func selectSplitMark(_ mark: Int64?) {
        guard let mark else {
            selectedSplitMark = nil
            timeline.selectedSplitMark = nil
            return
        }
        guard project.splitPoints.contains(mark) else { return }
        cancelRegionErase()
        pauseForEditing()
        clearSelection()
        selectedSplitMark = mark
        timeline.selectedSplitMark = mark
        timeline.needsDisplay = true
        statusLabel.stringValue = L("已选中分割线 {0} · 拖动或方向键微调，Delete 删除，⌘Z 撤销", [Self.formatSplitTime(mark)])
    }

    @objc func addSplitMarkAtPlayhead() {
        guard !busy else { return }
        guard !project.allClips.isEmpty, project.duration > 1 else {
            statusLabel.stringValue = L("请先导入视频")
            return
        }
        addSplitMark(at: current)
    }

    func addSplitMark(at time: Int64) {
        guard !busy, !project.allClips.isEmpty, project.duration > 1 else { return }
        pauseForEditing()
        do {
            let next = try project.addingSplitMark(at: time)
            commit(next, name: L("添加分割线"))
            if project == next {
                selectedSplitMark = time
                timeline.selectedSplitMark = time
                timeline.needsDisplay = true
                statusLabel.stringValue = L("已添加分割线 {0} · 共 {1} 段（⌘Z 撤销）", [Self.formatSplitTime(time), String(next.splitSegments.count)])
            }
        } catch {
            statusLabel.stringValue = error.localizedDescription
            showError(error)
        }
    }

    func moveSplitMark(from oldTime: Int64, to newTime: Int64) {
        guard !busy, oldTime != newTime else { return }
        pauseForEditing()
        do {
            let next = try project.movingSplitMark(from: oldTime, to: newTime)
            commit(next, name: L("移动分割线"))
            if project == next {
                selectedSplitMark = newTime
                timeline.selectedSplitMark = newTime
                timeline.needsDisplay = true
                statusLabel.stringValue = L("分割线已移至 {0}（⌘Z 撤销）", [Self.formatSplitTime(newTime)])
            }
        } catch {
            showError(error)
            refresh()
        }
    }

    func removeSplitMark(at time: Int64) {
        guard !busy else { return }
        pauseForEditing()
        do {
            let next = try project.removingSplitMark(at: time)
            if selectedSplitMark == time {
                selectedSplitMark = nil
                timeline.selectedSplitMark = nil
            }
            commit(next, name: L("删除分割线"))
            if project == next {
                statusLabel.stringValue = next.hasSplitMarks
                    ? L("已删除分割线 · 剩余 {0} 段（⌘Z 撤销）", [String(next.splitSegments.count)])
                    : L("已删除分割线（⌘Z 撤销）")
            }
        } catch {
            showError(error)
        }
    }

    func deleteSelectedSplitMark() {
        guard let mark = selectedSplitMark else { return }
        removeSplitMark(at: mark)
    }

    @objc func clearAllSplitMarks() {
        guard !busy, project.hasSplitMarks else { return }
        pauseForEditing()
        selectedSplitMark = nil
        timeline.selectedSplitMark = nil
        commit(project.clearingSplitMarks(), name: L("清除全部分割线"))
        statusLabel.stringValue = L("已清除全部分割线（⌘Z 撤销）")
    }

    @objc func jumpToPreviousSplitMark() {
        guard !busy, let mark = project.previousSplitMark(before: current) else { return }
        pauseForEditing()
        seek(mark)
        selectSplitMark(mark)
    }

    @objc func jumpToNextSplitMark() {
        guard !busy, let mark = project.nextSplitMark(after: current) else { return }
        pauseForEditing()
        seek(mark)
        selectSplitMark(mark)
    }

    /// Moves the selected split mark left/right by 0.1 s (1 s with Shift), committing once on key up.
    func nudgeSplitMark(_ direction: SubtitleNudge.Direction, coarse: Bool) {
        guard direction == .left || direction == .right, let mark = selectedSplitMark, project.splitPoints.contains(mark) else { return }
        if splitMarkNudgeOriginal == nil {
            pauseForEditing()
            splitMarkNudgeOriginal = (project, mark)
        }
        let step: Int64 = (direction == .left ? -1 : 1) * (coarse ? 1000 : 100)
        var target = max(1, min(project.duration - 1, mark + step))
        let others = Set(project.splitPoints.filter { $0 != mark })
        while others.contains(target) {
            target += direction == .left ? -1 : 1
            if target <= 0 || target >= project.duration { return }
        }
        guard target != mark else { return }
        var next = project
        next.splitMarks = (Array(others) + [target]).sorted()
        project = next
        selectedSplitMark = target
        timeline.project = next
        timeline.selectedSplitMark = target
        timeline.needsDisplay = true
        seek(target)
        statusLabel.stringValue = L("分割线位置 {0}（方向键微调，Shift 加大步长，Delete 删除）", [Self.formatSplitTime(target)])
    }

    func finishSplitMarkNudge() {
        guard let original = splitMarkNudgeOriginal else { return }
        splitMarkNudgeOriginal = nil
        let finalProject = project
        let finalMark = selectedSplitMark
        guard finalProject != original.project else { return }
        project = original.project
        commit(finalProject, name: L("移动分割线"))
        if let finalMark, project.splitPoints.contains(finalMark) {
            selectedSplitMark = finalMark
            timeline.selectedSplitMark = finalMark
            timeline.needsDisplay = true
        }
    }

    @objc func showTextSplitMarks() {
        _ = presentBatchSplitMarksDialog(initialMode: 0)
    }

    @objc func showBatchSplitMarks() {
        _ = presentBatchSplitMarksDialog(initialMode: 1)
    }

    @discardableResult
    func presentBatchSplitMarksDialog(initialMode: Int = 0) -> Bool {
        guard !busy, !project.allClips.isEmpty, project.duration > 1 else { return false }
        pauseForEditing()

        final class FlippedBox: NSView { override var isFlipped: Bool { true } }
        final class SplitPointsTextView: NSTextView {
            override func performKeyEquivalent(with event: NSEvent) -> Bool {
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if flags == .command, let key = event.charactersIgnoringModifiers?.lowercased() {
                    switch key {
                    case "z":
                        undoManager?.undo()
                        return true
                    case "a":
                        selectAll(nil)
                        return true
                    case "c":
                        copy(nil)
                        return true
                    case "v":
                        paste(nil)
                        return true
                    case "x":
                        cut(nil)
                        return true
                    default:
                        break
                    }
                } else if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "z" {
                    undoManager?.redo()
                    return true
                }
                return super.performKeyEquivalent(with: event)
            }
        }
        final class TextChangeDelegate: NSObject, NSTextViewDelegate {
            var onChange: (() -> Void)?
            func textDidChange(_ notification: Notification) { onChange?() }
        }

        let alert = NSAlert()
        alert.messageText = L("添加分割线")
        alert.informativeText = L("支持输入多行切点时间，或按等分、固定时长、片段边界批量添加；完成后可拖动微调，或按 ⌘Z 撤销。")

        let box = FlippedBox(frame: NSRect(x: 0, y: 0, width: 450, height: 264))
        let modeLabel = label(L("分割方式"), size: 12)
        modeLabel.frame = NSRect(x: 0, y: 4, width: 110, height: 24)
        box.addSubview(modeLabel)

        let mode = ActionPopUp(frame: NSRect(x: 116, y: 2, width: 334, height: 28), items: [
            L("输入多行切点时间"),
            L("等分为 N 段"),
            L("按固定时长分段（秒）"),
            L("按主视频片段边界添加（{0} 段）", [String(project.clips.count)])
        ]) {}
        mode.autoenablesItems = false
        mode.menu?.items[3].isEnabled = project.clips.count > 1
        mode.selectItem(at: min(3, max(0, initialMode)))
        box.addSubview(mode)

        // Single-value input (for even parts / fixed interval).
        let valueLabel = label(L("分段数量"), size: 12)
        valueLabel.frame = NSRect(x: 0, y: 44, width: 110, height: 24)
        box.addSubview(valueLabel)

        let valueField = NSTextField(string: project.duration >= 30_000 ? "3" : "2")
        valueField.frame = NSRect(x: 116, y: 42, width: 120, height: 24)
        valueField.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        box.addSubview(valueField)

        // Multi-line timestamp editor.
        let textHint = label(L("每行一个切点（支持 HH:MM:SS、MM:SS 或秒数，例如 00:04:40）· 回车换行，⌘↩ 确认"), size: 11, color: muted)
        textHint.frame = NSRect(x: 0, y: 40, width: 450, height: 28)
        textHint.maximumNumberOfLines = 2
        textHint.lineBreakMode = .byWordWrapping
        box.addSubview(textHint)

        let textScroll = NSScrollView(frame: NSRect(x: 0, y: 72, width: 450, height: 132))
        textScroll.hasVerticalScroller = true
        textScroll.borderType = .bezelBorder
        let textView = SplitPointsTextView(frame: NSRect(x: 0, y: 0, width: 434, height: 130))
        textView.minSize = NSSize(width: 0, height: 130)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 8, height: 6)
        textView.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        if project.hasSplitMarks {
            textView.string = project.splitPoints.map { SplitTimeParser.format($0) }.joined(separator: "\n")
        }
        textScroll.documentView = textView
        box.addSubview(textScroll)

        let mergeCheckbox = NSButton(checkboxWithTitle: L("保留现有分割线（合并添加）"), target: nil, action: nil)
        mergeCheckbox.frame = NSRect(x: 0, y: 210, width: 450, height: 22)
        mergeCheckbox.state = .off
        mergeCheckbox.isHidden = !project.hasSplitMarks
        box.addSubview(mergeCheckbox)

        let hint = label("", size: 11, color: muted)
        hint.frame = NSRect(x: 0, y: 236, width: 450, height: 28)
        hint.maximumNumberOfLines = 2
        hint.lineBreakMode = .byWordWrapping
        box.addSubview(hint)

        alert.accessoryView = box
        let addButton = alert.addButton(withTitle: L("添加分割线"))
        alert.addButton(withTitle: L("取消")).keyEquivalent = "\u{1b}"

        let duration = project.duration
        let clipCount = project.clips.count
        let snapshot = project

        func updateTextPreview() {
            let raw = textView.string
            if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                hint.textColor = muted
                hint.stringValue = L("视频总时长 {0} · 示例：00:04:40 / 00:09:06 / 00:13:32", [SplitTimeParser.format(duration)])
                return
            }
            do {
                let preview = try snapshot.settingSplitMarks(fromText: raw, mergeExisting: mergeCheckbox.state == .on)
                hint.textColor = accent
                hint.stringValue = L("已识别 {0} 个切点 → 将导出 {1} 段（总时长 {2}）", [
                    String(preview.splitPoints.count),
                    String(preview.splitSegments.count),
                    SplitTimeParser.format(duration)
                ])
            } catch {
                hint.textColor = .systemRed
                hint.stringValue = error.localizedDescription
            }
        }

        let mergeTarget = ActionButton("", action: { updateTextPreview() })
        mergeCheckbox.target = mergeTarget
        mergeCheckbox.action = #selector(ActionButton.invoke)

        let textDelegate = TextChangeDelegate()
        textDelegate.onChange = updateTextPreview
        textView.delegate = textDelegate

        func updateControls() {
            let isText = mode.indexOfSelectedItem == 0
            textHint.isHidden = !isText
            textScroll.isHidden = !isText
            mergeCheckbox.isHidden = !(isText && snapshot.hasSplitMarks)
            hint.textColor = muted
            if isText {
                // Keep plain Return for inserting new lines; use ⌘Return to confirm.
                addButton.keyEquivalent = "\r"
                addButton.keyEquivalentModifierMask = [.command]
                valueLabel.isHidden = true; valueField.isHidden = true
                let hintY: CGFloat = snapshot.hasSplitMarks ? 236 : 210
                hint.frame = NSRect(x: 0, y: hintY, width: 450, height: 28)
                box.setFrameSize(NSSize(width: 450, height: hintY + 30))
                updateTextPreview()
            } else {
                addButton.keyEquivalent = "\r"
                addButton.keyEquivalentModifierMask = []
                hint.frame = NSRect(x: 0, y: 78, width: 450, height: 28)
                box.setFrameSize(NSSize(width: 450, height: 112))
                switch mode.indexOfSelectedItem {
                case 1:
                    valueLabel.isHidden = false; valueField.isHidden = false
                    valueLabel.stringValue = L("分段数量")
                    if Int(valueField.stringValue.trimmingCharacters(in: .whitespaces)) == nil {
                        valueField.stringValue = duration >= 30_000 ? "3" : "2"
                    }
                    hint.stringValue = L("当前视频总时长 {0} · 将均匀放置 N - 1 条分割线", [Self.formatSplitTime(duration)])
                case 2:
                    valueLabel.isHidden = false; valueField.isHidden = false
                    valueLabel.stringValue = L("每段时长（秒）")
                    let defaultSeconds = max(1, min(30, Int(duration / 2000)))
                    valueField.stringValue = String(defaultSeconds)
                    hint.stringValue = L("当前视频总时长 {0} · 最后一段保留剩余时长", [Self.formatSplitTime(duration)])
                default:
                    valueLabel.isHidden = true; valueField.isHidden = true
                    hint.stringValue = L("在主视频轨道的 {0} 个片段之间自动放置 {1} 条分割线", [String(clipCount), String(max(0, clipCount - 1))])
                }
            }
            alert.layout()
            if isText { alert.window.makeFirstResponder(textView) }
        }
        mode.actionBlock = updateControls
        updateControls()

        let response = withExtendedLifetime((textDelegate, mergeTarget)) { alert.runModal() }
        guard response == .alertFirstButtonReturn else { return false }

        do {
            let next: Project
            let actionName: String
            switch mode.indexOfSelectedItem {
            case 0:
                next = try project.settingSplitMarks(fromText: textView.string, mergeExisting: mergeCheckbox.state == .on)
                actionName = L("输入多行切点")
            case 1:
                let raw = valueField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let parts = Int(raw) else { throw SubtitleError.invalid(L("请输入有效的分段数量（整数）")) }
                next = try project.settingEvenSplitMarks(parts: parts)
                actionName = L("批量添加分割线")
            case 2:
                let raw = valueField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
                guard let seconds = Double(raw), seconds.isFinite, seconds > 0 else {
                    throw SubtitleError.invalid(L("请输入有效的每段时长（秒）"))
                }
                next = try project.settingIntervalSplitMarks(intervalMs: Int64((seconds * 1000).rounded()))
                actionName = L("批量添加分割线")
            default:
                next = try project.settingClipBoundarySplitMarks()
                actionName = L("批量添加分割线")
            }
            selectedSplitMark = nil
            timeline.selectedSplitMark = nil
            commit(next, name: actionName)
            if project == next {
                statusLabel.stringValue = L("已添加 {0} 条分割线 · 共 {1} 段（⌘Z 撤销）", [String(next.splitPoints.count), String(next.splitSegments.count)])
                return true
            }
            return false
        } catch {
            showError(error)
            return false
        }
    }

    @objc func exportSplitVideos() {
        guard !busy else { return }
        guard !project.allClips.isEmpty, project.duration > 0 else {
            statusLabel.stringValue = L("请先导入视频")
            return
        }
        pauseForEditing()
        if !project.hasSplitMarks {
            let alert = NSAlert()
            alert.messageText = L("尚未添加分割线")
            alert.informativeText = L("可以在时间轴上点击“添加分割线”按钮、双击标尺或按 ⇧⌘B 添加分割线，也可以输入多行切点时间或按规则批量生成。")
            alert.addButton(withTitle: L("输入多行切点…"))
            alert.addButton(withTitle: L("批量添加分割线…"))
            let hasMultipleClips = project.clips.count > 1
            if hasMultipleClips {
                alert.addButton(withTitle: L("按片段边界分段（{0} 段）", [String(project.clips.count)]))
            }
            alert.addButton(withTitle: L("取消")).keyEquivalent = "\u{1b}"
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                guard presentBatchSplitMarksDialog(initialMode: 0), project.hasSplitMarks else { return }
            } else if response == .alertSecondButtonReturn {
                guard presentBatchSplitMarksDialog(initialMode: 1), project.hasSplitMarks else { return }
            } else if hasMultipleClips && response == .alertThirdButtonReturn {
                do {
                    let next = try project.settingClipBoundarySplitMarks()
                    commit(next, name: L("按片段边界添加分割线"))
                    guard project.hasSplitMarks else { return }
                } catch {
                    showError(error)
                    return
                }
            } else {
                return
            }
        }
        presentSplitExportDialog()
    }

    func presentSplitExportDialog(preferredColor: VideoColor? = nil, preferredSubtitles: Bool? = nil) {
        let segments = project.splitSegments
        guard !segments.isEmpty else { return }
        let formats: [VideoColor]
        let formatDescription: String
        do {
            (formats, formatDescription) = try MediaProbe.formats(project)
        } catch {
            showError(error)
            return
        }

        final class FlippedBox: NSView { override var isFlipped: Bool { true } }
        final class PrefixDelegate: NSObject, NSTextFieldDelegate {
            var onChange: (() -> Void)?
            func controlTextDidChange(_ obj: Notification) { onChange?() }
        }

        let alert = NSAlert()
        alert.messageText = L("分段导出")
        alert.informativeText = L("共 {0} 条分割线，将依次导出 {1} 个 MP4 文件。\n{2}", [
            String(project.splitPoints.count),
            String(segments.count),
            formatDescription
        ])

        let box = FlippedBox(frame: NSRect(x: 0, y: 0, width: 470, height: 368))

        let defaultStem = SplitExportNaming.sanitizedPrefix(
            URL(fileURLWithPath: project.videoPath.isEmpty ? (project.allClips.first?.path ?? "Video") : project.videoPath)
                .deletingPathExtension().lastPathComponent
        )
        let prefixLabel = label(L("文件名前缀"), size: 12)
        prefixLabel.frame = NSRect(x: 0, y: 4, width: 105, height: 24)
        box.addSubview(prefixLabel)

        let prefixField = NSTextField(string: defaultStem)
        prefixField.frame = NSRect(x: 112, y: 2, width: 358, height: 24)
        box.addSubview(prefixField)

        let losslessReason = project.losslessSplitUnavailableReason
        let canLossless = losslessReason == nil
        let modeLabel = label(L("导出方式"), size: 12)
        modeLabel.frame = NSRect(x: 0, y: 38, width: 105, height: 24)
        box.addSubview(modeLabel)

        let modeChoice = ActionPopUp(frame: NSRect(x: 112, y: 34, width: 358, height: 28), items: [
            L("快速无损分割（不重编码，体积不变）"),
            L("重新编码（精确到帧，保留字幕与特效）")
        ]) {}
        modeChoice.autoenablesItems = false
        modeChoice.menu?.items[0].isEnabled = canLossless
        modeChoice.selectItem(at: canLossless ? 0 : 1)
        box.addSubview(modeChoice)

        let modeHint = label("", size: 11, color: muted)
        modeHint.frame = NSRect(x: 112, y: 66, width: 358, height: 30)
        modeHint.maximumNumberOfLines = 2
        modeHint.lineBreakMode = .byWordWrapping
        box.addSubview(modeHint)

        let formatLabel = label(L("输出格式"), size: 12)
        formatLabel.frame = NSRect(x: 0, y: 104, width: 105, height: 24)
        box.addSubview(formatLabel)

        let formatChoice = NSPopUpButton(frame: NSRect(x: 112, y: 100, width: 358, height: 28))
        formatChoice.addItems(withTitles: formats.map(\.title))
        if let preferredColor, let idx = formats.firstIndex(of: preferredColor) {
            formatChoice.selectItem(at: idx)
        } else {
            formatChoice.selectItem(at: formats.count - 1)
        }
        box.addSubview(formatChoice)

        func updateModeUI() {
            let lossless = canLossless && modeChoice.indexOfSelectedItem == 0
            formatChoice.isEnabled = !lossless
            formatLabel.textColor = lossless ? muted : .labelColor
            if lossless {
                modeHint.stringValue = L("直接复制原音视频流，速度极快且体积基本不变；切点对齐附近关键帧，可能存在零点几秒误差。")
            } else if let reason = losslessReason {
                modeHint.stringValue = reason
            } else {
                modeHint.stringValue = L("按所选格式重新编码，可精确到帧并烧录字幕与特效。")
            }
        }
        modeChoice.actionBlock = updateModeUI
        updateModeUI()

        var outputDirectory = videoOutputDirectory
        let folderLabel = label(L("输出文件夹"), size: 12)
        folderLabel.frame = NSRect(x: 0, y: 140, width: 105, height: 24)
        box.addSubview(folderLabel)

        let folderField = NSTextField(labelWithString: outputDirectory.path)
        folderField.lineBreakMode = .byTruncatingMiddle
        folderField.font = .systemFont(ofSize: 11)
        folderField.textColor = muted
        folderField.frame = NSRect(x: 112, y: 142, width: 256, height: 20)
        box.addSubview(folderField)

        let chooseFolder = ActionButton(L("选择…")) {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.allowsMultipleSelection = false
            panel.directoryURL = outputDirectory
            panel.prompt = L("选择")
            if panel.runModal() == .OK, let url = panel.url {
                outputDirectory = url
                folderField.stringValue = url.path
            }
        }
        chooseFolder.frame = NSRect(x: 374, y: 136, width: 96, height: 28)
        box.addSubview(chooseFolder)

        let languages = project.subtitleFiles().map(\.language)
        let subtitlesCheckbox = NSButton(checkboxWithTitle: L("同时导出字幕文件（SRT）"), target: nil, action: nil)
        subtitlesCheckbox.frame = NSRect(x: 0, y: 172, width: 470, height: 22)
        subtitlesCheckbox.isEnabled = !languages.isEmpty
        let defaultSubtitles = preferredSubtitles ?? UserDefaults.standard.bool(forKey: Self.exportSubtitleFilesKey)
        subtitlesCheckbox.state = !languages.isEmpty && defaultSubtitles ? .on : .off
        subtitlesCheckbox.toolTip = languages.isEmpty
            ? L("工程中没有字幕")
            : L("为每个分段保存对应时间的 {0}", [languages.map { "." + $0.rawValue + ".srt" }.joined(separator: " / ")])
        box.addSubview(subtitlesCheckbox)

        let listTitle = label(L("导出分段列表（勾选需要导出的分段）"), size: 11, color: muted)
        listTitle.frame = NSRect(x: 0, y: 200, width: 470, height: 18)
        box.addSubview(listTitle)

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 222, width: 470, height: 142))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let rowHeight: CGFloat = 24
        let listDoc = FlippedBox(frame: NSRect(x: 0, y: 0, width: 452, height: max(136, CGFloat(segments.count) * rowHeight + 8)))
        var segmentChecks: [NSButton] = []
        let speed = project.speed
        func rowTitle(for segment: SplitSegment, prefix: String) -> String {
            let exportedDuration = Double(segment.duration) / speed / 1000
            let name = SplitExportNaming.fileName(prefix: prefix, index: segment.index, total: segments.count)
            return String(format: "#%d  %@ – %@ (%.1fs)  →  %@", segment.index, Self.formatSplitTime(segment.start), Self.formatSplitTime(segment.end), exportedDuration, name)
        }
        for (i, segment) in segments.enumerated() {
            let check = NSButton(checkboxWithTitle: rowTitle(for: segment, prefix: defaultStem), target: nil, action: nil)
            check.state = .on
            check.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            check.frame = NSRect(x: 8, y: 4 + CGFloat(i) * rowHeight, width: 436, height: 22)
            listDoc.addSubview(check)
            segmentChecks.append(check)
        }
        scroll.documentView = listDoc
        box.addSubview(scroll)

        let prefixDelegate = PrefixDelegate()
        prefixDelegate.onChange = {
            let prefix = SplitExportNaming.sanitizedPrefix(prefixField.stringValue, fallback: defaultStem)
            for (check, segment) in zip(segmentChecks, segments) {
                check.title = rowTitle(for: segment, prefix: prefix)
            }
        }
        prefixField.delegate = prefixDelegate

        alert.accessoryView = box
        alert.addButton(withTitle: L("开始分段导出"))
        alert.addButton(withTitle: L("取消")).keyEquivalent = "\u{1b}"

        let response = withExtendedLifetime(prefixDelegate) { alert.runModal() }
        guard response == .alertFirstButtonReturn else { return }

        let chosenSegments = zip(segments, segmentChecks).compactMap { $0.1.state == .on ? $0.0 : nil }
        guard !chosenSegments.isEmpty else {
            showError(SubtitleError.invalid(L("请选择至少一个分段")))
            return
        }
        let prefix = SplitExportNaming.sanitizedPrefix(prefixField.stringValue, fallback: defaultStem)
        let mode: SplitExportMode = (canLossless && modeChoice.indexOfSelectedItem == 0)
            ? .lossless
            : .reencode(formats[formatChoice.indexOfSelectedItem])
        let includeSRT = subtitlesCheckbox.isEnabled && subtitlesCheckbox.state == .on
        if subtitlesCheckbox.isEnabled {
            UserDefaults.standard.set(includeSRT, forKey: Self.exportSubtitleFilesKey)
        }
        UserDefaults.standard.set(outputDirectory.path, forKey: "editor.videoOutputDirectory")

        var destinations = SplitExportNaming.outputURLs(prefix: prefix, segments: chosenSegments, total: segments.count, in: outputDirectory)
        let existing = destinations.filter { FileManager.default.fileExists(atPath: $0.path) }
        if !existing.isEmpty {
            let conflict = NSAlert()
            conflict.alertStyle = .warning
            conflict.messageText = L("目标文件夹中已有同名文件")
            conflict.informativeText = L("发现 {0} 个同名文件（例如 {1}）。请选择自动重命名或覆盖。", [
                String(existing.count),
                existing[0].lastPathComponent
            ])
            conflict.addButton(withTitle: L("自动重命名"))
            conflict.addButton(withTitle: L("覆盖现有文件"))
            conflict.addButton(withTitle: L("取消")).keyEquivalent = "\u{1b}"
            switch conflict.runModal() {
            case .alertFirstButtonReturn:
                destinations = SplitExportNaming.uniqueOutputURLs(prefix: prefix, segments: chosenSegments, total: segments.count, in: outputDirectory)
            case .alertSecondButtonReturn:
                break
            default:
                return
            }
        }

        runSplitExport(segments: chosenSegments, destinations: destinations, mode: mode, subtitleFiles: includeSRT)
    }

    func runSplitExport(segments: [SplitSegment], destinations: [URL], mode: SplitExportMode, subtitleFiles: Bool) {
        let snapshot = project
        let job = SplitVideoExporter()
        splitExporter = job
        setBusy(true, indeterminate: false)
        progress.doubleValue = 0
        let modeTag = mode == .lossless ? L("快速无损") + " · " : ""
        statusLabel.stringValue = modeTag + L("正在分段导出（1 / {0}）…", [String(segments.count)])
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                var last = Date.distantPast
                let result = try job.run(project: snapshot, segments: segments, destinations: destinations, mode: mode, subtitleFiles: subtitleFiles) { part, total, overall in
                    if Date().timeIntervalSince(last) > 0.12 || overall >= 1 {
                        last = Date()
                        DispatchQueue.main.async {
                            self?.progress.doubleValue = overall
                            self?.statusLabel.stringValue = modeTag + L("正在分段导出（{0} / {1}）· {2}%", [String(part), String(total), String(Int(overall * 100))])
                        }
                    }
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.splitExporter = nil
                    self.setBusy(false)
                    let srtSummary = result.subtitles.isEmpty ? "" : " · " + L("字幕文件 {0} 个", [String(result.subtitles.count)])
                    self.statusLabel.stringValue = modeTag + L("分段导出完成：共 {0} 个视频", [String(result.videos.count)]) + srtSummary
                    NSWorkspace.shared.activateFileViewerSelecting(result.videos + result.subtitles)
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.splitExporter = nil
                    self.setBusy(false)
                    self.statusLabel.stringValue = error.localizedDescription
                    self.showError(error)
                }
            }
        }
    }
}
