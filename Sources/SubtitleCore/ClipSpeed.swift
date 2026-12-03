import Foundation

/// One keyframe of a speed ramp: `time` is milliseconds in the source file, so the ramp stays on the
/// same picture when the clip is trimmed or split. Speeds between keyframes are interpolated linearly
/// and hold their value before the first and after the last keyframe.
public struct SpeedPoint: Codable, Hashable {
    public var time: Int64
    public var speed: Double
    public init(time: Int64, speed: Double) { self.time=time; self.speed=speed }
}

/// A stretch of the source played at one speed; ramps are rendered as many short segments.
public struct SpeedSegment: Equatable {
    public let sourceStart: Int64
    public let sourceEnd: Int64
    public let speed: Double
    /// Length on the timeline, at least 1 ms.
    public let duration: Int64
}

/// Shapes for one-click ramps. Keyframes are placed across the clip's current source range.
public enum SpeedRampPreset: String, CaseIterable, Codable {
    case montage, hero, bulletTime, jumpCut, flashIn, flashOut
    public var title: String {
        switch self {
        case .montage: return L("蒙太奇")
        case .hero: return L("英雄时刻")
        case .bulletTime: return L("子弹时间")
        case .jumpCut: return L("跳接")
        case .flashIn: return L("闪进")
        case .flashOut: return L("闪出")
        }
    }
    /// (position 0…1 in the source range, speed).
    public var shape: [(Double, Double)] {
        switch self {
        case .montage: return [(0,2),(0.3,2),(0.42,0.5),(0.58,0.5),(0.7,2),(1,2)]
        case .hero: return [(0,1.5),(0.35,1.5),(0.45,0.25),(0.65,0.25),(0.75,1.5),(1,1.5)]
        case .bulletTime: return [(0,1),(0.3,1),(0.4,0.2),(0.8,0.2),(0.9,1),(1,1)]
        case .jumpCut: return [(0,1),(0.3,1),(0.32,4),(0.68,4),(0.7,1),(1,1)]
        case .flashIn: return [(0,5),(0.3,1),(1,1)]
        case .flashOut: return [(0,1),(0.7,1),(1,5)]
        }
    }
    public func points(sourceStart: Int64, sourceEnd: Int64, scale: Double = 1) -> [SpeedPoint] {
        let length=Double(sourceEnd-sourceStart)
        return shape.map { SpeedPoint(time:sourceStart+Int64(($0.0*length).rounded()),speed:min(VideoClip.speedRange.upperBound,max(VideoClip.speedRange.lowerBound,$0.1*scale))) }
    }
}

/// Thread-safe bounded cache for discretized speed-ramp segments and cumulative timeline offsets.
private final class SpeedCurveCache {
    struct Key: Hashable {
        let sourceDuration: Int64
        let sourceStart: Int64
        let sourceEnd: Int64
        let ramp: [SpeedPoint]
    }
    struct Entry {
        let segments: [SpeedSegment]
        let timelineStarts: [Int64]
        let totalDuration: Int64
    }
    static let shared = SpeedCurveCache()
    private let lock = NSLock()
    private var entries: [Key: Entry] = [:]

    func entry(for clip: VideoClip, ramp: [SpeedPoint]) -> Entry {
        let key = Key(sourceDuration: clip.sourceDuration, sourceStart: clip.sourceStart, sourceEnd: clip.sourceEnd, ramp: ramp)
        lock.lock()
        if let hit = entries[key] { lock.unlock(); return hit }
        lock.unlock()
        let computed = Self.build(clip: clip, ramp: ramp)
        lock.lock()
        if entries.count >= 256 { entries.removeAll(keepingCapacity: true) }
        entries[key] = computed
        lock.unlock()
        return computed
    }

