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

extension VideoClip {
    public static let speedRange: ClosedRange<Double> = 0.1...10
    /// Source milliseconds per ramp segment: 40 ms for short files, up to 200 ms for long ones.
    static func rampStep(_ length: Int64) -> Int64 { max(40,min(200,(length+399)/400)) }

    public var sourceLength: Int64 { sourceEnd-sourceStart }
    public var hasSpeedChange: Bool { speedRamp != nil || (speed ?? 1) != 1 }
    public var playbackSpeed: Double { speed ?? 1 }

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
        func piece(_ a: Int64,_ b: Int64,_ s: Double) -> SpeedSegment {
            SpeedSegment(sourceStart:a,sourceEnd:b,speed:s,duration:max(1,Int64((Double(b-a)/s).rounded())))
        }
        guard sourceEnd>sourceStart else { return [] }
        guard speedRamp != nil else { return [piece(sourceStart,sourceEnd,playbackSpeed)] }
        // The grid is fixed in source time (from the whole file's length), so splitting or trimming
        // only changes the piece at the cut and the halves add up to the original length.
        let step=Self.rampStep(max(sourceDuration,sourceEnd))
        func next(_ t: Int64) -> Int64 { min(sourceEnd,(t/step+1)*step) }
        var result: [SpeedSegment]=[],a=sourceStart
        while a<sourceEnd {
            var b=next(a)
            let s=(speed(atSource:(a+b)/2)*1000).rounded()/1000
            // Merge flat parts of the curve into one segment.
            while b<sourceEnd,(speed(atSource:(b+next(b))/2)*1000).rounded()/1000 == s { b=next(b) }
            result.append(piece(a,b,s)); a=b
        }
        return result
    }

    /// Source time shown `offset` ms after the clip starts on the timeline.
    public func sourceTime(atOffset offset: Int64) -> Int64 {
        guard hasSpeedChange else { return sourceStart+offset }
        var elapsed: Int64=0
        for s in speedSegments {
            if offset<elapsed+s.duration {
                let inside=Double(max(0,offset-elapsed))*Double(s.sourceEnd-s.sourceStart)/Double(s.duration)
                return min(s.sourceEnd,s.sourceStart+Int64(inside.rounded()))
            }
            elapsed+=s.duration
        }
        return sourceEnd
    }
    /// Timeline offset (from the clip start) where source time `t` is shown.
    public func timelineOffset(ofSource t: Int64) -> Int64 {
        guard hasSpeedChange else { return t-sourceStart }
        if t<=sourceStart { return 0 }
        var elapsed: Int64=0
        for s in speedSegments {
            if t<s.sourceEnd {
                return elapsed+Int64((Double(t-s.sourceStart)*Double(s.duration)/Double(s.sourceEnd-s.sourceStart)).rounded())
            }
            elapsed+=s.duration
        }
        return elapsed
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
