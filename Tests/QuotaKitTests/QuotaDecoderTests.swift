import Foundation
import Testing
@testable import QuotaKit

private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

private func json(_ text: String) -> Data { Data(text.utf8) }

@Suite("QuotaDecoder")
struct QuotaDecoderTests {
    @Test("decodes the live CLI output with exhausted and disabled buckets")
    func decodesLiveOutput() throws {
        let report = try QuotaDecoder.decodeReport(from: fixture("quota-live"))

        #expect(report.groups.map(\.name) == ["Gemini Models", "Claude and GPT models"])
        let gemini = try #require(report.groups.first)
        let weekly = try #require(gemini.buckets.first { $0.window == .weekly })
        #expect(weekly.remainingPercent == 0)
        #expect(weekly.isDisabled == false)
        #expect(weekly.resetTime == Date(timeIntervalSince1970: 1_796_294_757))

        let fiveHour = try #require(gemini.buckets.first { $0.window == .fiveHour })
        #expect(fiveHour.isDisabled)
        #expect(fiveHour.resetTime == nil)
    }

    @Test("ignores disabled buckets when picking the limiting bucket")
    func limitingBucketSkipsDisabled() throws {
        let report = try QuotaDecoder.decodeReport(from: fixture("quota-live"))
        let thirdParty = try #require(report.groups.last)

        #expect(QuotaBucket.mostConstrained(in: thirdParty.buckets)?.id == "3p-weekly")
    }

    @Test("decodes partial fractions, fractional-second dates, missing optionals and unknown fields")
    func decodesPartialOutput() throws {
        let report = try QuotaDecoder.decodeReport(from: fixture("quota-partial"))
        let gemini = try #require(report.groups.first)
        let fiveHour = try #require(gemini.buckets.first { $0.id == "gemini-5h" })

        #expect(fiveHour.remainingPercent == 33)
        #expect(fiveHour.detail.isEmpty)
        #expect(fiveHour.resetTime == Date(timeIntervalSince1970: 1_796_080_530.25))
        #expect(QuotaBucket.mostConstrained(in: gemini.buckets)?.id == "gemini-5h")

        let thirdParty = try #require(report.groups.last)
        #expect(thirdParty.detail.isEmpty)
        #expect(thirdParty.buckets[0].remainingPercent == 99)
        let daily = thirdParty.buckets[1]
        #expect(daily.window == .other("daily"))
        #expect(daily.resetTime == nil)
    }

    @Test("keeps a missing fraction unknown so it never reads as exhausted")
    func missingFractionIsUnknown() throws {
        let report = try QuotaDecoder.decodeReport(from: fixture("quota-partial"))
        let thirdParty = try #require(report.groups.last)
        let daily = thirdParty.buckets[1]

        #expect(daily.remainingFraction == nil)
        #expect(daily.remainingPercent == nil)
        #expect(QuotaBucket.mostConstrained(in: thirdParty.buckets)?.id == "3p-weekly")
    }

    @Test("picks the most constrained bucket across all groups for the headline")
    func reportLimitingBucketSpansGroups() throws {
        let partial = try QuotaDecoder.decodeReport(from: fixture("quota-partial"))
        let live = try QuotaDecoder.decodeReport(from: fixture("quota-live"))

        #expect(QuotaBucket.mostConstrained(in: partial.groups.flatMap(\.buckets))?.id == "gemini-5h")
        #expect(QuotaBucket.mostConstrained(in: live.groups.flatMap(\.buckets))?.remainingPercent == 0)
    }

    @Test("reports a non-success status as a command failure, never as zero quota")
    func rejectsFailedStatus() {
        let data = json(#"{"status":"ERROR","response":"no quota summary is available for this account\n"}"#)

        #expect(throws: QuotaDecodingError.commandFailed(
            status: "ERROR",
            message: "no quota summary is available for this account"
        )) {
            try QuotaDecoder.decodeReport(from: data)
        }
    }

    @Test("reports a success without command data as missing data")
    func rejectsMissingData() {
        let data = json(#"{"status":"SUCCESS","response":"nothing here","command":{"name":"usage"}}"#)

        #expect(throws: QuotaDecodingError.missingData(message: "nothing here")) {
            try QuotaDecoder.decodeReport(from: data)
        }
    }

    @Test("rejects malformed JSON and invalid dates")
    func rejectsMalformed() {
        let badDate = json(#"{"status":"SUCCESS","command":{"data":{"groups":[{"name":"G","buckets":[{"id":"b","name":"B","window":"weekly","reset_time":"tomorrow"}]}]}}}"#)

        for data in [json("not json"), json(""), badDate] {
            #expect {
                try QuotaDecoder.decodeReport(from: data)
            } throws: { error in
                if case QuotaDecodingError.malformed = error { return true }
                return false
            }
        }
    }

    @Test("decodes credits")
    func decodesCredits() throws {
        let credits = try QuotaDecoder.decodeCredits(from: fixture("credits"))

        #expect(credits.remaining == 0)
        #expect(credits.upgradeURL == URL(string: "https://antigravity.google/g1-upgrade"))
    }

    @Test("clamps out-of-range fractions when computing percent", arguments: [
        (-0.5, 0), (0.0, 0), (0.005, 0), (0.8915457725524902, 89), (1.0, 100), (1.7, 100),
    ])
    func clampsPercent(fraction: Double, expected: Int) {
        let bucket = QuotaBucket(
            id: "b", name: "B", detail: "", window: .weekly,
            remainingFraction: fraction, resetTime: nil, isDisabled: false
        )

        #expect(bucket.remainingPercent == expected)
    }
}
