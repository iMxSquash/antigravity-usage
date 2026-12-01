import Foundation

public enum QuotaDecodingError: Error, Equatable {
    /// The CLI ran but reported a non-success status, e.g. a signed-out account.
    case commandFailed(status: String, message: String)
    /// The CLI succeeded but returned no structured data for the command.
    case missingData(message: String)
    case malformed(String)
}

/// Decodes the `--output-format json` envelope printed by `antigravity -p "/quota"` and `"/credits"`.
public enum QuotaDecoder {
    private static let successStatus = "SUCCESS"

    public static func decodeReport(from data: Data) throws -> QuotaReport {
        let payload: QuotaPayload = try decodePayload(from: data)
        return QuotaReport(
            summary: payload.description ?? "",
            groups: payload.groups.map { group in
                QuotaGroup(
                    name: group.name,
                    detail: group.description ?? "",
                    buckets: group.buckets.map(makeBucket)
                )
            }
        )
    }

    public static func decodeCredits(from data: Data) throws -> Credits {
        let payload: CreditsPayload = try decodePayload(from: data)
        return Credits(
            remaining: payload.remainingCredits,
            upgradeURL: payload.upgradeUri.flatMap(URL.init(string:))
        )
    }

    /// Total tokens a prompt used, or nil when the CLI does not report usage. An explicit zero means the
    /// turn never reached a model, so it cannot have started a quota window.
    public static func decodePromptTokens(from data: Data) throws -> Int? {
        let envelope: PromptEnvelope
        do {
            envelope = try makeJSONDecoder().decode(PromptEnvelope.self, from: data)
        } catch {
            throw QuotaDecodingError.malformed(String(describing: error))
        }
        guard envelope.status == successStatus else {
            let message = envelope.response?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw QuotaDecodingError.commandFailed(status: envelope.status, message: message)
        }
        return envelope.usage?.totalTokens
    }

    private static func makeBucket(_ bucket: BucketPayload) -> QuotaBucket {
        QuotaBucket(
            id: bucket.id,
            name: bucket.name,
            detail: bucket.description ?? "",
            window: QuotaWindow(rawValue: bucket.window),
            remainingFraction: bucket.remainingFraction,
            resetTime: bucket.resetTime,
            isDisabled: bucket.disabled ?? false
        )
    }

    private static func decodePayload<Payload: Decodable>(from data: Data) throws -> Payload {
        let envelope: Envelope<Payload>
        do {
            envelope = try makeJSONDecoder().decode(Envelope<Payload>.self, from: data)
        } catch {
            throw QuotaDecodingError.malformed(String(describing: error))
        }
        let message = envelope.response?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard envelope.status == successStatus else {
            throw QuotaDecodingError.commandFailed(status: envelope.status, message: message)
        }
        guard let payload = envelope.command?.data else {
            throw QuotaDecodingError.missingData(message: message)
        }
        return payload
    }

    private static func makeJSONDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            guard let date = parseISO8601(raw) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Invalid ISO 8601 date: \(raw)"
                )
            }
            return date
        }
        return decoder
    }

    private static func parseISO8601(_ raw: String) -> Date? {
        if let date = try? Date(raw, strategy: .iso8601) {
            return date
        }
        let withFraction = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        return try? Date(raw, strategy: withFraction)
    }
}

private struct Envelope<Payload: Decodable>: Decodable {
    let status: String
    let response: String?
    let command: Command?

    struct Command: Decodable {
        let data: Payload?
    }
}

private struct PromptEnvelope: Decodable {
    let status: String
    let response: String?
    let usage: Usage?

    struct Usage: Decodable {
        let totalTokens: Int?
    }
}

private struct QuotaPayload: Decodable {
    let description: String?
    let groups: [GroupPayload]
}

private struct GroupPayload: Decodable {
    let name: String
    let description: String?
    let buckets: [BucketPayload]
}

private struct BucketPayload: Decodable {
    let id: String
    let name: String
    let description: String?
    let window: String
    let remainingFraction: Double?
    let resetTime: Date?
    let disabled: Bool?
}

private struct CreditsPayload: Decodable {
    let remainingCredits: Double
    let upgradeUri: String?
}
