import Foundation

/// One segment produced by splitting the project timeline at `Project.splitMarks`.
public struct SplitSegment: Equatable {
    public let index: Int
    public let start: Int64
    public let end: Int64
    public var duration: Int64 { end - start }
    public init(index: Int, start: Int64, end: Int64) {
        self.index = index
        self.start = start
        self.end = end
    }
}

/// A single unmodified source range that can be split-exported via lossless stream copy
/// without re-encoding.
public struct PassthroughSlice: Equatable {
    public let path: String
    public let sourceStart: Int64
    public let sourceEnd: Int64
    public var duration: Int64 { sourceEnd - sourceStart }
    public init(path: String, sourceStart: Int64, sourceEnd: Int64) {
        self.path = path
        self.sourceStart = sourceStart
        self.sourceEnd = sourceEnd
    }
}

/// Parses single or multi-line split timestamps (`HH:MM:SS`, `MM:SS`, optional `.mmm`/`,mmm`, or seconds).
public enum SplitTimeParser {
    /// Formats a split timestamp cleanly as `HH:MM:SS` (or `HH:MM:SS.mmm` when milliseconds are non-zero).
    public static func format(_ ms: Int64) -> String {
        let clamped = max(0, ms)
        let h = clamped / 3_600_000
        let m = (clamped / 60_000) % 60
        let s = (clamped / 1000) % 60
        let frac = clamped % 1000
        if frac == 0 {
            return String(format: "%02lld:%02lld:%02lld", h, m, s)
        }
        return String(format: "%02lld:%02lld:%02lld.%03lld", h, m, s, frac)
    }

    /// Parses one timestamp token into integer milliseconds.
    /// Supports `HH:MM:SS(.mmm)`, `MM:SS(.mmm)`, and plain seconds (e.g. `280` or `280.5`).
    public static func parseTimestamp(_ raw: String) -> Int64? {
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "：", with: ":")
            .replacingOccurrences(of: "，", with: ".")
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "。", with: ".")
        guard !normalized.isEmpty else { return nil }

        func parseSecondsAndMillis(_ token: String) -> (Int64, Int64)? {
            let dotParts = token.split(separator: ".", omittingEmptySubsequences: false)
            guard dotParts.count == 1 || dotParts.count == 2 else { return nil }
            guard !dotParts[0].isEmpty, dotParts[0].allSatisfy(\.isASCII), let whole = Int64(dotParts[0]), whole >= 0 else { return nil }
            var millis: Int64 = 0
            if dotParts.count == 2 {
                let frac = String(dotParts[1])
                guard !frac.isEmpty, frac.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
                let padded = frac.count >= 3 ? String(frac.prefix(3)) : frac + String(repeating: "0", count: 3 - frac.count)
                guard let m = Int64(padded) else { return nil }
                millis = m
            }
            return (whole, millis)
        }

        let parts = normalized.split(separator: ":", omittingEmptySubsequences: false)
        switch parts.count {
        case 1:
            var token = String(parts[0])
            if token.hasSuffix("s") || token.hasSuffix("S") { token.removeLast() }
            guard let (sec, ms) = parseSecondsAndMillis(token), sec < 360_000_000 else { return nil }
            return sec * 1000 + ms
        case 2:
            guard !parts[0].isEmpty, parts[0].allSatisfy({ $0.isASCII && $0.isNumber }),
                  let m = Int64(parts[0]), m >= 0, m < 6_000_000,
                  let (s, ms) = parseSecondsAndMillis(String(parts[1])), s < 60 else { return nil }
            return (m * 60 + s) * 1000 + ms
        case 3:
            guard !parts[0].isEmpty, parts[0].allSatisfy({ $0.isASCII && $0.isNumber }),
                  !parts[1].isEmpty, parts[1].allSatisfy({ $0.isASCII && $0.isNumber }),
                  let h = Int64(parts[0]), h >= 0, h < 100_000,
                  let m = Int64(parts[1]), m >= 0, m < 60,
                  let (s, ms) = parseSecondsAndMillis(String(parts[2])), s < 60 else { return nil }
            return (h * 3600 + m * 60 + s) * 1000 + ms
        default:
            return nil
        }
    }

    /// Parses multi-line text into `(lineNumber, timestampMs)` pairs.
    /// Blank lines are ignored; optional trailing labels after whitespace (e.g. `00:04:40 Chapter 1`) are allowed.
    public static func parseLines(_ text: String) throws -> [(line: Int, time: Int64)] {
        let normalized = text
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var result: [(line: Int, time: Int64)] = []
        for (index, rawLine) in normalized.components(separatedBy: "\n").enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let token = trimmed.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? trimmed
            guard let ms = parseTimestamp(token) else {
                throw SubtitleError.invalid(L("第 {0} 行时间格式无效：{1}（支持 HH:MM:SS、MM:SS 或秒数）", [String(index + 1), trimmed]))
            }
            result.append((index + 1, ms))
        }
        guard !result.isEmpty else {
            throw SubtitleError.invalid(L("请至少输入一个切点时间"))
        }
        return result
    }
}

