import Foundation

/// Authoritative usage, published by Claude Code itself.
///
/// # Why this exists
///
/// Every local estimate of "percent of limit used" is a guess, because Anthropic does not
/// publish plan ceilings. Reverse-engineering the CLI turned up something far better: the
/// **statusline payload already carries the CLI's own parsed rate-limit figures**, which it gets
/// from `anthropic-ratelimit-unified-*` response headers on every turn.
///
/// The payload's shape (confirmed in the 2.1.250 binary):
///
/// ```
/// rate_limits?: {                 // subscribers only, present after the first API response
///   five_hour?: { used_percentage, resets_at },
///   seven_day?: { used_percentage, resets_at }
/// },
/// context_window: {
///   total_input_tokens, total_output_tokens, context_window_size,
///   current_usage: { input_tokens, output_tokens,
///                    cache_creation_input_tokens, cache_read_input_tokens } | null,
///   used_percentage, remaining_percentage
/// },
/// model: { id, display_name }, session_id, version, effort?: { level }, ...
/// ```
///
/// A statusline command is a documented, first-party extension point, so reading this involves
/// no credential, no undocumented endpoint, and no terms-of-service exposure — and the numbers
/// are exactly the ones `/usage` prints. It is strictly better than the estimator on every axis.
public struct StatuslineReading: Codable, Sendable, Hashable {
    public var sessionFivePercent: Double?
    public var sessionResetsAt: Date?
    public var weeklyPercent: Double?
    public var weeklyResetsAt: Date?

    /// Live context-window pressure for the running session — another figure no tracker shows.
    public var contextUsedPercent: Double?
    public var contextWindowSize: Int?

    public var modelID: String?
    public var sessionID: String?
    public var effort: String?
    public var capturedAt: Date

    public init(capturedAt: Date = .now) { self.capturedAt = capturedAt }

    /// The reading is only meaningful while Claude Code is actually running. Beyond this it is
    /// stale and the app falls back to local derivation rather than showing an old number as
    /// though it were current.
    public static let freshness: TimeInterval = 6 * 60

    public var isFresh: Bool { Date().timeIntervalSince(capturedAt) < Self.freshness }

    /// Where the helper writes and the app reads.
    public static var fileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/Muga/statusline.json")
    }

    public static func load(from url: URL = fileURL) -> StatuslineReading? {
        guard let data = try? Data(contentsOf: url),
              let reading = try? JSONDecoder().decode(StatuslineReading.self, from: data)
        else { return nil }
        return reading
    }

    /// Parses one statusline payload.
    ///
    /// Every field is optional by design. `rate_limits` is absent entirely for API-key users and
    /// for subscribers until the first API response of a session, so its absence is the normal
    /// case rather than an error.
    public static func parse(payload: Data) -> StatuslineReading? {
        guard let root = try? JSONSerialization.jsonObject(with: payload) as? [String: Any]
        else { return nil }

        var out = StatuslineReading()

        func percent(_ any: Any?) -> Double? {
            let raw: Double? = (any as? Double) ?? (any as? Int).map(Double.init)
            guard let raw else { return nil }
            // Reported as 0-100; normalise to a fraction.
            return raw > 1.5 ? raw / 100 : raw
        }

        if let limits = root["rate_limits"] as? [String: Any] {
            if let five = limits["five_hour"] as? [String: Any] {
                out.sessionFivePercent = percent(five["used_percentage"])
                out.sessionResetsAt = resetDate(five["resets_at"])
            }
            if let seven = limits["seven_day"] as? [String: Any] {
                out.weeklyPercent = percent(seven["used_percentage"])
                out.weeklyResetsAt = resetDate(seven["resets_at"])
            }
        }

        if let ctx = root["context_window"] as? [String: Any] {
            out.contextUsedPercent = percent(ctx["used_percentage"])
            out.contextWindowSize = (ctx["context_window_size"] as? Int)
        }

        out.modelID = (root["model"] as? [String: Any])?["id"] as? String
        out.sessionID = root["session_id"] as? String
        out.effort = (root["effort"] as? [String: Any])?["level"] as? String

        // A payload with nothing usable is not worth persisting.
        guard out.sessionFivePercent != nil || out.contextUsedPercent != nil else { return nil }
        return out
    }

    /// `resets_at` arrives as Unix seconds, per the header contract.
    static func resetDate(_ any: Any?) -> Date? {
        if let seconds = any as? Double { return Date(timeIntervalSince1970: seconds) }
        if let seconds = any as? Int { return Date(timeIntervalSince1970: Double(seconds)) }
        if let text = any as? String {
            if let seconds = Double(text) { return Date(timeIntervalSince1970: seconds) }
            return TranscriptRecord.parseDate(text)
        }
        return nil
    }

    /// Writes atomically: the app may read this file at any moment, and a half-written JSON
    /// would be parsed as garbage.
    public func write(to url: URL = fileURL) {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
