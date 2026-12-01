import Foundation
import Testing
@testable import QuotaKit

private let later = Date(timeIntervalSince1970: 1_796_100_000)

private func group(
    weekly: Double? = 0.8,
    weeklyDisabled: Bool = false,
    session: Double? = 1,
    sessionDisabled: Bool = false,
    sessionReset: Date? = nil,
    detail: String = "Models within this group: Gemini 4 Neon, Gemini 3.8 Flash"
) -> QuotaGroup {
    QuotaGroup(name: "Gemini Models", detail: detail, buckets: [
        QuotaBucket(id: "w", name: "Weekly", detail: "", window: .weekly,
                    remainingFraction: weekly, resetTime: later, isDisabled: weeklyDisabled),
        QuotaBucket(id: "s", name: "Five Hour", detail: "", window: .fiveHour,
                    remainingFraction: session, resetTime: sessionReset, isDisabled: sessionDisabled),
    ])
}

/// Output of `antigravity models` captured on 2026-11-30.
private let modelsOutput = """
Fetching available models...
gemini-4-neon-high\tGemini 4 Neon (High)
gemini-4-neon-low\tGemini 4 Neon (Low)
gemini-4-hydrogen-low\tGemini 4 Hydrogen (Low)
gemini-pro-orchestrator\tOrchestrator (Carbon)
gemini-3.8-flash-high\tGemini 3.8 Flash (High)
gemini-3.8-flash-medium\tGemini 3.8 Flash (Medium)
gemini-3.8-flash-low\tGemini 3.8 Flash (Low)
claude-opus-5-5-low\tClaude Opus 5.5 (Low)
claude-sonnet-5-5-low\tClaude Sonnet 5.5 (Low)
gpt-oss-120b-medium\tGPT-OSS 120B (Medium)
"""

@Suite("SessionAutoStart")
struct SessionAutoStartTests {
    @Test("starts an untouched session window while weekly quota remains")
    func startsIdleWindow() {
        #expect(SessionAutoStart.shouldStart(group()))
    }

    @Test("never starts when it could spend credits, the window already runs, or data is missing", arguments: [
        group(weekly: 0),
        group(weekly: nil),
        group(weeklyDisabled: true),
        group(session: 0.99),
        group(session: nil),
        group(sessionDisabled: true),
        group(sessionReset: later),
    ])
    func refusesUnsafeOrUselessStarts(group: QuotaGroup) {
        #expect(!SessionAutoStart.shouldStart(group))
    }

    @Test("never starts without both windows")
    func needsBothWindows() {
        let weeklyOnly = QuotaGroup(name: "G", detail: "", buckets: [group().buckets[0]])

        #expect(!SessionAutoStart.shouldStart(weeklyOnly))
    }

    @Test("sees a started window as a reset time on the session bucket")
    func detectsStartedWindow() {
        #expect(SessionAutoStart.windowStarted(group(sessionReset: later)))
        #expect(!SessionAutoStart.windowStarted(group()))
    }

    @Test("does not auto-start on the real live data, where weekly is exhausted")
    func liveDataIsSafe() throws {
        let url = try #require(Bundle.module.url(forResource: "quota-live", withExtension: "json", subdirectory: "Fixtures"))
        let report = try QuotaDecoder.decodeReport(from: Data(contentsOf: url))

        #expect(report.groups.allSatisfy { !SessionAutoStart.shouldStart($0) })
    }
}

@Suite("ModelCatalog")
struct ModelCatalogTests {
    @Test("parses tab-separated lines and skips the header")
    func parses() {
        let models = ModelCatalog.parse(modelsOutput)

        #expect(models.count == 10)
        #expect(models.first == ModelInfo(id: "gemini-4-neon-high", displayName: "Gemini 4 Neon (High)"))
    }

    @Test("picks the cheapest model that the group lists", arguments: [
        ("Models within this group: Gemini 4 Neon, Gemini 4 Hydrogen, Gemini 3.8 Flash", "gemini-3.8-flash-low"),
        ("Models within this group: Claude Opus 5.5, Claude Sonnet 5.5, GPT-OSS 120B", "gpt-oss-120b-medium"),
        ("Models within this group: Claude Opus 5.5, Claude Sonnet 5.5", "claude-sonnet-5-5-low"),
    ])
    func picksCheapest(detail: String, expected: String) {
        let model = ModelCatalog.cheapestModel(for: group(detail: detail), in: ModelCatalog.parse(modelsOutput))

        #expect(model?.id == expected)
    }

    @Test("returns nothing when no listed model belongs to the group")
    func noMatch() {
        let model = ModelCatalog.cheapestModel(for: group(detail: "Models within this group: Unknown"), in: ModelCatalog.parse(modelsOutput))

        #expect(model == nil)
    }
}

@Suite("Prompt result")
struct PromptResultTests {
    @Test("reads the total tokens of a successful turn")
    func readsTokens() throws {
        let data = Data(#"{"status":"SUCCESS","response":"OK","usage":{"input_tokens":12,"output_tokens":1,"total_tokens":13}}"#.utf8)

        #expect(try QuotaDecoder.decodePromptTokens(from: data) == 13)
    }

    @Test("returns nil when the CLI reports no usage")
    func missingUsageIsUnknown() throws {
        let data = Data(#"{"status":"SUCCESS","response":"OK"}"#.utf8)

        #expect(try QuotaDecoder.decodePromptTokens(from: data) == nil)
    }

    @Test("reports a failed turn")
    func rejectsFailure() {
        let data = Data(#"{"status":"ERROR","response":"quota exhausted"}"#.utf8)

        #expect(throws: QuotaDecodingError.commandFailed(status: "ERROR", message: "quota exhausted")) {
            try QuotaDecoder.decodePromptTokens(from: data)
        }
    }
}