    private static func build(clip: VideoClip, ramp: [SpeedPoint]) -> Entry {
        let sourceStart = clip.sourceStart, sourceEnd = clip.sourceEnd
        guard sourceEnd > sourceStart else { return Entry(segments: [], timelineStarts: [], totalDuration: 0) }
        let step = VideoClip.rampStep(max(clip.sourceDuration, sourceEnd))
        func next(_ t: Int64) -> Int64 { min(sourceEnd, (t / step + 1) * step) }
        let first = ramp[0], last = ramp[ramp.count - 1]
        var rampIndex = 1
        func speedAt(_ t: Int64) -> Double {
            if t <= first.time { return first.speed }
            if t >= last.time { return last.speed }
            while rampIndex < ramp.count - 1 && ramp[rampIndex].time <= t { rampIndex += 1 }
            let a = ramp[rampIndex - 1], b = ramp[rampIndex]
            guard b.time > a.time else { return b.speed }
            return a.speed + (b.speed - a.speed) * Double(t - a.time) / Double(b.time - a.time)
        }
        var segments: [SpeedSegment] = []
        var timelineStarts: [Int64] = []
        var total: Int64 = 0
        var a = sourceStart
        while a < sourceEnd {
            var b = next(a)
            let s = (speedAt((a + b) / 2) * 1000).rounded() / 1000
            while b < sourceEnd, (speedAt((b + next(b)) / 2) * 1000).rounded() / 1000 == s { b = next(b) }
            let dur = max(1, Int64((Double(b - a) / s).rounded()))
            segments.append(SpeedSegment(sourceStart: a, sourceEnd: b, speed: s, duration: dur))
            timelineStarts.append(total)
            total += dur
            a = b
        }
        return Entry(segments: segments, timelineStarts: timelineStarts, totalDuration: total)
    }
}

extension VideoClip {
    public static let speedRange: ClosedRange<Double> = 0.1...10
    /// Source milliseconds per ramp segment: 40 ms for short files, up to 200 ms for long ones.
    static func rampStep(_ length: Int64) -> Int64 { max(40,min(200,(length+399)/400)) }

    public var sourceLength: Int64 { sourceEnd-sourceStart }
    public var hasSpeedChange: Bool { speedRamp != nil || (speed ?? 1) != 1 }
    public var playbackSpeed: Double { speed ?? 1 }

    var cachedDuration: Int64 {
        guard sourceEnd > sourceStart else { return 0 }
        if let ramp = speedRamp, !ramp.isEmpty {
            return SpeedCurveCache.shared.entry(for: self, ramp: ramp).totalDuration
        }
        if let speed, speed != 1 {
            return max(1, Int64((Double(sourceEnd - sourceStart) / speed).rounded()))
        }
        return sourceEnd - sourceStart
    }

    public func speed(atSource t: Int64) -> Double {
        guard let ramp=speedRamp,let first=ramp.first,let last=ramp.last else { return playbackSpeed }
        if t<=first.time { return first.speed }
        if t>=last.time { return last.speed }
        let j=ramp.firstIndex { $0.time>t }!, a=ramp[j-1], b=ramp[j]
        guard b.time>a.time else { return b.speed }
        return a.speed+(b.speed-a.speed)*Double(t-a.time)/Double(b.time-a.time)
    }

    /// The source range as constant-speed pieces; one piece without a ramp.
    public var speedSegments: [SpeedSegment] {
        guard sourceEnd>sourceStart else { return [] }
        if let ramp=speedRamp,!ramp.isEmpty {
            return SpeedCurveCache.shared.entry(for:self,ramp:ramp).segments
        }
        let s=playbackSpeed
        return [SpeedSegment(sourceStart:sourceStart,sourceEnd:sourceEnd,speed:s,duration:max(1,Int64((Double(sourceEnd-sourceStart)/s).rounded())))]
    }

