import Foundation

/// Moving a subtitle with the arrow keys. Position is normalized to the picture, y upwards (SubtitleStyle).
public enum SubtitleNudge {
    public enum Direction { case left, right, up, down }
    /// Arrow key codes: 123 left, 124 right, 125 down, 126 up.
    public static func direction(keyCode: UInt16) -> Direction? {
        switch keyCode { case 123: return .left; case 124: return .right; case 125: return .down; case 126: return .up; default: return nil }
    }
    /// One step is one pixel of the picture (ten with Shift); the result stays inside the picture.
    public static func moved(_ style: SubtitleStyle,_ direction: Direction, pictureWidth: Double, pictureHeight: Double, coarse: Bool) -> SubtitleStyle {
        var s=style
        let pixels=coarse ? 10.0 : 1.0
        let dx=pixels/max(1,pictureWidth), dy=pixels/max(1,pictureHeight)
        switch direction {
        case .left: s.x=max(0,s.x-dx)
        case .right: s.x=min(1,s.x+dx)
        case .up: s.y=min(1,s.y+dy)
        case .down: s.y=max(0,s.y-dy)
        }
        return s
    }
}
