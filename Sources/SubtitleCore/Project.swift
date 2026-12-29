import Foundation

public enum Language: String, Codable, CaseIterable { case fr, zh, en
    public var title: String { self == .fr ? L("法语") : (self == .en ? L("英语") : L("中文")) }
}

public struct GenerationLanguages: Codable, Equatable {
    public var source: Language
    public var target: Language
    public init(source: Language = .fr, target: Language = .zh) { self.source=source; self.target=target }
}
public struct RGBA: Codable, Equatable, Hashable {
    public var r: Double; public var g: Double; public var b: Double; public var a: Double
    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) { self.r=r; self.g=g; self.b=b; self.a=a }
    public static let white = RGBA(1,1,1), black = RGBA(0,0,0), clear = RGBA(0,0,0,0)
}
public enum SubtitleAlignment: String, Codable, CaseIterable { case left, center, right }
/// Decorative text effects (花字), drawn behind or over the subtitle text with `SubtitleStyle.effectTint`.
public enum SubtitleEffect: String, Codable, CaseIterable {
    case gradient, neon, extrude, doubleOutline, hardShadow
    case chrome, duotone, rainbow, chromatic, sticker, echo, marker
    case sheen, pulse, bounce, karaoke, floatTrail, typewriter

    public var isAnimated: Bool {
        switch self {
        case .sheen, .pulse, .bounce, .karaoke, .floatTrail, .typewriter: return true
        default: return false
        }
    }

    public var title: String {
        switch self {
        case .gradient: return L("渐变")
        case .neon: return L("霓虹发光")
        case .extrude: return L("立体")
        case .doubleOutline: return L("双层描边")
        case .hardShadow: return L("硬投影")
        case .chrome: return L("金属高光")
        case .duotone: return L("双色切分")
        case .rainbow: return L("彩虹")
        case .chromatic: return L("复古错色")
        case .sticker: return L("漫画贴纸")
        case .echo: return L("残影拖尾")
        case .marker: return L("荧光笔")
        case .sheen: return L("流光扫过")
        case .pulse: return L("霓虹呼吸")
        case .bounce: return L("弹跳入场")
        case .karaoke: return L("逐行染色")
        case .floatTrail: return L("漂浮拖尾")
        case .typewriter: return L("打字机")
        }
    }
    /// Effect colour when the style stores none.
    public var defaultColor: RGBA {
        switch self {
        case .gradient: return RGBA(1,0.62,0.1)
        case .neon: return RGBA(0.15,0.9,1)
        case .extrude: return RGBA(0.75,0.2,0.1)
        case .doubleOutline: return RGBA(1,0.85,0.1)
        case .hardShadow: return RGBA(0,0,0,0.85)
        case .chrome: return RGBA(0.94,0.48,0.04)
        case .duotone: return RGBA(0.97,0.16,0.38)
        case .rainbow: return RGBA(0.96,0.14,0.46)
        case .chromatic: return RGBA(1,0.05,0.24)
        case .sticker: return RGBA(0.45,0.19,0.9)
        case .echo: return RGBA(0.15,0.44,1)
        case .marker: return RGBA(0.19,0.94,0.59)
        case .sheen: return RGBA(1,0.58,0.06)
        case .pulse: return RGBA(0.08,0.82,1)
        case .bounce: return RGBA(0.98,0.17,0.36)
        case .karaoke: return RGBA(0.12,0.66,1)
        case .floatTrail: return RGBA(0.54,0.28,1)
        case .typewriter: return RGBA(0.08,0.77,0.68)
        }
    }
}
public struct SubtitleStyle: Codable, Equatable, Hashable {
    /// Missing in older projects; centered by default.
    public var alignment: SubtitleAlignment? = nil
    public var textAlignment: SubtitleAlignment { alignment ?? .center }
    public var font: String = "PingFangSC-Semibold"
    /// Font size in a 1080-pixel-high reference frame.
    public var size: Double = 44
    /// Optional normalized text-box width; nil preserves legacy auto-fit layout.
    public var width: Double? = nil
    public var color: RGBA = .white
    public var outline: RGBA = .black
    public var outlineWidth: Double = 2
    public var background: RGBA = .clear
    /// nil automatically protects light text without an opaque background.
    public var readability: Bool? = nil
    public var enhancesReadability: Bool {
        readability ?? ((0.2126*color.r+0.7152*color.g+0.0722*color.b)>0.6 && background.a<0.5)
    }
    /// Optional, omitted when unset so older projects keep their JSON; nil means off.
    public var bold: Bool? = nil
    public var italic: Bool? = nil
    public var effect: SubtitleEffect? = nil
    /// Effect colour; nil uses the effect's default.
    public var effectColor: RGBA? = nil
    /// Older projects show a caret while the text is being typed.
    public var showTypewriterCursor: Bool?
    public var showsTypewriterCursor: Bool { showTypewriterCursor ?? true }
    public var isBold: Bool { bold ?? false }
    public var isItalic: Bool { italic ?? false }
    public var effectTint: RGBA { effectColor ?? effect?.defaultColor ?? .white }
    /// Center anchor, normalized in the visible video; y increases upwards.
    public var x: Double = 0.5
    public var y: Double = 0.17
    public init() {}
    public static func standard(_ language: Language) -> Self {
        var s = Self()
        s.font = language == .fr ? "AvenirNextCondensed-Regular" : "ArialMT"
        s.size = language == .zh ? 60 : 70
        s.width = 0.98
        if language == .zh { s.color = .black; s.background = RGBA(1,0.87,0.05); s.outlineWidth = 0; s.y = 0.075 }
        return s
    }
}
public struct Cue: Codable, Equatable, Identifiable {
    public var id: UUID
    public var trackID: UUID?
    public var language: Language
    public var start: Int64
    public var end: Int64
    public var text: String
    public var style: SubtitleStyle?
    public init(id: UUID = UUID(), language: Language, start: Int64, end: Int64, text: String, style: SubtitleStyle? = nil, trackID: UUID? = nil) {
        self.id=id; self.trackID=trackID; self.language=language; self.start=start; self.end=end; self.text=text; self.style=style
    }

