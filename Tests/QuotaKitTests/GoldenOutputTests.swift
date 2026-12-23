import Foundation
import Testing
@testable import QuotaKit

/// The expected files are shared with the Rust port (`desktop/src-tauri/src/core/golden.rs`):
/// both suites must keep the same format.
@Suite("Golden output")
struct GoldenOutputTests {
    @Test("matches the expected report shared with the Rust port", arguments: ["quota-live", "quota-partial"])
    func matchesExpectedReport(name: String) throws {
        let built = try Golden(QuotaDecoder.decodeReport(from: fixture(name)))
        let expected = try JSONDecoder().decode(Golden.self, from: expectedFixture(name))

        #expect(built == expected)
    }

    @Test("matches the expected credits shared with the Rust port")
    func matchesExpectedCredits() throws {
        let built = try GoldenCredits(QuotaDecoder.decodeCredits(from: fixture("credits")))
        let expected = try JSONDecoder().decode(GoldenCredits.self, from: expectedFixture("credits"))

        #expect(built == expected)
    }
}

private func fixture(_ name: String) throws -> Data {
    try resource(name, in: "Fixtures")
}

private func expectedFixture(_ name: String) throws -> Data {
    try resource("\(name).expected", in: "Fixtures/expected")
}

private func resource(_ name: String, in subdirectory: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: subdirectory))
    return try Data(contentsOf: url)
}

private struct Golden: Equatable, Decodable {
    let summary: String
    let groups: [Group]
    let mostConstrained: String?
    let headline: [String: String?]

    struct Group: Equatable, Decodable {
        let name: String
        let detail: String
        let buckets: [Bucket]
    }

    struct Bucket: Equatable, Decodable {
        let id: String
        let name: String
        let detail: String
        let window: String
        let remainingFraction: Double?
        let remainingPercent: Int?
        /// Seconds since 1970.
        let resetTime: Double?
        let isDisabled: Bool
    }

    init(_ report: QuotaReport) {
        summary = report.summary
        groups = report.groups.map { group in
            Group(name: group.name, detail: group.detail, buckets: group.buckets.map(Bucket.init))
        }
        mostConstrained = QuotaBucket.mostConstrained(in: report.groups.flatMap(\.buckets))?.id

        let groupNames: [String?] = [nil] + report.groups.map(\.name)
        let windows: [QuotaWindow?] = [nil, .weekly, .fiveHour]
        var headline: [String: String?] = [:]
        for groupName in groupNames {
            for window in windows {
                let key = "\(groupName ?? "*")|\(window.map(rawValue(of:)) ?? "*")"
                headline.updateValue(report.headlineBucket(groupName: groupName, window: window)?.id, forKey: key)
            }
        }
        self.headline = headline
    }
}

extension Golden.Bucket {
    fileprivate init(_ bucket: QuotaBucket) {
        self.init(
            id: bucket.id,
            name: bucket.name,
            detail: bucket.detail,
            window: rawValue(of: bucket.window),
            remainingFraction: bucket.remainingFraction,
            remainingPercent: bucket.remainingPercent,
            resetTime: bucket.resetTime?.timeIntervalSince1970,
            isDisabled: bucket.isDisabled
        )
    }
}

private struct GoldenCredits: Equatable, Decodable {
    let remaining: Double
    let upgradeURL: String?

    init(_ credits: Credits) {
        remaining = credits.remaining
        upgradeURL = credits.upgradeURL?.absoluteString
    }
}

private func rawValue(of window: QuotaWindow) -> String {
    switch window {
    case .weekly: "weekly"
    case .fiveHour: "5h"
    case .other(let raw): raw
    }
}
