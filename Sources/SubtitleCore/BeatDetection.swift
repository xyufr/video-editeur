import Foundation

/// Beats found in an audio signal. `beats` are milliseconds from the start of the analysed samples.
public struct BeatAnalysis: Equatable {
    public var bpm: Double
    public var beats: [Int64]
    public init(bpm: Double, beats: [Int64]) { self.bpm=bpm; self.beats=beats }
}

/// Onset-envelope tempo estimate plus dynamic-programming beat tracking (Ellis 2007).
/// Pure signal processing on mono samples, so it is checked without audio files.
public enum BeatDetector {
    /// Envelope frames per second (10 ms hop).
    static let frameRate=100.0

    public static func analyze(samples: [Float], sampleRate: Double) -> BeatAnalysis? {
        guard sampleRate>=4000,sampleRate.isFinite,Double(samples.count)/sampleRate>=2 else { return nil }
        let envelope=onsetEnvelope(samples:samples,sampleRate:sampleRate)
        guard envelope.count>=200,let period=tempoPeriod(envelope) else { return nil }
        let frames=track(envelope,period:period)
        guard frames.count>=2 else { return nil }
        // Report the centre of the 20 ms analysis window rather than its start.
        let beats=frames.map { Int64((Double($0)/frameRate*1000).rounded())+10 }
        return BeatAnalysis(bpm:(60*frameRate/period*10).rounded()/10,beats:beats)
    }

    /// Half-wave rectified rise in log energy of the full band and of the first difference
    /// (which favours drums and other transients), with the local average removed.
    static func onsetEnvelope(samples: [Float], sampleRate: Double) -> [Double] {
        let hop=max(1,Int((sampleRate/frameRate).rounded())),window=hop*2
        let count=max(0,(samples.count-window)/hop+1)
        guard count>1 else { return [] }
        // Each 2-hop window shares one hop with its neighbour; sum each hop once instead of twice.
        let hops=count+1
        var eHop=[Double](repeating:0,count:hops),dHop=[Double](repeating:0,count:hops)
        samples.withUnsafeBufferPointer { buf in
            guard let ptr=buf.baseAddress else { return }
            for h in 0..<hops {
                let start=h*hop, end=start+hop
                var e=0.0, d=0.0, previous=Double(ptr[start])
                for i in start..<end {
                    let x=Double(ptr[i]); e+=x*x
                    let diff=x-previous; d+=diff*diff; previous=x
                }
                eHop[h]=e; dHop[h]=d
            }
        }
        let invWindow=1.0/Double(window)
        var full=[Double](repeating:0,count:count),bright=[Double](repeating:0,count:count)
        samples.withUnsafeBufferPointer { buf in
            guard let ptr=buf.baseAddress else { return }
            for frame in 0..<count {
                let mid=(frame+1)*hop
                let seam=Double(ptr[mid])-Double(ptr[mid-1])
                full[frame]=log(1e-10+(eHop[frame]+eHop[frame+1])*invWindow)
                bright[frame]=log(1e-10+(dHop[frame]+dHop[frame+1]+seam*seam)*invWindow)
            }
        }
        var onset=[Double](repeating:0,count:count)
        for i in 1..<count { onset[i]=max(0,full[i]-full[i-1])+max(0,bright[i]-bright[i-1]) }
        // Remove the slowly varying part so sustained loud passages do not dominate.
        let radius=25
        var prefix=[Double](repeating:0,count:count+1)
        for i in 0..<count { prefix[i+1]=prefix[i]+onset[i] }
        var result=[Double](repeating:0,count:count)
        for i in 0..<count {
            let a=max(0,i-radius),b=min(count,i+radius+1)
            result[i]=max(0,onset[i]-(prefix[b]-prefix[a])/Double(b-a))
        }
        let peak=result.max() ?? 0
        return peak>0 ? result.map { $0/peak } : []
    }