public enum SplitExportNaming {
    /// Clean filename stem; falls back to `"Video"` if empty.
    public static func sanitizedPrefix(_ raw: String, fallback: String = "Video") -> String {
        let invalid = CharacterSet(charactersIn: "/:\\\n\r\t")
        let cleaned = raw.components(separatedBy: invalid).joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? fallback : cleaned
    }

    /// Output file name for one segment, e.g. `Paris-01.mp4`.
    public static func fileName(prefix: String, index: Int, total: Int) -> String {
        let digits = max(2, String(max(1, total)).count)
        let number = String(format: "%0\(digits)d", index)
        return "\(sanitizedPrefix(prefix))-\(number).mp4"
    }

    /// Output URLs for the chosen segments inside `directory`.
    public static func outputURLs(prefix: String, segments: [SplitSegment], total: Int, in directory: URL) -> [URL] {
        segments.map { segment in
            directory.appendingPathComponent(fileName(prefix: prefix, index: segment.index, total: total))
        }
    }

    /// Output URLs avoiding existing files by adding `-2`, `-3`, … to the prefix when any target exists.
    public static func uniqueOutputURLs(prefix: String, segments: [SplitSegment], total: Int, in directory: URL, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> [URL] {
        let base = sanitizedPrefix(prefix)
        var candidate = outputURLs(prefix: base, segments: segments, total: total, in: directory)
        var suffix = 2
        while candidate.contains(where: exists) {
            candidate = outputURLs(prefix: "\(base)-\(suffix)", segments: segments, total: total, in: directory)
            suffix += 1
        }
        return candidate
    }
}

extension Project {
    /// Sorted split timestamps in milliseconds inside `0..<duration`.
    public var splitPoints: [Int64] { splitMarks ?? [] }

    public var hasSplitMarks: Bool { !splitPoints.isEmpty }

    /// Segments defined by `[0] + splitPoints + [duration]`.
    public var splitSegments: [SplitSegment] {
        guard duration > 0 else { return [] }
        let points = splitPoints.filter { $0 > 0 && $0 < duration }
        let boundaries = [0] + points + [duration]
        return zip(boundaries, boundaries.dropFirst()).enumerated().map { offset, pair in
            SplitSegment(index: offset + 1, start: pair.0, end: pair.1)
        }
    }

    public func validateSplitMarks() throws {
        guard let marks = splitMarks else { return }
        var last: Int64 = 0
        for mark in marks {
            guard mark > last, mark < duration else {
                throw SubtitleError.invalid(L("分割线时间无效：必须在视频内部且不重复"))
            }
            last = mark
        }
    }

    /// Drops split marks that fall outside `0..<duration` after the timeline is shortened.
    public mutating func clampSplitMarks() {
        guard let marks = splitMarks else { return }
        var kept: [Int64] = []
        var last: Int64 = 0
        for mark in marks.sorted() where mark > last && mark < duration {
            kept.append(mark)
            last = mark
        }
        splitMarks = kept.isEmpty ? nil : kept
    }

    public func addingSplitMark(at time: Int64, tolerance: Int64 = 0) throws -> Project {
        guard duration > 0, time > 0, time < duration else {
            throw SubtitleError.invalid(L("请将播放头放在视频内部再添加分割线"))
        }
        if splitPoints.contains(where: { abs($0 - time) <= tolerance }) {
            throw SubtitleError.invalid(L("当前位置已有分割线"))
        }
        var next = self
        next.splitMarks = (splitPoints + [time]).sorted()
        try next.validate()
        return next
    }

