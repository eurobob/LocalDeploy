//
//  SourceFetcher.swift
//  SideStoreVision
//
//  Fetches + decodes a SideStore source feed. Lives outside AltStoreCore
//  for now so the visionOS target builds standalone. The expected schema is
//  the same apps-v2.json layout AltStore parses today.
//

import Foundation

@Observable
final class SourceFetcher {
    enum Phase: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    let url: URL
    private(set) var source: Source?
    private(set) var phase: Phase = .idle

    init(url: URL = URL(string: "https://sidestore.io/apps-v2.json/")!) {
        self.url = url
    }

    func load() async {
        phase = .loading
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                phase = .failed("Server responded \(http.statusCode)")
                return
            }

            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .custom(Self.decodePermissiveDate)
            let decoded = try decoder.decode(Source.self, from: data)
            self.source = decoded
            self.phase = .loaded
        } catch let DecodingError.dataCorrupted(ctx) {
            phase = .failed("Bad JSON: \(ctx.debugDescription)")
        } catch let DecodingError.keyNotFound(key, ctx) {
            phase = .failed("Missing key \(key.stringValue): \(ctx.debugDescription)")
        } catch let DecodingError.typeMismatch(type, ctx) {
            phase = .failed("Type mismatch \(type): \(ctx.debugDescription)")
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// The SideStore source feed contains four loosely-related date encodings:
    ///   strict ISO8601 (`2025-07-01T01:20:17Z`),
    ///   non-zero-padded month/day (`2025-4-09T05:11:28Z`),
    ///   non-zero-padded timezone offset (`2023-07-27T06:00:00-5:00`), and
    ///   date-only (`2022-12-11`).
    /// `JSONDecoder.dateDecodingStrategy = .iso8601` rejects all but the first,
    /// so this normalizes the string and tries each plausible format in turn.
    private static func decodePermissiveDate(_ decoder: Decoder) throws -> Date {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        if let date = parseDate(raw) { return date }
        let context = DecodingError.Context(
            codingPath: decoder.codingPath,
            debugDescription: "Date string '\(raw)' did not match any known format"
        )
        throw DecodingError.dataCorrupted(context)
    }

    private static func parseDate(_ raw: String) -> Date? {
        if let date = isoFractional.date(from: raw) { return date }
        if let date = isoStrict.date(from: raw) { return date }

        let normalized = normalizeLooseISO(raw)
        if normalized != raw, let date = isoStrict.date(from: normalized) { return date }

        for fmt in fallbackFormatters {
            if let date = fmt.date(from: raw) { return date }
            if normalized != raw, let date = fmt.date(from: normalized) { return date }
        }
        return nil
    }

    /// Pad single-digit month, day, hour, minute, and timezone-offset components.
    private static func normalizeLooseISO(_ raw: String) -> String {
        var out = raw
        // year-month-day with single-digit month or day: "2025-4-09" -> "2025-04-09".
        out = out.replacingOccurrences(
            of: #"(\d{4})-(\d)-(\d{2})"#, with: "$1-0$2-$3", options: .regularExpression)
        out = out.replacingOccurrences(
            of: #"(\d{4})-(\d{2})-(\d)\b"#, with: "$1-$2-0$3", options: .regularExpression)
        // single-digit timezone: "-5:00" -> "-05:00".
        out = out.replacingOccurrences(
            of: #"([+-])(\d):(\d{2})"#, with: "$10$2:$3", options: .regularExpression)
        return out
    }

    private static let isoStrict: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let fallbackFormatters: [DateFormatter] = {
        let formats = [
            "yyyy-MM-dd'T'HH:mm:ssZZZZZ",
            "yyyy-MM-dd'T'HH:mm:ssXXX",
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd",
        ]
        return formats.map { format in
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(secondsFromGMT: 0)
            f.dateFormat = format
            return f
        }
    }()
}
