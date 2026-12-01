import Foundation
import Testing
@testable import QuotaKit

/// Builds a throwaway home directory so the locator never touches the real one.
private struct FakeHome {
    let url: URL

    init() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "CLILocatorTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // The temp dir sits behind the /var -> /private/var symlink and directory listings return the
        // /private form, which resolvingSymlinksInPath() strips again, so canonicalize with realpath.
        guard let canonical = realpath(directory.path, nil) else { throw CocoaError(.fileNoSuchFile) }
        defer { free(canonical) }
        url = URL(fileURLWithPath: String(cString: canonical))
    }

    @discardableResult
    func addExecutable(_ relativePath: String) throws -> String {
        let file = url.appending(path: relativePath)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: file.path, contents: Data("#!/bin/sh\n".utf8))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return file.path
    }

    func markInstalled(_ releaseDirectory: String, at date: Date) throws {
        let marker = url.appending(path: releaseDirectory).appending(path: ".install-complete.json")
        FileManager.default.createFile(atPath: marker.path, contents: Data("{}".utf8))
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: marker.path)
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}

@Suite("CLILocator")
struct CLILocatorTests {
    private let versions = ".t3/tools/antigravity-acp/darwin-arm64/versions"

    @Test("prefers the newest completed T3 install and skips incomplete ones")
    func prefersNewestCompletedInstall() throws {
        let home = try FakeHome()
        defer { home.remove() }
        try home.addExecutable("\(versions)/old/antigravity")
        try home.markInstalled("\(versions)/old", at: Date(timeIntervalSince1970: 1_000))
        let newest = try home.addExecutable("\(versions)/new/antigravity")
        try home.markInstalled("\(versions)/new", at: Date(timeIntervalSince1970: 2_000))
        try home.addExecutable("\(versions)/partial/antigravity")

        let found = try CLILocator(overridePath: nil, homeDirectory: home.url).locate()

        #expect(found.path == newest)
    }

    @Test("uses the override before anything else")
    func usesOverrideFirst() throws {
        let home = try FakeHome()
        defer { home.remove() }
        let custom = try home.addExecutable("custom/antigravity")
        try home.addExecutable("\(versions)/v1/antigravity")
        try home.markInstalled("\(versions)/v1", at: Date())

        let found = try CLILocator(overridePath: custom, homeDirectory: home.url).locate()

        #expect(found.path == custom)
    }

    @Test("does not fall back to another binary when the override is invalid")
    func invalidOverrideDoesNotFallBack() throws {
        let home = try FakeHome()
        defer { home.remove() }
        try home.addExecutable("\(versions)/v1/antigravity")
        try home.markInstalled("\(versions)/v1", at: Date())
        let typo = home.url.appending(path: "typo/antigravity").path

        #expect(throws: CLINotFoundError(searchedPaths: [typo])) {
            try CLILocator(overridePath: typo, homeDirectory: home.url).locate()
        }
    }

    @Test("falls back to ~/.local/bin")
    func fallsBackToLocalBin() throws {
        let home = try FakeHome()
        defer { home.remove() }
        let local = try home.addExecutable(".local/bin/antigravity")

        let found = try CLILocator(overridePath: nil, homeDirectory: home.url).locate()

        #expect(found.path == local)
    }

    @Test("lists every searched path when nothing is found")
    func reportsSearchedPaths() throws {
        let home = try FakeHome()
        defer { home.remove() }
        let locator = CLILocator(overridePath: nil, homeDirectory: home.url)

        #expect(throws: CLINotFoundError(searchedPaths: locator.candidatePaths())) {
            try locator.locate()
        }
    }
}
