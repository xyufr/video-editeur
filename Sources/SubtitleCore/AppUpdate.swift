import Foundation

/// A dotted release version such as `1.2.0` or the tag `v1.2`. Missing parts count as zero.
public struct AppVersion: Comparable, CustomStringConvertible {
    public let parts: [Int]
    public init?(_ text: String) {
        var body=text.trimmingCharacters(in:.whitespacesAndNewlines)
        if body.first == "v" || body.first == "V" { body.removeFirst() }
        let fields=body.split(separator:".",omittingEmptySubsequences:false)
        guard (1...4).contains(fields.count) else { return nil }
        var parts: [Int]=[]
        for field in fields {
            guard !field.isEmpty,field.allSatisfy({ $0.isASCII && $0.isNumber }),let n=Int(field) else { return nil }
            parts.append(n)
        }
        self.parts=parts
    }
    public var description: String { parts.map(String.init).joined(separator:".") }
    private var significant: [Int] { var p=parts; while p.count > 1,p.last == 0 { p.removeLast() }; return p }
    public static func == (a: AppVersion,b: AppVersion) -> Bool { a.significant == b.significant }
    public static func < (a: AppVersion,b: AppVersion) -> Bool { a.significant.lexicographicallyPrecedes(b.significant) }
}

public enum AppUpdateError: Error, Equatable { case unreadableRelease, missingPackage, missingChecksum, untrustedAddress }

/// The newest published release, read from GitHub's `releases/latest` answer.
public struct AppRelease: Equatable {
    public static let feed=URL(string:"https://api.github.com/repos/xyufr/video-editeur/releases/latest")!
    public static let page=URL(string:"https://github.com/xyufr/video-editeur/releases/latest")!
    public static let packageName="VideoEditeur.app.zip"
    public var version: AppVersion
    public var notes: String
    public var package: URL
    public var size: Int64
    /// Lowercase hexadecimal SHA-256 of the package.
    public var sha256: String

    /// `allowsFiles` accepts a `file:` package, for the update check command only.
    public static func parse(_ data: Data,allowsFiles: Bool=false) throws -> AppRelease {
        struct Asset: Decodable { var name: String; var size: Int64; var digest: String?; var browser_download_url: String }
        struct Answer: Decodable { var tag_name: String; var body: String?; var assets: [Asset] }
        guard let answer=try? JSONDecoder().decode(Answer.self,from:data),let version=AppVersion(answer.tag_name) else { throw AppUpdateError.unreadableRelease }
        guard let asset=answer.assets.first(where:{ $0.name == packageName }),asset.size > 0 else { throw AppUpdateError.missingPackage }
        let digest=(asset.digest ?? "").lowercased()
        guard digest.hasPrefix("sha256:") else { throw AppUpdateError.missingChecksum }
        let hash=String(digest.dropFirst(7))
        guard hash.count == 64,hash.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { throw AppUpdateError.missingChecksum }
        guard let url=URL(string:asset.browser_download_url) else { throw AppUpdateError.untrustedAddress }
        let published=url.scheme == "https" && url.host == "github.com" && url.path.hasPrefix("/xyufr/video-editeur/releases/download/")
        guard published || (allowsFiles && url.isFileURL) else { throw AppUpdateError.untrustedAddress }
        return AppRelease(version:version,notes:(answer.body ?? "").trimmingCharacters(in:.whitespacesAndNewlines),package:url,size:asset.size,sha256:hash)
    }
}

public enum AppUpdatePolicy {
    public static let interval: TimeInterval=24*60*60
    /// A last check in the future (clock changed) does not block checking.
    public static func isDue(lastCheck: Date?,now: Date) -> Bool {
        guard let lastCheck else { return true }
        let elapsed=now.timeIntervalSince(lastCheck)
        return elapsed < 0 || elapsed >= interval
    }
    /// Automatic checks stay quiet about a version the user skipped; a later version is offered again.
    public static func offers(_ release: AppVersion,current: AppVersion,skipped: String?) -> Bool {
        release > current && skipped.flatMap(AppVersion.init) != release
    }
}