    /// Source time shown `offset` ms after the clip starts on the timeline.
    public func sourceTime(atOffset offset: Int64) -> Int64 {
        guard hasSpeedChange else { return sourceStart+offset }
        guard sourceEnd>sourceStart else { return sourceEnd }
        guard let ramp=speedRamp,!ramp.isEmpty else {
            let dur=max(1,Int64((Double(sourceEnd-sourceStart)/playbackSpeed).rounded()))
            if offset >= dur { return sourceEnd }
            let inside=Double(max(0,offset))*Double(sourceEnd-sourceStart)/Double(dur)
            return min(sourceEnd,sourceStart+Int64(inside.rounded()))
        }
        let entry=SpeedCurveCache.shared.entry(for:self,ramp:ramp)
        let segments=entry.segments, starts=entry.timelineStarts
        guard !segments.isEmpty, offset < entry.totalDuration else { return sourceEnd }
        // Binary search for the last segment whose timeline start <= max(0, offset).
        let clamped=max(0,offset)
        var lo=0, hi=segments.count-1
        while lo<hi {
            let mid=(lo+hi+1)/2
            if starts[mid] <= clamped { lo=mid } else { hi=mid-1 }
        }
        let s=segments[lo], elapsed=starts[lo]
        let inside=Double(max(0,offset-elapsed))*Double(s.sourceEnd-s.sourceStart)/Double(s.duration)
        return min(s.sourceEnd,s.sourceStart+Int64(inside.rounded()))
    }
    /// Timeline offset (from the clip start) where source time `t` is shown.
    public func timelineOffset(ofSource t: Int64) -> Int64 {
        guard hasSpeedChange else { return t-sourceStart }
        if t<=sourceStart { return 0 }
        guard sourceEnd>sourceStart else { return 0 }
        guard let ramp=speedRamp,!ramp.isEmpty else {
            let dur=max(1,Int64((Double(sourceEnd-sourceStart)/playbackSpeed).rounded()))
            if t>=sourceEnd { return dur }
            return Int64((Double(t-sourceStart)*Double(dur)/Double(sourceEnd-sourceStart)).rounded())
        }
        let entry=SpeedCurveCache.shared.entry(for:self,ramp:ramp)
        let segments=entry.segments, starts=entry.timelineStarts
        guard !segments.isEmpty else { return 0 }
        if t >= sourceEnd { return entry.totalDuration }
        // Binary search for the first segment with sourceEnd > t.
        var lo=0, hi=segments.count-1
        while lo<hi {
            let mid=(lo+hi)/2
            if segments[mid].sourceEnd > t { hi=mid } else { lo=mid+1 }
        }
        let s=segments[lo]
        return starts[lo]+Int64((Double(t-s.sourceStart)*Double(s.duration)/Double(s.sourceEnd-s.sourceStart)).rounded())
    }

    public var isSpeedValid: Bool {
        if let speed,!(speed.isFinite && Self.speedRange.contains(speed)) { return false }
        guard let ramp=speedRamp else { return true }
        return speed == nil && ramp.count>=2 && ramp.count<=64
            && ramp.allSatisfy { $0.speed.isFinite && Self.speedRange.contains($0.speed) && $0.time>=0 && $0.time<=sourceDuration }
            && zip(ramp,ramp.dropFirst()).allSatisfy { $0.time<$1.time }
    }

    /// Moves the clip's left edge by `delta` timeline ms (positive trims, negative extends), keeping speed.
    /// Returns the clip and the timeline change actually applied.
    public func movingStart(by delta: Int64) -> (VideoClip,Int64) {
        var c=self
        let target: Int64
        if delta >= 0 { target=sourceTime(atOffset:min(delta,duration-1)) }
        else { target=sourceStart+Int64((Double(delta)*speed(atSource:sourceStart)).rounded()) }
        c.sourceStart=max(0,min(sourceEnd-1,target))
        return (c,duration-c.duration)
    }
    /// Moves the right edge by `delta` timeline ms (positive extends, negative trims), keeping speed.
    public func movingEnd(by delta: Int64) -> VideoClip {
        var c=self
        let target: Int64
        if delta <= 0 { target=sourceTime(atOffset:max(1,duration+delta)) }
        else { target=sourceEnd+Int64((Double(delta)*speed(atSource:sourceEnd)).rounded()) }
        c.sourceEnd=min(sourceDuration,max(sourceStart+1,target))
        return c
    }
    /// Sets a constant speed (removing any ramp).
    public func withSpeed(_ value: Double) -> VideoClip {
        var c=self; c.speedRamp=nil; c.speed=abs(value-1)<0.0005 ? nil : value; c.clampFades(); return c
    }
    public func withRamp(_ points: [SpeedPoint]?) -> VideoClip {
        var c=self; c.speed=nil; c.speedRamp=points; c.clampFades(); return c
    }
    mutating func clampFades() {
        effects.fadeIn=min(effects.fadeIn,duration); effects.fadeOut=min(effects.fadeOut,duration-effects.fadeIn)
    }
}
