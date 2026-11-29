import Foundation

/// Export video bitrate. The pixel-based rate suits busy footage, but static sources (a still image with
/// music) need far less; following the sources keeps such files near their original size.
public enum ExportBitRate {
    /// Former fixed rate per pixel (SDR 6, HDR 12 bits/s), kept as the upper limit.
    public static func ceiling(width: Int, height: Int, hdr: Bool) -> Int {
        max(2_000_000, width*height*(hdr ? 12 : 6))
    }
    /// Lowest rate, so burned-in subtitles and small sources stay sharp.
    public static func floor(width: Int, height: Int, hdr: Bool) -> Int {
        max(800_000, Int(Double(width*height)*(hdr ? 1.2 : 0.6)))
    }
    /// A fixed image only needs its keyframes and the subtitle changes.
    public static func stillRate(width: Int, height: Int, hdr: Bool) -> Int {
        max(300_000, Int(Double(width*height)*(hdr ? 0.5 : 0.25)))
    }
    /// Keyframe spacing in seconds: a fixed image barely changes, so keyframes (the costly frames) are rare.
    public static func keyFrameInterval(stillPicture: Bool) -> Double {
        stillPicture ? 30 : 5
    }
    /// Source video rate (bits/s) shown at once: the largest sum over overlapping placements.
    public static func peakSourceRate(_ spans: [(start: Int64, end: Int64, rate: Double)]) -> Double {
        spans.map { span in spans.filter { $0.start<=span.start && span.start<$0.end }.reduce(0) { $0+$1.rate } }.max() ?? 0
    }
    /// 1.5× the sources (room for re-encoding and subtitles), between `floor` and `ceiling`.
    /// Unknown source rates (0) fall back to the ceiling; a picture replaced by a still cover uses the floor.
    public static func target(width: Int, height: Int, hdr: Bool, sourceRate: Double, stillPicture: Bool = false) -> Int {
        let low=floor(width:width,height:height,hdr:hdr), high=ceiling(width:width,height:height,hdr:hdr)
        if stillPicture { return min(high,stillRate(width:width,height:height,hdr:hdr)) }
        guard sourceRate>0 else { return high }
        return min(high,max(low,Int(sourceRate*1.5)))
    }
}
