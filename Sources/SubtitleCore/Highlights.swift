import Foundation

/// A stretch of a main-track clip that shows what was searched for, scored for how well it shows it.
public struct HighlightCandidate: Equatable {
    public var clipID: UUID
    /// Offset from the clip's start on the timeline, and length (timeline ms).
    public var offset: Int64
    public var length: Int64
    /// Overall score 0…1: how clearly the thing is recognised times picture quality.
    public var score: Double
    /// Share of the window's frames where it is recognised.
    public var coverage: Double
    /// Mean sharpness / aesthetics / framing in the window (0…1; 0.5 when unknown).
    public var sharpness: Double
    public var aesthetics: Double
    public var framing: Double
    /// Source time of the best frame, used for the landmark check.
    public var bestFrame: Int64
    public var detail: String
}

public enum FootageHighlights {
    /// Frames where the thing is recognised must make up this share of a window.
    public static let minimumCoverage = 0.6

    /// 1 when the salient subject sits fully inside the frame with a margin and is neither tiny nor filling
    /// everything; lower when it touches an edge (likely cut off). 0.5 when unknown.
    public static func framing(_ s: FootageSample) -> Double {
        guard let r = s.subject, r.count == 4 else { return 0.5 }
        let x = Double(r[0]), y = Double(r[1]), w = Double(r[2]), h = Double(r[3])
        let margin = 0.02
        let inside = x >= margin && y >= margin && x + w <= 1 - margin && y + h <= 1 - margin
        let area = w * h
        let size = area < 0.04 ? area / 0.04 : area > 0.85 ? max(0, (1 - area) / 0.15) : 1
        return (inside ? 1 : 0.3) * size
    }
    /// Picture quality 0…1: mostly focus, then aesthetics, then framing.
    public static func quality(_ s: FootageSample) -> (sharp: Double, aesthetic: Double, framing: Double, total: Double) {
        let sharp = Double(s.sharpness ?? 0.5), aesthetic = Double(s.aesthetics ?? 0.5), frame = framing(s)
        return (sharp, aesthetic, frame, 0.5 * sharp + 0.25 * aesthetic + 0.25 * frame)
    }

    /// For each main-track clip, up to `perClip` non-overlapping windows of `length` timeline ms where the
    /// query is recognised in most frames, best first. `requireComplete` drops windows whose subject is
    /// usually cut off by the frame edge or that are mostly blurred.
    public static func candidates(_ query: FootageQuery, project: Project, indexes: [String: FootageIndex],
                                  length: Int64 = 3000, perClip: Int = 3, requireComplete: Bool = true) -> [UUID: [HighlightCandidate]] {
        var result: [UUID: [HighlightCandidate]] = [:]
        for p in project.placements {
            guard let index = indexes[p.clip.path] else { continue }
            let clip = p.clip, window = min(length, clip.duration)
            guard window > 0 else { continue }
            let half = index.interval / 2
            // Precompute per-sample quality and recognition score once for samples overlapping the clip.
            struct ScoredSample {
                let time: Int64
                let sharp: Double
                let aesthetic: Double
                let framing: Double
                let recognition: Double?
                let frameScore: Double
                let detail: String
            }
            var scored: [ScoredSample] = []
            scored.reserveCapacity(index.samples.count)
            for s in index.samples where s.time + half > clip.sourceStart && s.time - half < clip.sourceEnd {
                let q = quality(s)
                if let (score, detail) = FootageSearch.visualScore(query, s) {
                    scored.append(ScoredSample(time: s.time, sharp: q.sharp, aesthetic: q.aesthetic, framing: q.framing,
                                               recognition: score, frameScore: score * (0.4 + 0.6 * q.total), detail: detail))
                } else {
                    scored.append(ScoredSample(time: s.time, sharp: q.sharp, aesthetic: q.aesthetic, framing: q.framing,
                                               recognition: nil, frameScore: 0, detail: ""))
                }
            }
            guard !scored.isEmpty else { continue }
            var found: [HighlightCandidate] = []
            let step: Int64 = max(250, min(1000, index.interval / 2))
            var offsets = Array(stride(from: Int64(0), through: clip.duration - window, by: Int(step)))
            if offsets.last != clip.duration - window { offsets.append(clip.duration - window) }
            var lo = 0, hi = 0
            for offset in offsets {
                let a = clip.sourceTime(atOffset: offset), b = clip.sourceTime(atOffset: offset + window)
                while lo < scored.count && scored[lo].time + half <= a { lo += 1 }
                if hi < lo { hi = lo }
                while hi < scored.count && scored[hi].time - half < b { hi += 1 }
                let count = hi - lo
                guard count > 0 else { continue }
                var matched = 0, recognition = 0.0, sharp = 0.0, aesthetic = 0.0, frame = 0.0
                var bestScore = -1.0, bestTime: Int64 = 0, bestDetail = ""
                for idx in lo..<hi {
                    let s = scored[idx]
                    sharp += s.sharp; aesthetic += s.aesthetic; frame += s.framing
                    if let rec = s.recognition {
                        matched += 1; recognition += rec
                        if s.frameScore > bestScore { bestScore = s.frameScore; bestTime = s.time; bestDetail = s.detail }
                    }
                }
                let n = Double(count), coverage = Double(matched) / n
                guard coverage >= minimumCoverage, bestScore >= 0 else { continue }
                sharp /= n; aesthetic /= n; frame /= n
                if requireComplete && (frame < 0.5 || sharp < 0.3) { continue }
                let total = (recognition / Double(matched)) * coverage * (0.4 + 0.6 * (0.5 * sharp + 0.25 * aesthetic + 0.25 * frame))
                found.append(HighlightCandidate(clipID: clip.id, offset: offset, length: window, score: total, coverage: coverage,
                                                sharpness: sharp, aesthetics: aesthetic, framing: frame, bestFrame: bestTime, detail: bestDetail))
            }
            var chosen: [HighlightCandidate] = []
            for c in found.sorted(by: { $0.score != $1.score ? $0.score > $1.score : $0.offset < $1.offset }) where chosen.count < perClip {
                if chosen.allSatisfy({ c.offset + c.length <= $0.offset || $0.offset + $0.length <= c.offset }) { chosen.append(c) }
            }
            if !chosen.isEmpty { result[clip.id] = chosen }
        }
        return result
    }
}

