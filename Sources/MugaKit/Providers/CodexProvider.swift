import Foundation

/// Produces a `UsageSnapshot` for OpenAI Codex from sanctioned local sources.
///
/// Reads only the rollout transcripts Codex writes under `~/.codex/sessions`. It deliberately
/// does **not** read `~/.codex/auth.json`, which holds the user's ChatGPT credentials: scraping
/// another product's stored tokens is the same pattern Anthropic's February 2026 policy update
/// prohibits, and there is no reason to do it here.
///
/// Codex reports its own rate-limit percentages when the CLI is recent enough, so unlike Claude
/// these figures can arrive already `.reported` rather than estimated.
public struct CodexProvider: Sendable {
    public let sessionsRoot: URL
    public let pricing: PricingTable

    public init(sessionsRoot: URL? = nil, pricing: PricingTable = .bundled()) {
        self.sessionsRoot = sessionsRoot ?? FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".codex/sessions", directoryHint: .isDirectory)
        self.pricing = pricing
    }

    public static let idleThreshold: TimeInterval = 5 * 60

    /// One `token_count` event out of a rollout transcript.
    struct TokenEvent {
        var timestamp: Date
        var totalTokens: Int
        var input: Int
        var cachedInput: Int
        var output: Int
        var reasoning: Int
        /// Percent 0...100 as reported by the service, when present.
        var primaryUsedPercent: Double?
        var secondaryUsedPercent: Double?
        var primaryResetsAt: Date?
        var secondaryResetsAt: Date?
    }

    @concurrent
    public func snapshot(lookback: TimeInterval = 7 * 24 * 3600) async -> UsageSnapshot {
        let since = Date().addingTimeInterval(-lookback)
        let files = discover(modifiedSince: since.addingTimeInterval(-86_400))
        guard !files.isEmpty else { return UsageSnapshot(provider: .codex, isActive: false) }

        var events: [TokenEvent] = []
        var modelIDs: [String] = []

        for url in files {
            guard let reader = try? LineReader(url: url) else { continue }
            while let line = try? reader.next() {
                guard let obj = try? JSONSerialization.jsonObject(with: line),
                      let rec = obj as? [String: Any] else { continue }
                if let model = Self.model(in: rec) { modelIDs.append(model) }
                if let ev = Self.tokenEvent(in: rec), ev.timestamp >= since {
                    events.append(ev)
                }
            }
        }

        guard let latest = events.max(by: { $0.timestamp < $1.timestamp }) else {
            return UsageSnapshot(provider: .codex, isActive: false)
        }

        // `total_token_usage` is cumulative for the session, so the newest event already holds
        // the session total. Summing every event would multiply-count the whole conversation.
        //
        // Codex has the same staleness pathology as Claude Code, in a different place: on real
        // recorded sessions the component fields are all zero while `total_tokens` is populated
        // (observed 0/0/0/0 against a total of 73,754). When that happens the split is unknown,
        // so the whole amount is attributed to input rather than silently reporting zero usage.
        // Guessing a split would fabricate a cost breakdown that never existed.
        let componentSum = latest.input + latest.output + latest.cachedInput
        let tokens: TokenCounts
        if componentSum == 0 && latest.totalTokens > 0 {
            tokens = TokenCounts(input: latest.totalTokens)
        } else {
            tokens = TokenCounts(
                input: max(0, latest.input - latest.cachedInput),
                output: latest.output,
                cacheCreation: 0,
                cacheRead: latest.cachedInput,
                thinking: latest.reasoning
            )
        }

        let modelID = modelIDs.last ?? "gpt-5.1-codex"
        let model = ModelUsage(modelID: modelID,
                               tokens: tokens,
                               costUSD: pricing.cost(of: tokens, model: modelID))

        var windows: [UsageWindow] = []
        // Server-reported percentages when the CLI supplies them. These are genuinely
        // `.reported`, so the ring draws a solid track rather than a dashed one.
        if let pct = latest.primaryUsedPercent {
            windows.append(UsageWindow(kind: .session,
                                       utilization: pct / 100,
                                       resetsAt: latest.primaryResetsAt,
                                       confidence: .reported))
        }
        if let pct = latest.secondaryUsedPercent {
            windows.append(UsageWindow(kind: .weekly,
                                       utilization: pct / 100,
                                       resetsAt: latest.secondaryResetsAt,
                                       confidence: .reported))
        }

        let live = Date().timeIntervalSince(latest.timestamp) < Self.idleThreshold
        return UsageSnapshot(provider: .codex,
                             windows: windows,
                             models: [model],
                             capturedAt: .now,
                             isActive: live)
    }

    public func discover(modifiedSince cutoff: Date) -> [URL] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(
            at: sessionsRoot,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles],
            errorHandler: { _, _ in true }
        ) else { return [] }

        var out: [URL] = []
        for case let url as URL in walker {
            guard url.pathExtension == "jsonl",
                  let v = try? url.resourceValues(forKeys: Set(keys)),
                  v.isRegularFile == true,
                  (v.contentModificationDate ?? .distantPast) >= cutoff
            else { continue }
            out.append(url)
        }
        return out
    }

    /// Extracts a `token_count` event.
    ///
    /// Shape verified against a real rollout file: `{timestamp, type, payload:{info:{...},
    /// rate_limits:{...}}}`. `rate_limits` is frequently **null** — it is only populated by
    /// newer CLI builds and only once the service has reported limits — so every field here is
    /// optional and absence is normal rather than an error.
    static func tokenEvent(in rec: [String: Any]) -> TokenEvent? {
        guard let payload = rec["payload"] as? [String: Any] else { return nil }
        guard let info = payload["info"] as? [String: Any] else { return nil }
        guard let usage = (info["total_token_usage"] as? [String: Any])
                ?? (info["last_token_usage"] as? [String: Any]) else { return nil }

        func int(_ k: String, _ d: [String: Any]) -> Int {
            if let i = d[k] as? Int { return i }
            if let x = d[k] as? Double { return Int(x) }
            return 0
        }

        let ts = (rec["timestamp"] as? String).flatMap(TranscriptRecord.parseDate) ?? .distantPast
        var ev = TokenEvent(timestamp: ts,
                            totalTokens: int("total_tokens", usage),
                            input: int("input_tokens", usage),
                            cachedInput: int("cached_input_tokens", usage),
                            output: int("output_tokens", usage),
                            reasoning: int("reasoning_output_tokens", usage))

        if let limits = payload["rate_limits"] as? [String: Any] {
            if let primary = limits["primary"] as? [String: Any] {
                ev.primaryUsedPercent = primary["used_percent"] as? Double
                ev.primaryResetsAt = resetDate(from: primary, base: ts)
            }
            if let secondary = limits["secondary"] as? [String: Any] {
                ev.secondaryUsedPercent = secondary["used_percent"] as? Double
                ev.secondaryResetsAt = resetDate(from: secondary, base: ts)
            }
        }

        // A record with neither tokens nor limits carries nothing worth keeping.
        guard ev.totalTokens > 0 || ev.primaryUsedPercent != nil else { return nil }
        return ev
    }

    /// Codex expresses resets as seconds remaining from the event, not as an absolute time.
    static func resetDate(from limit: [String: Any], base: Date) -> Date? {
        if let secs = limit["resets_in_seconds"] as? Double { return base.addingTimeInterval(secs) }
        if let secs = limit["resets_in_seconds"] as? Int { return base.addingTimeInterval(Double(secs)) }
        if let s = limit["resets_at"] as? String { return TranscriptRecord.parseDate(s) }
        return nil
    }

    static func model(in rec: [String: Any]) -> String? {
        if let payload = rec["payload"] as? [String: Any] {
            if let m = payload["model"] as? String { return m }
            if let info = payload["info"] as? [String: Any], let m = info["model"] as? String { return m }
        }
        return rec["model"] as? String
    }
}
