import Foundation

public struct CLINotFoundError: Error, Equatable {
    /// Every path that was checked, in search order.
    public let searchedPaths: [String]
}

/// Finds the Antigravity CLI. A GUI app does not inherit the shell PATH, so known locations are probed.
public struct CLILocator: Sendable {
    public static let overrideDefaultsKey = "cliPathOverride"

    private static let executableName = "antigravity"
    private static let installMarker = ".install-complete.json"
    private static let t3ToolPath = ".t3/tools/antigravity-acp"
    private static let binDirectories = [".local/bin", "/opt/homebrew/bin", "/usr/local/bin"]

    public let overridePath: String?
    public let homeDirectory: URL

    public init(overridePath: String?, homeDirectory: URL) {
        self.overridePath = overridePath
        self.homeDirectory = homeDirectory
    }

    public func locate() throws -> URL {
        let candidates = candidatePaths()
        let fileManager = FileManager.default
        guard let found = candidates.first(where: fileManager.isExecutableFile(atPath:)) else {
            throw CLINotFoundError(searchedPaths: candidates)
        }
        return URL(fileURLWithPath: found)
    }

    /// A user override is the only candidate, so a typo fails loudly instead of silently using another binary.
    /// Otherwise: T3-managed installs (newest first), then common bin directories.
    public func candidatePaths() -> [String] {
        if let overridePath, !overridePath.isEmpty {
            return [(overridePath as NSString).expandingTildeInPath]
        }
        var paths = t3InstallPaths()
        paths.append(contentsOf: Self.binDirectories.map { directory in
            let base = directory.hasPrefix("/") ? URL(fileURLWithPath: directory) : homeDirectory.appending(path: directory)
            return base.appending(path: Self.executableName).path
        })
        return paths
    }

    /// T3 keeps one folder per release under `<platform>/versions/<hash>`; only completed installs count.
    private func t3InstallPaths() -> [String] {
        let fileManager = FileManager.default
        let root = homeDirectory.appending(path: Self.t3ToolPath)
        let platforms = (try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        let installs = platforms.flatMap { platform -> [(path: String, installedAt: Date)] in
            let versions = platform.appending(path: "versions")
            let releases = (try? fileManager.contentsOfDirectory(at: versions, includingPropertiesForKeys: nil)) ?? []
            return releases.compactMap { release in
                let marker = release.appending(path: Self.installMarker).path
                guard let attributes = try? fileManager.attributesOfItem(atPath: marker),
                      let installedAt = attributes[.modificationDate] as? Date
                else { return nil }
                return (release.appending(path: Self.executableName).path, installedAt)
            }
        }
        return installs.sorted { $0.installedAt > $1.installedAt }.map(\.path)
    }
}
