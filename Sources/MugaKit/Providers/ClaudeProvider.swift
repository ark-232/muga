import Foundation

/// Produces a `UsageSnapshot` for Claude Code from sanctioned local sources.
///
/// This is the default path: it reads only files Claude Code writes into the user's own home
/// directory. It never touches the Keychain and never calls a private endpoint, so it carries
/// no terms-of-service exposure. The cost is that "percent of limit" is inferred rather than
/// reported, which the `Confidence` on every window states plainly.
public struct ClaudeProvider: Sendable {
    public let store: TranscriptStore
    public let pricing: PricingTable
    public var estimator: LimitEstimator

    public init(store: TranscriptStore = TranscriptStore(),
                pricing: PricingTable = .bundled(),
                estimator: LimitEstimator = LimitEstimator()) {
        self.store = store
        self.pricing = pricing
        self.estimator = estimator
    }

    /// A session is considered live if a turn landed within this window. Beyond it the pill
    /// goes quiet rather than animating a stale number.
    public static let idleThreshold: TimeInterval = 5 * 60

    /// Reads the corpus and builds a snapshot.
    ///
    /// Marked `@concurrent` so it runs off the caller's actor: this walks hundreds of megabytes
    /// and must never execute on the main actor, where it would stall the UI for seconds.
    @concurrent
    public func snapshot(lookback: TimeInterval = 7 * 24 * 3600) async -> UsageSnapshot {
        let since = Date().addingTimeInterval(-lookback)
        let files = store.discover(modifiedSince: since.addingTimeInterval(-86_400))
        let records = store.records(files: files, since: since)

        guard !records.isEmpty else {
            return UsageSnapshot(provider: .claude, isActive: false)
        }

        // Per-model rollup, priced.
        var byModel: [String: TokenCounts] = [:]
        var subagent = TokenCounts.zero
        for r in records {
            byModel[r.modelID, default: .zero] += r.tokens
            if r.isSubagent { subagent += r.tokens }
        }
        let models = byModel
            .map { ModelUsage(modelID: $0.key, tokens: $0.value,
                              costUSD: pricing.cost(of: $0.value, model: $0.key)) }
            .sorted { $0.tokens.total > $1.tokens.total }

        // Session blocks, and a ceiling learned from completed ones.
        let priced = records.map {
            (date: $0.timestamp,
             tokens: $0.tokens,
             cost: pricing.cost(of: $0.tokens, model: $0.modelID))
        }
        let blocks = SessionBlocks.build(from: priced)
        var est = estimator
        est.learn(from: blocks)

        let active = SessionBlocks.active(in: blocks)
        var windows = [est.window(for: active)]

        // Weekly rolls, against the same learned scale times the number of sessions a week
        // plausibly holds. Still an estimate, still labelled as one.
        let weekTokens = records.reduce(into: TokenCounts.zero) { $0 += $1.tokens }
        // A week nominally holds ~14 five-hour windows; 12 allows for the fact that nobody
        // works every one of them. Same weighted basis as the session gauge.
        let weeklyCeiling = Double(est.learnedCeiling) * 12
        windows.append(UsageWindow(kind: .weekly,
                                   utilization: min(Double(weekTokens.billableWeight) / weeklyCeiling, 1.5),
                                   resetsAt: nextWeeklyReset(),
                                   confidence: .estimated))

        // Opus carries its own weekly allowance, so it gets its own bar.
        let opusTokens = records
            .filter { ModelNaming.isOpusClass($0.modelID) }
            .reduce(into: TokenCounts.zero) { $0 += $1.tokens }
        if opusTokens.total > 0 {
            windows.append(UsageWindow(kind: .weeklyOpus,
                                       utilization: min(Double(opusTokens.billableWeight) / weeklyCeiling, 1.5),
                                       resetsAt: nextWeeklyReset(),
                                       confidence: .estimated))
        }

        let lastActivity = records.last?.timestamp ?? .distantPast
        let live = Date().timeIntervalSince(lastActivity) < Self.idleThreshold

        return UsageSnapshot(provider: .claude,
                             windows: windows,
                             models: models,
                             capturedAt: .now,
                             subagentTokens: subagent,
                             isActive: live)
    }

    /// Anthropic's weekly windows roll at midnight local time; without the OAuth path we can
    /// only offer the upcoming boundary, which is why the value is tagged estimated.
    private func nextWeeklyReset() -> Date? {
        let cal = Calendar.current
        return cal.nextDate(after: .now,
                            matching: DateComponents(hour: 0, minute: 0),
                            matchingPolicy: .nextTime)
    }
}
