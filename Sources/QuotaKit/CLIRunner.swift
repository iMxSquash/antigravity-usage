import Foundation

public enum CLIRunError: Error, Equatable {
    case launchFailed(String)
    case authenticationRequired
    case timedOut
    case exitFailure(code: Int32, message: String)
    /// Killed by a signal not sent by the runner (a crash, or the system).
    case terminatedBySignal(Int32)
}

/// Runs one read-only slash command of the Antigravity CLI in print mode and returns its JSON output.
public struct CLIRunner: Sendable {
    private static let authPromptMarker = "Authentication required"
    private static let maxMessageLength = 300
    /// Time a timed-out CLI gets to exit after SIGTERM before it is killed.
    private static let terminationGrace: TimeInterval = 2
    /// A child process of the CLI may keep the pipes open after it exits; stop waiting for EOF after this.
    private static let drainTimeout: TimeInterval = 1
    /// Share of a prompt's timeout given to the CLI's own `--print-timeout`.
    private static let printTimeoutShare = 0.75

    public let executable: URL
    /// The CLI writes a new log per run by default; a fixed path keeps a single, overwritten file.
    public let logFile: URL
    public let timeout: TimeInterval

    public init(executable: URL, logFile: URL, timeout: TimeInterval = 20) {
        self.executable = executable
        self.logFile = logFile
        self.timeout = timeout
    }

    public func run(slashCommand: String) async throws -> Data {
        try await run(arguments: ["-p", slashCommand, "--output-format", "json"], workingDirectory: nil, timeout: timeout)
    }

    public func listModels() async throws -> Data {
        try await run(arguments: ["models"], workingDirectory: nil, timeout: timeout)
    }

    /// Sends one prompt to the agent with the restrictions the CLI offers: sandboxed terminal, plan mode
    /// requested (the CLI may ignore it in print mode), and a caller-owned empty folder as workspace.
    /// Permission prompts are never auto-approved. Whether tools the CLI allows by default can still
    /// run is not verified, hence the empty, disposable workspace.
    public func sendPrompt(
        _ prompt: String,
        model: String,
        workingDirectory: URL,
        timeout promptTimeout: TimeInterval
    ) async throws -> Data {
        // The CLI's own limit fires first, so it can end the turn cleanly before the process is killed.
        let printTimeout = Int(promptTimeout * Self.printTimeoutShare)
        let arguments = [
            "-p", prompt, "--model", model, "--output-format", "json",
            // No --disable-slash-commands: the CLI turns plan mode off when slash expansion is disabled.
            "--sandbox", "--mode", "plan",
            "--print-timeout", "\(printTimeout)s",
        ]
        return try await run(arguments: arguments, workingDirectory: workingDirectory, timeout: promptTimeout)
    }

    private func run(arguments: [String], workingDirectory: URL?, timeout: TimeInterval) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(with: Result {
                    try runBlocking(arguments: arguments, workingDirectory: workingDirectory, timeout: timeout)
                })
            }
        }
    }

    private func runBlocking(arguments: [String], workingDirectory: URL?, timeout: TimeInterval) throws -> Data {
        let process = Process()
        process.executableURL = executable
        // A global flag: it must come before a subcommand such as `models`.
        process.arguments = ["--log-file", logFile.path] + arguments
        // An app started by launchd runs in "/"; never let the agent treat that as its workspace.
        if let workingDirectory {
            process.currentDirectoryURL = workingDirectory
        }
        // Without a closed stdin the CLI may wait for input instead of exiting.
        process.standardInput = FileHandle.nullDevice
        let stdout = PipeCollector()
        let stderr = PipeCollector()
        process.standardOutput = stdout.pipe
        process.standardError = stderr.pipe
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }

        do {
            try process.run()
        } catch {
            throw CLIRunError.launchFailed(error.localizedDescription)
        }

        let didTimeOut = exited.wait(timeout: .now() + timeout) == .timedOut
        if didTimeOut {
            process.terminate()
            if exited.wait(timeout: .now() + Self.terminationGrace) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                exited.wait()
            }
        }

        let output = stdout.finish(within: Self.drainTimeout)
        let errors = stderr.finish(within: Self.drainTimeout)
        let combinedText = String(decoding: output + errors, as: UTF8.self)

        if combinedText.contains(Self.authPromptMarker) {
            throw CLIRunError.authenticationRequired
        }
        if didTimeOut {
            throw CLIRunError.timedOut
        }
        if process.terminationReason == .uncaughtSignal {
            throw CLIRunError.terminatedBySignal(process.terminationStatus)
        }
        guard process.terminationStatus == 0 else {
            throw CLIRunError.exitFailure(
                code: process.terminationStatus,
                message: String(combinedText.prefix(Self.maxMessageLength))
            )
        }
        return output
    }
}

/// Collects a pipe's output without a blocking read, so a stuck writer can never hang the caller.
private final class PipeCollector: @unchecked Sendable {
    let pipe = Pipe()
    private let lock = NSLock()
    private var buffer = Data()
    private let reachedEndOfFile = DispatchSemaphore(value: 0)

    init() {
        pipe.fileHandleForReading.readabilityHandler = { [self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                reachedEndOfFile.signal()
                return
            }
            lock.withLock { buffer.append(chunk) }
        }
    }

    /// Waits for EOF up to `timeout`, then returns whatever was read.
    func finish(within timeout: TimeInterval) -> Data {
        _ = reachedEndOfFile.wait(timeout: .now() + timeout)
        pipe.fileHandleForReading.readabilityHandler = nil
        return lock.withLock { buffer }
    }
}
