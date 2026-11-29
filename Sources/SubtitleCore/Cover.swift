import Foundation

/// Cover art embedded in the exported MP4. A chosen image wins over a timeline frame.
public struct VideoCover: Codable, Equatable {
    /// Project-timeline frame (ms, before playback speed) captured with subtitles.
    public var time: Int64?
    /// Local image file; it is only read, never modified.
    public var imagePath: String?
    /// The image also replaces the whole video picture (preview and export); nil in older projects.
    public var replacesPicture: Bool?
    public init(time: Int64? = nil, imagePath: String? = nil, replacesPicture: Bool? = nil) { self.time=time; self.imagePath=imagePath; self.replacesPicture=replacesPicture }
    /// Image drawn instead of every video frame; only an image cover can replace the picture.
    public var replacementImagePath: String? { replacesPicture == true ? imagePath.flatMap { $0.isEmpty ? nil : $0 } : nil }
    public var isEmpty: Bool { time == nil && (imagePath ?? "").isEmpty }
    /// Frame to capture, kept inside the project so later trims cannot point past the end.
    public func frameTime(duration: Int64) -> Int64 { max(0,min(time ?? 0,max(0,duration-1))) }
}
