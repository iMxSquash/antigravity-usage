import AppKit
import Observation
import OSLog
import QuotaKit

/// Checks GitHub for a newer release and installs it in place: downloads the zipped app, swaps the
/// app bundle on disk, then relaunches.
@MainActor
@Observable
final class AppUpdater {
    private static let latestReleaseURL = URL(string: "https://api.github.com/repos/iMxSquash/antigravity-usage/releases/latest")
    private static let checkInterval: Duration = .seconds(24 * 60 * 60)
    nonisolated private static let httpOK = 200
    nonisolated private static let logger = Logger(subsystem: "dev.elwen.antigravity-usage", category: "AppUpdater")

    private(set) var available: AppRelease?
    private(set) var isInstalling = false
    private(set) var errorMessage: String?

    /// Checks at launch, then daily, until the calling task is cancelled. Skipped under `swift run`
    /// (no version, nothing to replace) and in demo mode (no network call during screenshots).
    func poll() async {
        guard !DemoData.isEnabled, AppLanguage.canRelaunch, let installedVersion = Self.installedVersion else { return }
        while !Task.isCancelled {
            await check(installedVersion: installedVersion)
            try? await Task.sleep(for: Self.checkInterval)
        }
    }

    /// Replaces this app with the available release and relaunches. A copy macOS runs from a read-only
    /// place (a disk image, App Translocation) cannot be replaced, so the release page opens instead.
    func install() {
        guard let available, !isInstalling else { return }
        let appURL = Bundle.main.bundleURL
        guard let bundleIdentifier = Bundle.main.bundleIdentifier, Self.canReplace(appURL) else {
            NSWorkspace.shared.open(available.pageURL)
            return
        }
        isInstalling = true
        errorMessage = nil
        Task {
            do {
                try await Self.replace(appURL, with: available, bundleIdentifier: bundleIdentifier)
            } catch {
                Self.logger.error("Update failed: \(String(describing: error), privacy: .public)")
                isInstalling = false
                errorMessage = String(localized: "Could not install the update: \(error.localizedDescription)", comment: "A system error message")
                return
            }
            // The new version is installed by now; only the restart failed, so say that.
            AppLanguage.relaunch { message in
                Self.logger.error("Relaunch after update failed: \(message, privacy: .public)")
                self.isInstalling = false
                self.errorMessage = String(localized: "Could not restart the app: \(message)", comment: "A system error message")
            }
        }
    }

    /// A failed background check is not the user's problem: it is logged and retried on the next check.
    private func check(installedVersion: String) async {
        guard !isInstalling, let url = Self.latestReleaseURL else { return }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            try Self.requireOK(response)
            let latest = try AppRelease.decodeLatest(from: data)
            let newer = latest.flatMap { $0.isNewer(than: installedVersion) ? $0 : nil }
            if newer != available { errorMessage = nil }
            available = newer
        } catch {
            Self.logger.error("Update check failed: \(String(describing: error), privacy: .public)")
        }
    }

    private static var installedVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    private static func canReplace(_ appURL: URL) -> Bool {
        let fileManager = FileManager.default
        return !appURL.path.contains("/AppTranslocation/")
            && fileManager.isWritableFile(atPath: appURL.path)
            && fileManager.isWritableFile(atPath: appURL.deletingLastPathComponent().path)
    }

    nonisolated private static func replace(_ appURL: URL, with release: AppRelease, bundleIdentifier: String) async throws {
        let (download, response) = try await URLSession.shared.download(from: release.archiveURL)
        defer { removeItem(at: download) }
        try requireOK(response)

        let fileManager = FileManager.default
        // On the app's volume, so the final swap is an atomic rename.
        let staging = try fileManager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: appURL, create: true)
        defer { removeItem(at: staging) }

        try await run("/usr/bin/ditto", ["-x", "-k", "--noqtn", download.path, staging.path])
        let contents = try fileManager.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        guard let stagedApp = contents.first(where: { $0.pathExtension == "app" }) else {
            throw UpdateError.unexpectedContent
        }

        try await validate(stagedApp, bundleIdentifier: bundleIdentifier, version: release.version)
        // The new bundle's own metadata only: the old one's quarantine flag would make Gatekeeper block
        // the relaunch, since the exception granted to the old ad hoc signature does not cover the new one.
        _ = try fileManager.replaceItemAt(appURL, withItemAt: stagedApp, backupItemName: nil, options: .usingNewMetadataOnly)
    }

    /// The archive comes from the network: install it only if it is this app, at the advertised
    /// version, with an intact signature. The signature is ad hoc, so this checks integrity, not the author.
    nonisolated private static func validate(_ stagedApp: URL, bundleIdentifier: String, version: String) async throws {
        guard let staged = Bundle(url: stagedApp),
              staged.bundleIdentifier == bundleIdentifier,
              staged.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version
        else {
            throw UpdateError.unexpectedContent
        }
        try await run("/usr/bin/codesign", ["--verify", "--deep", "--strict", stagedApp.path])
    }

    nonisolated private static func removeItem(at url: URL) {
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            logger.error("Removing update files failed: \(String(describing: error), privacy: .public)")
        }
    }

    nonisolated private static func requireOK(_ response: URLResponse) throws {
        guard (response as? HTTPURLResponse)?.statusCode == httpOK else { throw URLError(.badServerResponse) }
    }

    nonisolated private static func run(_ tool: String, _ arguments: [String]) async throws {
        let process = Process()
        let executableURL = URL(filePath: tool)
        process.executableURL = executableURL
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let name = executableURL.lastPathComponent
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { finished in
                if finished.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: UpdateError.toolFailed(name, finished.terminationStatus))
                }
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}

private enum UpdateError: LocalizedError {
    case unexpectedContent
    case toolFailed(String, Int32)

    var errorDescription: String? {
        switch self {
        case .unexpectedContent:
            String(localized: "The downloaded file is not the expected version of the app.")
        case .toolFailed(let tool, let status):
            String(localized: "\(tool) failed (exit \(status)).", comment: "A command-line tool name, then its exit code")
        }
    }
}