    public func removingSplitMark(at time: Int64) throws -> Project {
        guard splitPoints.contains(time) else {
            throw SubtitleError.invalid(L("找不到要删除的分割线"))
        }
        var next = self
        let remaining = splitPoints.filter { $0 != time }
        next.splitMarks = remaining.isEmpty ? nil : remaining
        try next.validate()
        return next
    }

    public func movingSplitMark(from oldTime: Int64, to newTime: Int64) throws -> Project {
        guard splitPoints.contains(oldTime) else {
            throw SubtitleError.invalid(L("找不到要移动的分割线"))
        }
        guard newTime > 0, newTime < duration else {
            throw SubtitleError.invalid(L("分割线必须位于视频时间范围内"))
        }
        let others = splitPoints.filter { $0 != oldTime }
        guard !others.contains(newTime) else {
            throw SubtitleError.invalid(L("目标位置已有分割线"))
        }
        var next = self
        next.splitMarks = (others + [newTime]).sorted()
        try next.validate()
        return next
    }

    public func clearingSplitMarks() -> Project {
        var next = self
        next.splitMarks = nil
        return next
    }

    /// Replaces (or merges with) split marks parsed from multi-line text such as:
    /// ```
    /// 00:04:40
    /// 00:09:06
    /// 00:13:32
    /// ```
    public func settingSplitMarks(fromText text: String, mergeExisting: Bool = false) throws -> Project {
        guard duration > 1 else { throw SubtitleError.invalid(L("视频时长太短，无法添加分割线")) }
        let entries = try SplitTimeParser.parseLines(text)
        var parsed: [Int64] = []
        for entry in entries {
            guard entry.time > 0, entry.time < duration else {
                throw SubtitleError.invalid(L("第 {0} 行切点 {1} 超出视频范围（总时长 {2}）", [
                    String(entry.line),
                    SplitTimeParser.format(entry.time),
                    SplitTimeParser.format(duration)
                ]))
            }
            parsed.append(entry.time)
        }
        let combined = Array(Set(mergeExisting ? (splitPoints + parsed) : parsed)).sorted()
        guard combined.count <= 500 else {
            throw SubtitleError.invalid(L("分段数量不能超过 500 段"))
        }
        var next = self
        next.splitMarks = combined
        try next.validate()
        return next
    }

    /// Replaces split marks with `parts - 1` evenly spaced lines across the timeline.
    public func settingEvenSplitMarks(parts: Int) throws -> Project {
        guard duration > 1 else { throw SubtitleError.invalid(L("视频时长太短，无法添加分割线")) }
        guard parts >= 2, parts <= 500, Int64(parts) <= duration else {
            throw SubtitleError.invalid(L("分段数量须在 2 到 500 之间且不超过视频时长"))
        }
        var marks: [Int64] = []
        for i in 1..<parts {
            let t = Int64((Double(duration) * Double(i) / Double(parts)).rounded())
            if t > (marks.last ?? 0), t < duration { marks.append(t) }
        }
        guard !marks.isEmpty else { throw SubtitleError.invalid(L("视频时长太短，无法添加分割线")) }
        var next = self
        next.splitMarks = marks
        try next.validate()
        return next
    }

    /// Replaces split marks with lines every `intervalMs` milliseconds.
    public func settingIntervalSplitMarks(intervalMs: Int64) throws -> Project {
        guard duration > 1 else { throw SubtitleError.invalid(L("视频时长太短，无法添加分割线")) }
        guard intervalMs >= 500, intervalMs < duration else {
            throw SubtitleError.invalid(L("每段时长须至少 0.5 秒且小于视频总时长"))
        }
        guard duration / intervalMs <= 500 else {
            throw SubtitleError.invalid(L("分段数量不能超过 500 段，请调大每段时长"))
        }
        var marks: [Int64] = []
        var cursor = intervalMs
        while cursor < duration {
            marks.append(cursor)
            cursor += intervalMs
        }
        var next = self
        next.splitMarks = marks
        try next.validate()
        return next
    }