    /// Beat period in frames from the autocorrelation of the envelope, 60–200 BPM,
    /// weighted towards 120 BPM so a half or double tempo is chosen only when clearly stronger.
    static func tempoPeriod(_ envelope: [Double]) -> Double? {
        let minLag=Int(60*frameRate/200),maxLag=Int(60*frameRate/60)
        guard envelope.count>maxLag*2 else { return nil }
        let mean=envelope.reduce(0,+)/Double(envelope.count)
        let centered=envelope.map { $0-mean }
        let n=centered.count
        var scores=[Double](repeating:0,count:maxLag+2)
        centered.withUnsafeBufferPointer { buf in
            guard let ptr=buf.baseAddress else { return }
            for lag in (minLag-1)...(maxLag+1) {
                var sum=0.0
                for i in lag..<n { sum+=ptr[i]*ptr[i-lag] }
                scores[lag]=sum/Double(n-lag)
            }
        }
        var best: (lag: Int,score: Double)?
        for lag in minLag...maxLag {
            let bpm=60*frameRate/Double(lag)
            let weight=exp(-0.5*pow(log2(bpm/120)/1.0,2))
            let s=scores[lag]*weight
            if s>0,s>(best?.score ?? 0) { best=(lag,s) }
        }
        guard let lag=best?.lag else { return nil }
        // Parabolic refinement for a fractional period.
        let a=scores[lag-1],b=scores[lag],c=scores[lag+1],denominator=a-2*b+c
        let shift=denominator<0 ? max(-0.5,min(0.5,0.5*(a-c)/denominator)) : 0
        return Double(lag)+shift
    }

    /// Picks beat frames that sit on strong onsets while keeping spacing near `period`.
    static func track(_ envelope: [Double], period: Double, tightness: Double = 100) -> [Int] {
        let n=envelope.count
        var score=envelope,previous=[Int](repeating:-1,count:n)
        let low=Int((period/2).rounded()),high=Int((period*2).rounded())
        // Precompute the transition penalty table once instead of calling `log()` inside the O(n·period) loop.
        var penalties=[Double](repeating:0,count:max(0,high-low+1))
        if high>=low {
            for d in low...high {
                let gap=log(Double(d)/period)
                penalties[d-low]=tightness*gap*gap
            }
        }
        for t in 0..<n {
            var bestScore = -Double.infinity,bestIndex = -1
            let from=max(0,t-high),to=t-low
            if to>=from {
                for p in from...to {
                    let s=score[p]-penalties[t-p-low]
                    if s>bestScore { bestScore=s; bestIndex=p }
                }
            }
            if bestIndex>=0,bestScore>0 { score[t]=envelope[t]+bestScore; previous[t]=bestIndex }
        }
        // Start from the best-scoring frame within the last period.
        let tailStart=max(0,n-Int(period.rounded())-1)
        guard var t=(tailStart..<n).max(by:{ score[$0]<score[$1] }) else { return [] }
        var frames=[t]
        while previous[t]>=0 { t=previous[t]; frames.append(t) }
        return frames.reversed()
    }
}

extension Project {
    /// Every `every`-th beat (starting with the first) as a cut point.
    public static func cutPoints(beats: [Int64], every: Int) -> [Int64] {
        let sorted=Array(Set(beats.filter { $0>=0 })).sorted()
        return sorted.enumerated().compactMap { $0.offset%max(1,every) == 0 ? $0.element : nil }
    }

    /// Shortens main-track clips so every cut lands on a cut point (absolute timeline ms).
    /// Each clip ends on the latest cut point it still covers; `maxPointsPerClip` limits how many
    /// cut points one clip may span (a fast montage). Clips are packed back to back from the first
    /// clip's start, dissolves are removed and captions follow their clips as in any other trim.
    /// A clip too short to reach the next cut point keeps its length; `aligned` counts the cuts on the beat.
    public func cuttingToBeat(_ points: [Int64], maxPointsPerClip: Int? = nil, minimumLength: Int64 = 200) throws -> (project: Project, aligned: Int) {
        guard !isVideoLocked else { throw SubtitleError.invalid(L("视频轨道已锁定，请先解锁")) }
        guard !clips.isEmpty else { throw SubtitleError.invalid(L("主视频轨道没有片段")) }
        let points=Array(Set(points)).sorted()
        guard !points.isEmpty else { throw SubtitleError.invalid(L("没有检测到节拍")) }
        var result: [VideoClip]=[],aligned=0
        var cursor=clips[0].gap
        for (i,original) in clips.enumerated() {
            var clip=original
            clip.transition=0
            if i>0 { clip.timelineGap=nil }
            let naturalEnd=cursor+clip.duration
            let first=points.firstIndex { $0>=cursor+minimumLength }
            var candidates: [Int64]=first.map { Array(points[$0...].prefix { $0<=naturalEnd }) } ?? []
            if let limit=maxPointsPerClip,limit>0 { candidates=Array(candidates.prefix(limit)) }
            if let end=candidates.last {
                clip.sourceEnd=clip.sourceTime(atOffset:end-cursor)
                aligned+=1
            }
            clip.effects.fadeIn=min(clip.effects.fadeIn,clip.duration)
            clip.effects.fadeOut=min(clip.effects.fadeOut,clip.duration-clip.effects.fadeIn)
            result.append(clip); cursor+=clip.duration
        }
        return (try replacingClips(result),aligned)
    }
}
