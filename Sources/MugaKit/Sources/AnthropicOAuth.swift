import Foundation

/// Server-reported Claude usage, via the OAuth credential Claude Code already holds.
///
/// # Read this before enabling
///
/// Anthropic's February 2026 policy update prohibits third-party use of subscription
/// (Free/Pro/Max) OAuth credentials outside Claude Code and claude.ai. This client reads the
/// Keychain item Claude Code stores and calls an undocumented endpoint with it. That is exactly
/// the pattern the policy addresses.
///
/// It therefore exists behind an explicit, off-by-default opt-in with the risk stated in plain
/// language in the UI, and is isolated in this one file so it can be removed in a single commit
/// if Anthropic clamps down. Muga is fully useful without it — everything else reads only local
/// files the user's own tools wrote.
///
/// What it buys: the *exact* percentages and reset times `/usage` prints, including the separate
/// weekly Opus allowance, rather than figures inferred from local burn. Values it returns are
/// tagged `.reported`; everything else in the app is `.estimated`.
public struct AnthropicOAuth: Sendable {

    public enum Failure: Error, Sendable, Equatable {
        case noCredential
        case credentialUnreadable
        case expired
        case http(Int)
        case malformed
        case transport(String)

        public var userMessage: String {
            switch self {
            case .noCredential:
                "No Claude Code credential found. Sign in with Claude Code first."
            case .credentialUnreadable:
                "macOS denied access to the Claude Code credential."
            case .expired:
                "The Claude Code credential has expired. Run Claude Code once to refresh it."
            case .http(401), .http(403):
                "Anthropic rejected the credential. Exact figures are unavailable."
            case let .http(code):
                "Anthropic returned HTTP \(code)."
            case .malformed:
                "Anthropic's response was not in the expected shape."
            case let .transport(message):
                message
            }
        }
    }

    /// Keychain service Claude Code writes its OAuth credential under.
    public static let keychainService = "Claude Code-credentials"
    static let usageURL = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    /// Beta header the OAuth surface requires.
    static let betaHeader = "oauth-2025-04-20"

    public init() {}

    /// A single window as the service reports it.
    public struct ReportedWindow: Sendable, Hashable {
        public let utilization: Double   // 0...1
        public let resetsAt: Date?
    }

    public struct Report: Sendable, Hashable {
        public var session: ReportedWindow?
        public var weekly: ReportedWindow?
        public var weeklyOpus: ReportedWindow?
    }

    /// Fetches the report. Runs off the caller's actor: this does Keychain and network work.
    @concurrent
    public func fetch() async throws(Failure) -> Report {
        let token = try Self.readToken()

        var request = URLRequest(url: Self.usageURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 12
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.betaHeader, forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw Failure.transport(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else { throw Failure.malformed }
        guard (200...299).contains(http.statusCode) else { throw Failure.http(http.statusCode) }

        return try Self.parse(data)
    }

    /// Parses the usage payload.
    ///
    /// Deliberately tolerant: this endpoint is undocumented and its shape can change without
    /// notice. Unknown keys are ignored, and a window that is missing simply comes back nil
    /// rather than failing the whole read — a partial answer still beats none.
    static func parse(_ data: Data) throws(Failure) -> Report {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure.malformed
        }

        func window(_ keys: [String]) -> ReportedWindow? {
            for key in keys {
                guard let raw = root[key] as? [String: Any] else { continue }
                // Utilization has been seen both as 0-100 and as a "utilization" fraction.
                let value = (raw["utilization"] as? Double)
                    ?? (raw["used_percent"] as? Double)
                    ?? (raw["utilization"] as? Int).map(Double.init)
                guard let value else { continue }
                let fraction = value > 1.5 ? value / 100 : value

                let reset = (raw["resets_at"] as? String).flatMap(TranscriptRecord.parseDate)
                    ?? (raw["reset_at"] as? String).flatMap(TranscriptRecord.parseDate)
                    ?? (raw["resets_in_seconds"] as? Double).map { Date().addingTimeInterval($0) }
                return ReportedWindow(utilization: fraction, resetsAt: reset)
            }
            return nil
        }

        let report = Report(
            session:    window(["five_hour", "fiveHour", "session"]),
            weekly:     window(["seven_day", "sevenDay", "weekly"]),
            weeklyOpus: window(["seven_day_opus", "sevenDayOpus", "weekly_opus"]))

        guard report.session != nil || report.weekly != nil || report.weeklyOpus != nil else {
            throw Failure.malformed
        }
        return report
    }

    /// Reads the OAuth access token out of the Keychain.
    ///
    /// Reading another application's Keychain item triggers a one-time macOS consent prompt.
    /// That prompt is a feature here, not an obstacle: the user is told plainly, by the system,
    /// that this app wants a credential belonging to something else.
    static func readToken() throws(Failure) -> String {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: keychainService,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)

        switch status {
        case errSecSuccess: break
        case errSecItemNotFound: throw Failure.noCredential
        default: throw Failure.credentialUnreadable
        }

        guard let data = item as? Data else { throw Failure.credentialUnreadable }

        // Claude Code stores a JSON blob, not a bare token.
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let container = (object["claudeAiOauth"] as? [String: Any]) ?? object
            if let expiry = container["expiresAt"] as? Double {
                // Stored in milliseconds.
                let expires = Date(timeIntervalSince1970: expiry / 1000)
                if expires < Date() { throw Failure.expired }
            }
            if let token = container["accessToken"] as? String, !token.isEmpty { return token }
            if let token = container["access_token"] as? String, !token.isEmpty { return token }
            throw Failure.credentialUnreadable
        }

        guard let bare = String(data: data, encoding: .utf8), !bare.isEmpty else {
            throw Failure.credentialUnreadable
        }
        return bare
    }
}