    /// Replaces split marks with boundaries between consecutive main-track clips.
    public func settingClipBoundarySplitMarks() throws -> Project {
        let places = placements
        guard places.count > 1 else {
            throw SubtitleError.invalid(L("主视频轨道只有一个片段，请先分割素材或使用等分添加分割线"))
        }
        var marks: [Int64] = []
        for i in 1..<places.count {
            let cut = places[i].start + places[i].clip.transition / 2
            if cut > (marks.last ?? 0), cut < duration { marks.append(cut) }
        }
        guard !marks.isEmpty else {
            throw SubtitleError.invalid(L("没有可用的片段边界"))
        }
        var next = self
        next.splitMarks = marks
        try next.validate()
        return next
    }

    /// Nearest split mark before `time`, or nil when none precedes it.
    public func previousSplitMark(before time: Int64) -> Int64? {
        splitPoints.last { $0 < time }
    }

    /// Nearest split mark after `time`, or nil when none follows it.
    public func nextSplitMark(after time: Int64) -> Int64? {
        splitPoints.first { $0 > time }
    }

    /// Builds a standalone valid `Project` for timeline interval `[start, end)`, preserving video tracks,
    /// effects, LUTs, erase regions, speed/ramps, split screen, background music, subtitles, text tracks,
    /// and playback speed.
    public func sliced(from start: Int64, to end: Int64) throws -> Project {
        guard start >= 0, end > start, end <= duration else {
            throw SubtitleError.invalid(L("分段区间无效"))
        }
        func sliceClip(_ original: VideoClip, placementStart pStart: Int64, placementEnd pEnd: Int64, cutStart: Int64, cutEnd: Int64) -> VideoClip? {
            let a = max(pStart, cutStart), b = min(pEnd, cutEnd)
            guard b > a else { return nil }
            var clip = original
            var srcStart = original.sourceTime(atOffset: a - pStart)
            var srcEnd = original.sourceTime(atOffset: b - pStart)
            srcStart = max(original.sourceStart, min(original.sourceEnd, srcStart))
            srcEnd = max(original.sourceStart, min(original.sourceEnd, srcEnd))
            if srcEnd <= srcStart {
                if srcStart < original.sourceEnd { srcEnd = srcStart + 1 }
                else if srcEnd > original.sourceStart { srcStart = srcEnd - 1 }
                else { return nil }
            }
            clip.sourceStart = srcStart
            clip.sourceEnd = srcEnd
            clip.timelineGap = nil
            clip.transition = 0
            if a > pStart { clip.effects.fadeIn = 0 }
            if b < pEnd { clip.effects.fadeOut = 0 }
            let dur = clip.duration
            guard dur > 0 else { return nil }
            clip.effects.fadeIn = min(clip.effects.fadeIn, dur)
            clip.effects.fadeOut = min(clip.effects.fadeOut, max(0, dur - clip.effects.fadeIn))
            return clip
        }

        // 1. Main track clips, resolving any dissolve cut by the segment boundaries.
        struct MainEntry {
            let origIndex: Int
            let origStart: Int64
            let origEnd: Int64
            let origClip: VideoClip
            var clip: VideoClip
            var localStart: Int64
            var localEnd: Int64
            var transition: Int64
        }
        let places = placements
        var entries: [MainEntry] = []
        for (i, p) in places.enumerated() {
            let a = max(p.start, start), b = min(p.end, end)
            guard b > a, let sliced = sliceClip(p.clip, placementStart: p.start, placementEnd: p.end, cutStart: start, cutEnd: end) else { continue }
            entries.append(MainEntry(
                origIndex: i, origStart: p.start, origEnd: p.end, origClip: p.clip,
                clip: sliced, localStart: a - start, localEnd: b - start, transition: p.clip.transition
            ))
        }
        var resolved: [MainEntry] = []
        for var entry in entries {
            if var prev = resolved.last, entry.localStart < prev.localEnd {
                let overlap = prev.localEnd - entry.localStart
                let fullDissolveInside = entry.origIndex == prev.origIndex + 1
                    && entry.transition > 0
                    && entry.origStart >= start
                    && prev.origEnd <= end
                    && overlap <= prev.clip.duration / 2
                    && overlap <= entry.clip.duration / 2
                if fullDissolveInside {
                    entry.transition = overlap
                    resolved.append(entry)
                } else {
                    // Split cut inside a dissolve (or too short to keep it): make a clean cut at the midpoint.
                    let mid = (entry.localStart + prev.localEnd) / 2
                    let absMid = start + mid
                    resolved.removeLast()
                    if absMid > max(prev.origStart, start),
                       let trimmedPrev = sliceClip(prev.origClip, placementStart: prev.origStart, placementEnd: prev.origEnd, cutStart: max(prev.origStart, start), cutEnd: absMid) {
                        prev.clip = trimmedPrev
                        prev.localEnd = mid
                        resolved.append(prev)
                    }
                    entry.transition = 0
                    if min(entry.origEnd, end) > absMid,
                       let trimmedNext = sliceClip(entry.origClip, placementStart: entry.origStart, placementEnd: entry.origEnd, cutStart: absMid, cutEnd: min(entry.origEnd, end)) {
                        entry.clip = trimmedNext
                        entry.localStart = mid
                        resolved.append(entry)
                    }
                }
            } else {
                entry.transition = 0
                resolved.append(entry)
            }
        }
        var mainClips: [VideoClip] = []
        var cursor: Int64 = 0
        for (i, entry) in resolved.enumerated() {
            var clip = entry.clip
            if i > 0, entry.transition > 0 {
                let maxTrans = min(clip.duration / 2, mainClips[i - 1].duration / 2)
                if maxTrans > 0 {
                    clip.transition = min(entry.transition, maxTrans)
                    clip.timelineGap = nil
                    cursor = cursor - clip.transition + clip.duration
                } else {
                    clip.transition = 0
                    let gap = max(0, entry.localStart - cursor)
                    clip.timelineGap = gap > 0 ? gap : nil
                    cursor = cursor + gap + clip.duration
                }
            } else {
                clip.transition = 0
                let gap = max(0, entry.localStart - cursor)
                clip.timelineGap = gap > 0 ? gap : nil
                cursor = cursor + gap + clip.duration
            }
            mainClips.append(clip)
        }
        // Hold last frame for a split-screen main clip that ended before `start` and is still visible.
        if mainClips.isEmpty, let last = places.last, last.clip.frame != nil, visibleEnd(of: last) > start {
            var held = last.clip
            held.sourceStart = max(held.sourceStart, held.sourceEnd - 40)
            held.speed = nil; held.speedRamp = nil
            held.timelineGap = nil; held.transition = 0
            held.effects.fadeIn = 0; held.effects.fadeOut = 0
            if held.duration > 0 { mainClips = [held] }
        }

        // 2. Additional video tracks.
        var slicedLayers: [VideoLayer] = []
        for track in layerTracks {
            var trackEntries: [VideoLayer] = []
            var trackEnd: Int64 = 0
            for layer in track {
                guard let clip = sliceClip(layer.clip, placementStart: layer.start, placementEnd: layer.end, cutStart: start, cutEnd: end) else { continue }
                var nextLayer = layer
                nextLayer.clip = clip
                nextLayer.start = max(trackEnd, max(layer.start, start) - start)
                nextLayer.locked = nil
                trackEnd = nextLayer.end
                trackEntries.append(nextLayer)
            }
            if trackEntries.isEmpty, let last = track.last, last.clip.frame != nil,
               visibleEnd(of: ClipPlacement(clip: last.clip, start: last.start)) > start {
                var held = last
                held.clip.sourceStart = max(held.clip.sourceStart, held.clip.sourceEnd - 40)
                held.clip.speed = nil; held.clip.speedRamp = nil
                held.clip.transition = 0; held.clip.timelineGap = nil
                held.clip.effects.fadeIn = 0; held.clip.effects.fadeOut = 0
                held.start = 0; held.muted = true; held.locked = nil
                if held.clip.duration > 0 { trackEntries = [held] }
            }
            slicedLayers.append(contentsOf: trackEntries)
        }

        guard !mainClips.isEmpty || !slicedLayers.isEmpty else {
            throw SubtitleError.invalid(L("该分段内没有视频画面，无法导出"))
        }

        var next = self
        next.videoClips = mainClips
        next.videoLayers = slicedLayers.isEmpty ? nil : slicedLayers
        next.videoPath = next.allClips.first?.path ?? ""
        next.duration = next.videoDuration
        guard next.duration > 0 else {
            throw SubtitleError.invalid(L("该分段内没有视频画面，无法导出"))
        }
        next.splitMarks = nil
        next.lockVideoTrack = nil
        next.lockedSubtitleLanguages = nil
        if var tracks = next.textTracks {
            for i in tracks.indices { tracks[i].locked = nil }
            next.textTracks = tracks
        }
        // If main track was synthesized only as a held split-screen frame, keep it silent.
        if resolved.isEmpty && !mainClips.isEmpty { next.muteVideoAudio = true }

        // 3. Background music clipped and shifted to [0, next.duration).
        let slicedMusic: [BackgroundMusic] = music.compactMap { m in
            let mEnd = m.start + m.duration
            let a = max(m.start, start), b = min(mEnd, end)
            guard b > a else { return nil }
            var copy = m
            copy.start = a - start
            copy.sourceStart = m.sourceStart + (a - m.start)
            copy.sourceEnd = m.sourceStart + (b - m.start)
            guard copy.sourceEnd > copy.sourceStart else { return nil }
            return copy
        }
        next.backgroundMusic = slicedMusic.isEmpty ? nil : slicedMusic

        // 4. Subtitles & text tracks clipped and shifted to [0, next.duration).
        next.cues = cues.compactMap { cue in
            let a = max(cue.start, start), b = min(cue.end, end)
            guard b > a else { return nil }
            var copy = cue
            copy.start = a - start
            copy.end = min(b - start, next.duration)
            return copy.end > copy.start ? copy : nil
        }

        // 5. Cover art.
        if let cover = self.cover {
            if let path = cover.imagePath, !path.isEmpty {
                next.cover = cover
            } else if let t = cover.time, t >= start, t < end {
                next.cover = VideoCover(time: min(t - start, max(0, next.duration - 1)))
            } else {
                next.cover = nil
            }
        }

        try next.validate()
        return next
    }

