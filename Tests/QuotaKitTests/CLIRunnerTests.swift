import Foundation
import Testing
@testable import QuotaKit

/// Writes a throwaway shell script that stands in for the Antigravity CLI.
private struct FakeCLI {
    let directory: URL
    let executable: URL

    init(script: String) throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "CLIRunnerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        executable = directory.appending(path: "antigravity")
        try Data("#!/bin/sh\n\(script)\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    }

    func runner(timeout: TimeInterval = 20) -> CLIRunner {
        CLIRunner(executable: executable, logFile: directory.appending(path: "cli.log"), timeout: timeout)
    }

    func remove() {
        try? FileManager.default.removeItem(at: directory)
    }
}

@Suite("CLIRunner")
struct CLIRunnerTests {
    @Test("returns stdout and passes print-mode arguments after the global log flag")
    func returnsOutput() async throws {
        let cli = try FakeCLI(script: #"echo "$1|$3|$4|$5|$6""#)
        defer { cli.remove() }

        let output = try await cli.runner().run(slashCommand: "/quota")

        #expect(String(decoding: output, as: UTF8.self) == "--log-file|-p|/quota|--output-format|json\n")
    }

    @Test("sends a prompt sandboxed, asking for plan mode, in the given folder, never skipping permissions")
    func sendsPromptSafely() async throws {
        let cli = try FakeCLI(script: #"pwd; printf '%s\n' "$@""#)
        defer { cli.remove() }
        let workspace = cli.directory.appending(path: "workspace")
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)

        let output = try await cli.runner().sendPrompt("Reply OK", model: "m-low", workingDirectory: workspace, timeout: 40)

        let lines = String(decoding: output, as: UTF8.self).split(separator: "\n").map(String.init)
        #expect(URL(fileURLWithPath: lines[0]).resolvingSymlinksInPath() == workspace.resolvingSymlinksInPath())
        let arguments = Array(lines.dropFirst(3))
        #expect(arguments == [
            "-p", "Reply OK", "--model", "m-low", "--output-format", "json",
            "--sandbox", "--mode", "plan", "--print-timeout", "30s",
        ])
        // Disabling slash commands would silently turn plan mode off.
        #expect(!lines.contains("--disable-slash-commands"))
        #expect(!lines.contains("--dangerously-skip-permissions"))
    }

    @Test("reports the sign-in prompt as authentication required")
    func detectsAuthPrompt() async throws {
        let cli = try FakeCLI(script: #"echo "Authentication required. Please visit the URL to log in:" >&2"#)
        defer { cli.remove() }

        await #expect(throws: CLIRunError.authenticationRequired) {
            try await cli.runner().run(slashCommand: "/quota")
        }
    }

    @Test("reports a non-zero exit with its output")
    func reportsExitFailure() async throws {
        let cli = try FakeCLI(script: "echo boom >&2; exit 3")
        defer { cli.remove() }

        await #expect(throws: CLIRunError.exitFailure(code: 3, message: "boom\n")) {
            try await cli.runner().run(slashCommand: "/quota")
        }
    }

    @Test("times out even when the CLI ignores SIGTERM and a child keeps the pipe open")
    func timesOutStuckCLI() async throws {
        let cli = try FakeCLI(script: "trap '' TERM; sleep 30 & while true; do sleep 1; done")
        defer { cli.remove() }
        let started = Date()

        await #expect(throws: CLIRunError.timedOut) {
            try await cli.runner(timeout: 1).run(slashCommand: "/quota")
        }
        #expect(Date().timeIntervalSince(started) < 10)
    }
}