    /// Reveal whole grapheme clusters. Spaces and line breaks come with the next
    /// character. Reserve the last fifth of the cue for reading the full text.
    public func typewriterPrefix(at ms: Int64) -> Substring {
        guard ms >= start else { return text.prefix(0) }
        let steps=text.reduce(0) { $0 + ($1.isWhitespace ? 0 : 1) } - 1
        let typingTime=min(Double(end-start)*0.8,Double(steps)*350)
        let elapsed=Double(ms-start)
        guard elapsed < typingTime else { return text[...] }
        var remaining=1+Int(elapsed*Double(steps)/typingTime)
        for index in text.indices where !text[index].isWhitespace {
            remaining-=1
            if remaining == 0 { return text[...index] }
        }
        return text[...]
    }
}
public struct TextTrack: Codable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var style: SubtitleStyle
    /// nil in older projects.
    public var locked: Bool?
    public var hidden: Bool?
    public var isLocked: Bool { locked ?? false }
    public var isHidden: Bool { hidden ?? false }
    public init(name: String) {
        id=UUID(); self.name=name; style=SubtitleStyle(); style.font="ArialMT"; style.y=0.8
    }
}
public struct Project: Codable, Equatable {
    public var backgroundMusic: [BackgroundMusic]?
    public var playbackRate: Double?
    public var speed: Double { playbackRate ?? 1 }
    public var exportDuration: Int64 { Int64((Double(duration)/speed).rounded()) }
    public var muteVideoAudio: Bool?
    public var lockVideoTrack: Bool?
    public var hideVideoTrack: Bool?
    public var isVideoLocked: Bool { lockVideoTrack ?? false }
    public var isVideoHidden: Bool { hideVideoTrack ?? false }
    public var videoClips: [VideoClip]?
    public var videoLayers: [VideoLayer]?
    /// nil keeps the first video's frame size (legacy projects).
    public var canvasAspect: CanvasAspect?
    /// Width / height for `CanvasAspect.fitVideos`.
    public var canvasRatio: Double?
    /// MP4 cover art; nil in older projects exports without cover art.
    public var cover: VideoCover?
    /// Timeline split points (ms, strictly increasing inside 0..<duration) for batch split export; nil in older projects.
    public var splitMarks: [Int64]?
    public var textTracks: [TextTrack]?
    public var tracks: [TextTrack] { textTracks ?? [] }
    public var version = 1
    public var videoPath = ""
    public var duration: Int64 = 0
    public var cues: [Cue] = []
    public var frenchStyle = SubtitleStyle.standard(.fr)
    public var chineseStyle = SubtitleStyle.standard(.zh)
    public var englishStyle: SubtitleStyle?
    public var showEnglish: Bool?
    public var generationLanguages: GenerationLanguages?
    /// Languages whose subtitle file the user deleted; their rows stay hidden until cues of that
    /// language exist again (for example after generating). nil in older projects.
    public var removedSubtitleLanguages: [Language]?
    public var subtitleLanguages: [Language] {
        let pair=generationLanguages ?? GenerationLanguages()
        var result=(pair.source == pair.target ? [pair.source] : [pair.source,pair.target]).filter { !(removedSubtitleLanguages ?? []).contains($0) }
        for language in Language.allCases where cues.contains(where: { $0.trackID == nil && $0.language == language }) && !result.contains(language) { result.append(language) }
        return result
    }
    /// Deletes one language's subtitle file: all of its cues (not text-track cues) and its timeline row.
    /// Styles are kept, so generating that language again restores the previous look.
    public func removingSubtitleLanguage(_ language: Language) -> Project {
        var next=self
        next.cues.removeAll { $0.trackID == nil && $0.language == language }
        var removed=removedSubtitleLanguages ?? []
        if !removed.contains(language) { removed.append(language) }
        next.removedSubtitleLanguages=removed
        return next
    }
    /// Shows these languages' rows again, e.g. when subtitles are generated for them.
    public mutating func restoreSubtitleLanguages(_ languages: [Language]) {
        let remaining=(removedSubtitleLanguages ?? []).filter { !languages.contains($0) }
        removedSubtitleLanguages=remaining.isEmpty ? nil : remaining
    }
    /// Subtitle languages whose timeline row is locked against edits. nil in older projects.
    public var lockedSubtitleLanguages: [Language]?
    public func isLocked(_ language: Language) -> Bool { (lockedSubtitleLanguages ?? []).contains(language) }
    public func isLocked(_ cue: Cue) -> Bool { cue.trackID.map { id in tracks.first { $0.id == id }?.isLocked ?? false } ?? isLocked(cue.language) }
    public mutating func setLocked(_ locked: Bool, for language: Language) {
        var languages=(lockedSubtitleLanguages ?? []).filter { $0 != language }
        if locked { languages.append(language) }
        lockedSubtitleLanguages=languages.isEmpty ? nil : languages
    }
    /// Whether a locked subtitle language or text track has different cues or style in `next`.
    /// Video edits remap every cue, so they are checked by the caller separately.
    public func lockedRowChanged(in next: Project) -> Bool {
        for language in Language.allCases where isLocked(language) {
            let row: (Project)->[Cue] = { p in p.cues.filter { $0.trackID == nil && $0.language == language } }
            let style: (Project)->SubtitleStyle = { p in language == .fr ? p.frenchStyle : language == .zh ? p.chineseStyle : p.englishStyle ?? .standard(.en) }
            if row(self) != row(next) || style(self) != style(next) || removedSubtitleLanguages != next.removedSubtitleLanguages && next.removedSubtitleLanguages?.contains(language) == true { return true }
        }
        for track in tracks where track.isLocked {
            guard var candidate=next.tracks.first(where:{ $0.id == track.id }) else { return true }
            candidate.locked=track.locked; candidate.hidden=track.hidden
            if candidate != track || cues.filter({ $0.trackID == track.id }) != next.cues.filter({ $0.trackID == track.id }) { return true }
        }
        return false
    }
    public var showFrench = true
    public var showChinese = true
    public init() {}
    public func style(for cue: Cue) -> SubtitleStyle { cue.style ?? tracks.first(where:{$0.id == cue.trackID})?.style ?? (cue.language == .fr ? frenchStyle : (cue.language == .en ? englishStyle ?? .standard(.en) : chineseStyle)) }
    public mutating func applyStyle(_ style: SubtitleStyle, to language: Language) {
        if language == .fr { frenchStyle=style } else if language == .en { englishStyle=style } else { chineseStyle=style }
        for index in cues.indices where cues[index].trackID == nil && cues[index].language == language { cues[index].style=nil }
    }
    public mutating func applyStyle(_ style: SubtitleStyle, for cue: Cue) {
        guard let id=cue.trackID else { applyStyle(style,to:cue.language); return }
        guard let index=textTracks?.firstIndex(where:{$0.id == id}) else { return }
        textTracks?[index].style=style
        for i in cues.indices where cues[i].trackID == id { cues[i].style=nil }
    }
    public func sameTrack(_ a: Cue,_ b: Cue) -> Bool {
        a.trackID == b.trackID && (a.trackID != nil || a.language == b.language)
    }
    public func visible(_ cue: Cue) -> Bool { cue.trackID.map { id in !(tracks.first { $0.id == id }?.isHidden ?? false) } ?? visible(cue.language) }
    public func visible(_ language: Language) -> Bool { language == .fr ? showFrench : (language == .en ? showEnglish ?? true : showChinese) }
    public mutating func setVisible(_ visible: Bool, for language: Language) {
        switch language { case .fr: showFrench=visible; case .zh: showChinese=visible; case .en: showEnglish=visible }
    }
    public var displayedCues: [Cue] {
        cues.filter { visible($0) }.sorted { $0.start == $1.start ? $0.language.rawValue < $1.language.rawValue : $0.start < $1.start }
    }
    public func active(at ms: Int64) -> [Cue] {
        let hasHiddenTracks = tracks.contains(where: \.isHidden)
        let hiddenTrackIDs: Set<UUID> = hasHiddenTracks ? Set(tracks.compactMap { $0.isHidden ? $0.id : nil }) : []
        var result: [Cue] = []
        for cue in cues where cue.start <= ms && ms < cue.end {
            if let trackID = cue.trackID {
                if hasHiddenTracks && hiddenTrackIDs.contains(trackID) { continue }
            } else if !visible(cue.language) {
                continue
            }
            result.append(cue)
        }
        if result.count > 1 {
            result.sort { $0.start == $1.start ? $0.language.rawValue < $1.language.rawValue : $0.start < $1.start }
        }
        return result
    }
    public func allowedRange(for cue: Cue) -> ClosedRange<Int64> {
        let others = cues.filter { sameTrack($0,cue) && $0.id != cue.id }
        let lower = others.filter { $0.start < cue.start }.map(\.end).max() ?? 0
        let upper = others.filter { $0.start >= cue.start }.map(\.start).min() ?? duration
        return min(lower, upper)...upper
    }
    public func newCue(language: Language, at time: Int64, trackID: UUID? = nil) throws -> Cue {
        let start = max(0, time)
        guard start < duration else { throw SubtitleError.invalid(L("播放位置已在视频末尾")) }
        if let id=trackID, !tracks.contains(where:{$0.id == id}) { throw SubtitleError.invalid(L("文字轨道不存在")) }
        let track = cues.filter { $0.trackID == trackID && (trackID != nil || $0.language == language) }
        guard !track.contains(where: { $0.start <= start && start < $0.end }) else { throw SubtitleError.invalid(L("当前位置已有字幕，请移动播放头或调整字幕时间")) }
        let next = track.filter { $0.start >= start }.map(\.start).min() ?? duration
        let end = min(start + 2000, next, duration)
        guard end > start else { throw SubtitleError.invalid(L("当前位置没有可用时间区间")) }
        return Cue(language: language, start: start, end: end, text: trackID != nil ? "添加说明文字" : (language == .zh ? "新的中文字幕" : (language == .en ? "New subtitle" : "Nouveau sous-titre")), trackID:trackID)
    }
    /// Adds a text at `time` on `trackID`. When that track already shows a text then (or there is no
    /// track), a new text track is created so several texts can be on screen at once; it copies the
    /// track's look and sits at a height not used by texts visible at that moment.
    public func addingText(at time: Int64,trackID: UUID?) throws -> (project: Project,cue: Cue) {
        if let id=trackID,tracks.contains(where:{ $0.id == id }),let cue=try? newCue(language:.zh,at:time,trackID:id) {
            var next=self; next.cues.append(cue); return (next,cue)
        }
        guard time>=0,time<duration else { throw SubtitleError.invalid(L("播放位置已在视频末尾")) }
        var track=TextTrack(name:L("文字 {0}",[String(tracks.count+1)]))
        if let base=tracks.first(where:{ $0.id == trackID }) { track.style=base.style }
        let used=cues.filter { $0.trackID != nil && $0.start<=time && time<$0.end }.map { style(for:$0).y }
        let heights=[0.8,0.65,0.5,0.35,0.2,0.9,0.1]
        track.style.y=heights.first { y in used.allSatisfy { abs($0-y)>=0.1 } } ?? track.style.y
        var next=self
        next.textTracks=tracks+[track]
        let cue=try next.newCue(language:.zh,at:time,trackID:track.id)
        next.cues.append(cue)
        return (next,cue)
    }
    public func validate() throws {
        guard speed.isFinite,(0.25...2).contains(speed) else { throw SubtitleError.invalid(L("播放速度必须在 0.25 到 2 倍之间")) }
        try validateMusic()
        guard isCanvasRatioValid else { throw SubtitleError.invalid(L("分屏画面位置无效")) }
        try validateClips()
        try validateLayers()
        try validateSplitMarks()
        guard version == 1 else { throw SubtitleError.invalid(L("不支持的工程版本：{0}", [String(describing: version)])) }
        guard duration >= 0 else { throw SubtitleError.invalid(L("工程时间或字幕 ID 无效")) }
        let trackList = tracks
        var trackStyles: [UUID: SubtitleStyle] = Dictionary(minimumCapacity: trackList.count)
        for track in trackList {
            if trackStyles.updateValue(track.style, forKey: track.id) != nil {
                throw SubtitleError.invalid(L("文字轨道 ID 无效"))
            }
        }
        var seenCueIDs: Set<UUID> = Set(minimumCapacity: cues.count)
        var languageGroups: [Language: [Cue]] = [:]
        var trackGroups: [UUID: [Cue]] = [:]
        for cue in cues {
            guard seenCueIDs.insert(cue.id).inserted else { throw SubtitleError.invalid(L("工程时间或字幕 ID 无效")) }
            if let trackID = cue.trackID {
                guard trackStyles[trackID] != nil else { throw SubtitleError.invalid(L("文字轨道 ID 无效")) }
                trackGroups[trackID, default: []].append(cue)
            } else {
                languageGroups[cue.language, default: []].append(cue)
            }
        }
        func validateGroup(_ group: [Cue], defaultStyle: SubtitleStyle) throws {
            var last: Int64 = 0
            let ordered = group.count > 1 ? group.sorted(by: { $0.start < $1.start }) : group
            for cue in ordered {
                guard cue.start >= last, cue.end > cue.start, cue.end <= duration, !cue.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw SubtitleError.invalid(L("字幕时间重叠、越界或内容为空"))
                }
                let s = cue.style ?? defaultStyle
                guard s.size.isFinite, (8...200).contains(s.size), s.x.isFinite, s.y.isFinite, (0...1).contains(s.x), (0...1).contains(s.y), s.outlineWidth.isFinite, (0...10).contains(s.outlineWidth) else { throw SubtitleError.invalid(L("字幕样式数值无效")) }
                if let c = s.effectColor, ![c.r, c.g, c.b, c.a].allSatisfy({ $0.isFinite && (0...1).contains($0) }) { throw SubtitleError.invalid(L("字幕样式数值无效")) }
                if let width=s.width, !width.isFinite || !(0.1...1).contains(width) { throw SubtitleError.invalid(L("字幕宽度须在 10% 到 100% 之间")) }
                last = cue.end
            }
        }
        for (language, group) in languageGroups {
            let defaultStyle = language == .fr ? frenchStyle : (language == .en ? englishStyle ?? .standard(.en) : chineseStyle)
            try validateGroup(group, defaultStyle: defaultStyle)
        }
        for (trackID, group) in trackGroups {
            try validateGroup(group, defaultStyle: trackStyles[trackID]!)
        }
    }
    public static func read(_ url: URL) throws -> Self {
        let p = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url)); try p.validate(); return p
    }
    public func write(_ url: URL) throws {
        try validate()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}