    /// Non-nil when this project (or sliced segment) represents one continuous unmodified source
    /// video range and can be exported via lossless stream passthrough without re-encoding.
    public var passthroughSlice: PassthroughSlice? {
        guard losslessSplitUnavailableReason == nil,
              let first = clips.first,
              let last = clips.last,
              last.sourceEnd > first.sourceStart else { return nil }
        return PassthroughSlice(path: first.path, sourceStart: first.sourceStart, sourceEnd: last.sourceEnd)
    }

    public var canLosslessSplit: Bool { passthroughSlice != nil }

    /// Explains why lossless passthrough split is unavailable for this project, or `nil` when supported.
    public var losslessSplitUnavailableReason: String? {
        guard !clips.isEmpty else { return L("当前没有可无损分割的主视频") }
        if !displayedCues.isEmpty {
            return L("含可见字幕或文字，需重新编码烧录（隐藏字幕轨道后可无损分割）")
        }
        if !layers.isEmpty || !music.isEmpty {
            return L("含附加视频轨道或背景音乐，需重新编码")
        }
        if speed != 1 || canvas != .source || isVideoHidden || isVideoMuted || !(cover?.isEmpty ?? true) {
            return L("含变速、画布调整、隐藏/静音或封面设置，需重新编码")
        }
        let first = clips[0]
        var expectedSource = first.sourceStart
        for clip in clips {
            if clip.path != first.path || clip.gap != 0 || clip.transition != 0 || clip.sourceStart != expectedSource {
                return L("含多素材拼接、片段空档、叠化或非连续裁剪，需重新编码")
            }
            if clip.effects != ClipEffects() || clip.look != nil || clip.frame != nil
                || !(clip.crop?.isEmpty ?? true) || !(clip.eraseRegions ?? []).isEmpty || clip.hasSpeedChange {
                return L("含特效、LUT 调色、去字、裁剪、分屏或变速，需重新编码")
            }
            expectedSource = clip.sourceEnd
        }
        return expectedSource > first.sourceStart ? nil : L("当前没有可无损分割的主视频")
    }
}
