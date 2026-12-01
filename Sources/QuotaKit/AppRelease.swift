import Foundation

/// A published GitHub release of the app that ships a zipped app bundle.
public struct AppRelease: Equatable, Sendable {
    public let version: String
    public let pageURL: URL
    public let archiveURL: URL

    public init(version: String, pageURL: URL, archiveURL: URL) {
        self.version = version
        self.pageURL = pageURL
        self.archiveURL = archiveURL
    }

    /// Decodes the `releases/latest` GitHub API response. Returns nil while the release has no `.zip`
    /// asset yet: CI attaches it a few minutes after the release is published. Links that are not HTTPS
    /// are rejected: the page link is opened as is, and the archive replaces the app.
    public static func decodeLatest(from data: Data) throws -> AppRelease? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let release = try decoder.decode(GitHubRelease.self, from: data)
        guard let asset = release.assets.first(where: { $0.name.hasSuffix(".zip") }) else { return nil }
        guard release.htmlUrl.scheme == httpsScheme, asset.browserDownloadUrl.scheme == httpsScheme else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Release links must use HTTPS"))
        }
        return AppRelease(
            version: stripTagPrefix(release.tagName),
            pageURL: release.htmlUrl,
            archiveURL: asset.browserDownloadUrl
        )
    }

    /// Whether this release is newer than `installedVersion`, comparing numeric components so 0.10.0 > 0.9.0.
    /// A version that is not plain numbers (a pre-release, "dev") never counts as newer or older.
    public func isNewer(than installedVersion: String) -> Bool {
        guard let available = Self.components(version), let installed = Self.components(installedVersion) else {
            return false
        }
        let length = max(available.count, installed.count)
        let padded = { (parts: [Int]) in parts + Array(repeating: 0, count: length - parts.count) }
        return padded(installed).lexicographicallyPrecedes(padded(available))
    }

    private static let httpsScheme = "https"

    private static func stripTagPrefix(_ tag: String) -> String {
        tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
    }

    private static func components(_ version: String) -> [Int]? {
        let raw = stripTagPrefix(version).split(separator: ".", omittingEmptySubsequences: false)
        // Int() alone would accept signs ("+3"), which are not plain numbers.
        let parts = raw.compactMap { $0.allSatisfy(\.isASCIIDigit) ? Int($0) : nil }
        return parts.count == raw.count ? parts : nil
    }
}

private struct GitHubRelease: Decodable {
    let tagName: String
    let htmlUrl: URL
    let assets: [Asset]

    struct Asset: Decodable {
        let name: String
        let browserDownloadUrl: URL
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