public enum SubtitleError: LocalizedError {
    case invalid(String)
    public var errorDescription: String? { switch self { case .invalid(let text): return text } }
}
public enum SRT {
    public static func timestamp(_ ms: Int64) -> String {
        String(format: "%02lld:%02lld:%02lld,%03lld", ms/3600000, ms/60000%60, ms/1000%60, ms%1000)
    }
    public static func time(_ value: String) throws -> Int64 {
        let p = value.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ".", with: ",").split(whereSeparator: { $0 == ":" || $0 == "," })
        guard p.count == 4, let h=Int64(p[0]), let m=Int64(p[1]), let s=Int64(p[2]), let ms=Int64(p[3]), h >= 0, (0..<60).contains(m), (0..<60).contains(s), (0..<1000).contains(ms), h < 100000 else { throw SubtitleError.invalid(L("无效时间：{0}", [String(describing: value)])) }
        return h*3600000+m*60000+s*1000+ms
    }
    public static func parse(_ source: String, language: Language) throws -> [Cue] {
        let source = source.replacingOccurrences(of: "\u{FEFF}", with: "").replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var cues: [Cue] = []; var lines: [String] = []
        func flush() throws {
            guard !lines.isEmpty else { return }
            guard lines.count >= 3, Int(lines[0].trimmingCharacters(in: .whitespaces)) != nil else { throw SubtitleError.invalid(L("SRT 条目格式错误")) }
            let times = lines[1].components(separatedBy: "-->")
            guard times.count == 2 else { throw SubtitleError.invalid(L("SRT 时间格式错误")) }
            let start = try time(times[0]), end = try time(times[1])
            let text = lines.dropFirst(2).joined(separator: language == .zh ? "，" : "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard end > start, start >= (cues.last?.end ?? 0), !text.isEmpty else { throw SubtitleError.invalid(L("SRT 包含重叠、空文本或无效时段")) }
            cues.append(Cue(language: language, start: start, end: end, text: text)); lines=[]
        }
        for line in source.components(separatedBy: "\n") { if line.trimmingCharacters(in: .whitespaces).isEmpty { try flush() } else { lines.append(line) } }
        try flush(); return cues
    }
    public static func encode(_ cues: [Cue]) -> String {
        cues.sorted { $0.start < $1.start }.enumerated().map { i,c in
            "\(i+1)\n\(timestamp(c.start)) --> \(timestamp(c.end))\n\(c.text)\n"
        }.joined(separator: "\n") + (cues.isEmpty ? "" : "\n")
    }
}
public struct Translation: Codable { public let id: UUID; public let text: String
    public init(id: UUID, text: String) { self.id=id; self.text=text }
}
public struct TranslationBatch: Codable { public let translations: [Translation] }
public enum Translator {
    /// Punctuation and numeric cues can legitimately have no Han characters.
    /// Only accept equivalent nonverbal content; never exempt French words.
    private static func nonverbalForm(_ text: String) -> String? {
        let normalized = text.precomposedStringWithCompatibilityMapping
        guard !normalized.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) }) else { return nil }
        let compact = normalized.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }
        // NFKC expands … into three dots; Chinese …… conventionally uses two.
        // Normalize ellipsis-only cues without relaxing checks for words or numbers.
        if compact.count >= 3,compact.allSatisfy({ $0 == "." }) { return "..." }
        return compact.isEmpty ? nil : String(String.UnicodeScalarView(compact))
    }
    public static func merge(_ translations: [Translation], source: [Cue], target: Language = .zh) throws -> [Cue] {
        guard translations.count == source.count, Set(translations.map(\.id)) == Set(source.map(\.id)), Set(translations.map(\.id)).count == translations.count else { throw SubtitleError.invalid(L("翻译返回缺失或重复的字幕 ID")) }
        let map = Dictionary(uniqueKeysWithValues: translations.map { ($0.id, $0.text) })
        return try source.map { cue in
            let text = map[cue.id]!.components(separatedBy: .newlines).filter { !$0.isEmpty }.joined(separator: target == .zh ? "，" : " ").trimmingCharacters(in: .whitespacesAndNewlines)
            let containsChinese = text.unicodeScalars.contains { (0x3400...0x9FFF).contains($0.value) }
            let equivalentNonverbal = nonverbalForm(cue.text).map { $0 == nonverbalForm(text) } ?? false
            guard !text.isEmpty, target != .zh || containsChinese || equivalentNonverbal else {
                throw SubtitleError.invalid(L("字幕 {0} 的翻译为空或未包含中文，请重试该批次", [String(describing: SRT.timestamp(cue.start))]))
            }
            return Cue(language: target, start: cue.start, end: cue.end, text: text)
        }
    }
    /// Fallback when strict validation fails: keep every non-empty translation (names may stay untranslated)
    /// and skip items whose translation is empty or missing, so one bad cue cannot stop the job.
    public static func mergeSkippingEmpty(_ translations: [Translation], source: [Cue], target: Language = .zh) -> (cues: [Cue], skipped: Int) {
        var map: [UUID: String] = [:]
        for item in translations where map[item.id] == nil { map[item.id] = item.text }
        let cues = source.compactMap { cue -> Cue? in
            guard let raw = map[cue.id] else { return nil }
            let text = raw.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: target == .zh ? "，" : " ")
            return text.isEmpty ? nil : Cue(language: target, start: cue.start, end: cue.end, text: text)
        }
        return (cues, source.count - cues.count)
    }
}

extension Project {
    /// Subtitle files written beside an exported video: one per language row with cues (text tracks are
    /// on-screen titles, not subtitles), in export time (playback speed applied), clipped to the video.
    public func subtitleFiles() -> [(language: Language, cues: [Cue])] {
        subtitleLanguages.compactMap { language in
            let cues=cues.filter { $0.trackID == nil && $0.language == language && $0.start < duration }.sorted { $0.start < $1.start }.map { cue -> Cue in
                var result=cue
                result.start=Int64((Double(cue.start)/speed).rounded())
                result.end=max(result.start+1,Int64((Double(min(cue.end,duration))/speed).rounded()))
                return result
            }
            return cues.isEmpty ? nil : (language,cues)
        }
    }
}