extension Project {
    /// Keeps one window per picked clip on the main track, in timeline order and back to back from 0;
    /// clips without a pick are removed. With `beats` (timeline ms) each piece ends on the beat nearest to
    /// `length` after its start, so every cut lands on a beat; the window grows or shrinks around the pick to fit.
    /// Extra video tracks and music are not changed; subtitles follow their pictures.
    public func highlightReel(_ picks: [HighlightCandidate], beats: [Int64]? = nil, length: Int64) throws -> (project: Project, aligned: Int) {
        guard !isVideoLocked else { throw SubtitleError.invalid(L("视频轨道已锁定，请先解锁")) }
        guard length >= 500 else { throw SubtitleError.invalid(L("参数无效：{0}", ["length"])) }
        let byClip = Dictionary(picks.map { ($0.clipID, $0) }, uniquingKeysWith: { a, b in a.score >= b.score ? a : b })
        let beats = (beats ?? []).sorted()
        var clips: [VideoClip] = [], cursor: Int64 = 0, aligned = 0
        for p in placements {
            guard let pick = byClip[p.clip.id] else { continue }
            let original = p.clip
            var target = length, onBeat = false
            if let b = beats.filter({ $0 > cursor + length / 2 && $0 < cursor + length * 2 }).min(by: { abs($0 - cursor - length) < abs($1 - cursor - length) }) {
                target = b - cursor; onBeat = true
            }
            let available = original.extended
            let piece = min(target, available.duration)
            // Keep the pick's middle in the middle of the piece, inside what the source can give.
            let pickStart = available.timelineOffset(ofSource: original.sourceTime(atOffset: pick.offset))
            let middle = pickStart + min(pick.length, original.duration) / 2
            // Stay inside the clip's own range when the piece fits there; otherwise use the rest of the file.
            let ownStart = available.timelineOffset(ofSource: original.sourceStart), ownEnd = available.timelineOffset(ofSource: original.sourceEnd)
            let (low, high) = piece <= ownEnd - ownStart ? (ownStart, ownEnd - piece) : (0, available.duration - piece)
            let start = max(low, min(high, middle - piece / 2))
            var clip = original
            clip.sourceStart = available.sourceTime(atOffset: start)
            clip.sourceEnd = max(clip.sourceStart + 1, available.sourceTime(atOffset: start + piece))
            clip.transition = 0; clip.timelineGap = nil
            clip.clampFades()
            cursor += clip.duration
            if onBeat && abs(clip.duration - target) <= 3 { aligned += 1 }
            clips.append(clip)
        }
        guard !clips.isEmpty else { throw SubtitleError.invalid(L("没有找到符合条件的画面")) }
        return (try replacingClips(clips), aligned)
    }
}

extension VideoClip {
    /// The same clip using its whole source file (same speed, ramp keyframes stay on their pictures).
    var extended: VideoClip { var c = self; c.sourceStart = 0; c.sourceEnd = sourceDuration; return c }
}
