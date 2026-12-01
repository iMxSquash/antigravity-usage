import Foundation
import Testing
@testable import QuotaKit

@Suite("AppRelease")
struct AppReleaseTests {
    private static let pageURL = URL(string: "https://example.com/release")!
    private static let archiveURL = URL(string: "https://example.com/app.zip")!

    private func release(_ version: String) -> AppRelease {
        AppRelease(version: version, pageURL: Self.pageURL, archiveURL: Self.archiveURL)
    }

    @Test("decodes the latest release and picks its app archive")
    func decodesLatest() throws {
        let url = try #require(Bundle.module.url(forResource: "release-latest", withExtension: "json", subdirectory: "Fixtures"))
        let decoded = try #require(try AppRelease.decodeLatest(from: Data(contentsOf: url)))

        #expect(decoded.version == "0.3.0")
        #expect(decoded.pageURL.absoluteString == "https://github.com/iMxSquash/antigravity-usage/releases/tag/v0.3.0")
        #expect(decoded.archiveURL.lastPathComponent == "AntigravityUsage-0.3.0.zip")
    }

    @Test("treats a release without an app archive as not available yet")
    func ignoresReleaseWithoutArchive() throws {
        let data = Data(#"{"tag_name": "v0.3.0", "html_url": "https://example.com", "assets": [{"name": "a.dmg", "browser_download_url": "https://example.com/a.dmg"}]}"#.utf8)
        #expect(try AppRelease.decodeLatest(from: data) == nil)
    }

    @Test("rejects release links that are not HTTPS")
    func rejectsInsecureLinks() {
        let data = Data(#"{"tag_name": "v0.3.0", "html_url": "https://example.com", "assets": [{"name": "a.zip", "browser_download_url": "http://example.com/a.zip"}]}"#.utf8)
        #expect(throws: DecodingError.self) { try AppRelease.decodeLatest(from: data) }
    }

    @Test("rejects a response that is not a release")
    func rejectsMalformedResponse() {
        #expect(throws: DecodingError.self) { try AppRelease.decodeLatest(from: Data(#"{"message": "Not Found"}"#.utf8)) }
    }

    @Test("compares versions numerically", arguments: [
        ("0.3.0", "0.2.0", true),
        ("0.10.0", "0.9.0", true),
        ("1.0", "0.9.9", true),
        ("0.2.0", "0.2.0", false),
        ("0.2", "0.2.0", false),
        ("0.1.9", "0.2.0", false),
        ("v0.3.0", "0.2.0", true),
    ])
    func comparesVersions(available: String, installed: String, isNewer: Bool) {
        #expect(release(available).isNewer(than: installed) == isNewer)
    }

    @Test("never offers an update from or to a version that is not plain numbers", arguments: [
        ("0.3.0", "dev"),
        ("0.3.0-beta", "0.2.0"),
        ("", "0.2.0"),
        ("0..3", "0.2.0"),
        ("0.+3.0", "0.2.0"),
    ])
    func ignoresNonNumericVersions(available: String, installed: String) {
        #expect(release(available).isNewer(than: installed) == false)
    }
}
