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
    public var scale: SessionScale

    public init(store: TranscriptStore = TranscriptStore(),
                pricing: PricingTable = .bundled(),
                scale: SessionScale = SessionScale()) {
        self.store = store
        self.pricing = pricing
        self.scale = scale
    }

    /// A session is considered live if a turn landed within this window. Beyond it the pill
    /// goes quiet rather than animating a stale number.
    public static let idleThreshold: TimeInterval = 5 * 60

    /// Reads the corpus and builds a snapshot.
    ///
    /// Marked `@concurrent` so it runs off the caller's actor: this walks hundreds of megabytes
    /// and must never execute on the main actor, where it would stall the UI for seconds.
    /// Server-reported windows, when the opt-in OAuth path is enabled and succeeds.
    ///
    /// Passed in rather than fetched here so the caller owns the opt-in decision and the error
    /// surface; this provider stays a pure local reader.
    @concurrent
    public func snapshot(lookback: TimeInterval = 7 * 24 * 3600,
                         reported: AnthropicOAuth.Report? = nil) async -> UsageSnapshot {
        let since = Date().addingTimeInterval(-lookback)
        let files = store.discover(modifiedSince: since.addingTimeInterval(-86_400))
        let scan = store.scan(files: files, since: since)
        let records = scan.records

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
             cost: pricing.cost(of: $0.tokens, model: $0.modelID),
             limited: $0.apiErrorStatus == "429")
        }
        let blocks = SessionBlocks.build(from: priced)
        var est = scale
        est.learn(from: blocks)

        let active = SessionBlocks.active(in: blocks)
        var windows = [est.window(for: active)]

        // Weekly rolls, against the same learned scale times the number of sessions a week
        // plausibly holds. Still an estimate, still labelled as one.
        let weekTokens = records.reduce(into: TokenCounts.zero) { $0 += $1.tokens }
        // NO LOCALLY-DERIVED WEEKLY BAR.
        //
        // The previous version used `ceiling * 12` as the weekly denominator. Both halves were
        // guesses: the ceiling is unknowable locally (see SessionScale), and the multiplier had
        // no basis — measured cadence over 51 days was 7.8 five-hour blocks per week, not 12.
        // The result contradicted the session gauge for the very same week. Anthropic's weekly
        // quota is a separate allowance, not a multiple of the 5-hour one, so no local
        // arithmetic can recover it. The weekly bar now appears only when the statusline bridge
        // or the OAuth path supplies a real figure.


        // Claude Code's own parsed figures beat everything else, and cost nothing to get: a
        // statusline command is a first-party extension point, so this involves no credential
        // and no undocumented endpoint. When a fresh reading exists the estimator is bypassed
        // entirely and the windows are marked `.reported`.
        if let live = StatuslineReading.load(), live.isFresh {
            func replace(_ kind: UsageWindow.Kind, _ value: Double?, _ reset: Date?) {
                guard let value else { return }
                let w = UsageWindow(kind: kind, utilization: min(value, 1.0),
                                    resetsAt: reset, confidence: .reported)
                if let i = windows.firstIndex(where: { $0.kind == kind }) { windows[i] = w }
                else { windows.append(w) }
            }
            replace(.session, live.sessionFivePercent, live.sessionResetsAt)
            replace(.weekly, live.weeklyPercent, live.weeklyResetsAt)
        }

        // Server-reported figures replace the inferred ones window for window. Anything the
        // service does not report keeps its estimate, so a partial answer still improves the
        // display rather than blanking it.
        if let reported {
            func override(_ kind: UsageWindow.Kind, _ w: AnthropicOAuth.ReportedWindow?) {
                guard let w else { return }
                let replacement = UsageWindow(kind: kind,
                                              utilization: w.utilization,
                                              resetsAt: w.resetsAt,
                                              confidence: .reported)
                if let i = windows.firstIndex(where: { $0.kind == kind }) {
                    windows[i] = replacement
                } else {
                    windows.append(replacement)
                }
            }
            override(.session, reported.session)
            override(.weekly, reported.weekly)
            override(.weeklyOpus, reported.weeklyOpus)
        }

        let lastActivity = records.last?.timestamp ?? .distantPast
        let live = Date().timeIntervalSince(lastActivity) < Self.idleThreshold

        var snapshot = UsageSnapshot(provider: .claude,
                                     windows: windows,
                                     models: models,
                                     capturedAt: .now,
                                     subagentTokens: subagent,
                                     isActive: live)
        snapshot.insights = InsightBuilder.build(records: records, pricing: pricing,
                                                 toolErrors: scan.toolErrors,
                                                 refusals: scan.refusals,
                                                 sessionStart: active?.start)
        if let live = StatuslineReading.load(), live.isFresh {
            snapshot.insights.contextUsedPercent = live.contextUsedPercent
            snapshot.insights.contextWindowSize = live.contextWindowSize
        }
        return snapshot
    }


}
