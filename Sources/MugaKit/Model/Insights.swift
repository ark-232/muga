import Foundation

/// One attributed slice of spend — a subagent, a skill, a branch, a project.
public struct Attribution: Codable, Sendable, Hashable, Identifiable {
    public let name: String
    public var tokens: TokenCounts
    public var costUSD: Double
    public var turns: Int

    public var id: String { name }

    public init(name: String, tokens: TokenCounts = .zero, costUSD: Double = 0, turns: Int = 0) {
        self.name = name
        self.tokens = tokens
        self.costUSD = costUSD
        self.turns = turns
    }
}

/// Tool usage and how often it went wrong.
public struct ToolStat: Codable, Sendable, Hashable, Identifiable {
    public let name: String
    public var calls: Int
    public var errors: Int

    public var id: String { name }

    /// Clamped to 1. A tool call whose result arrives in a different transcript can still leave
    /// an unmatched failure, and a rate above 100% reads as a bug rather than a signal.
    public var errorRate: Double {
        guard calls > 0 else { return 0 }
        return min(1, Double(errors) / Double(calls))
    }

    public init(name: String, calls: Int = 0, errors: Int = 0) {
        self.name = name
        self.calls = calls
        self.errors = errors
    }
}

/// The analysis layer: everything the raw totals do not tell you.
///
/// Each of these was chosen because a survey of sixteen competing trackers found it absent or
/// near-absent, and because the fields to compute it are already in transcripts nobody reads
/// fully. The expensive part of this product is not showing a percentage — it is this.
public struct Insights: Codable, Sendable, Hashable {

    /// Spend by named subagent (`general-purpose`, `Explore`, `plan-critic`, …).
    ///
    /// Subagents were 62% of all tokens on the corpus this was built against. Every other tool
    /// either ignores them or lumps them into one anonymous bucket.
    public var byAgent: [Attribution] = []

    /// Spend by skill (`dataviz`, `ahots`, `task-triage`, …). Appears in no other tool.
    public var bySkill: [Attribution] = []

    /// Spend by git branch — what a feature actually cost before it merged.
    public var byBranch: [Attribution] = []

    /// Spend by project directory.
    public var byProject: [Attribution] = []

    /// Tool calls and their error rates, worst first.
    public var tools: [ToolStat] = []

    /// Reasoning tokens as a share of output. No surveyed tool separates this bucket.
    public var thinkingShare: Double = 0
    public var thinkingCostUSD: Double = 0

    /// Share of input served from cache, and what the misses cost against a healthy baseline.
    public var cacheHitRate: Double = 0

    /// Server-side tool calls, billed separately from tokens and surfaced nowhere else.
    public var webSearches: Int = 0
    public var webFetches: Int = 0

    /// Times the API pushed back. 429 is rate limiting, 529 is overload.
    public var rateLimited: Int = 0
    public var overloaded: Int = 0

    /// Total turns considered, so shares can be sanity-checked.
    public var turns: Int = 0

    /// Token burn per bucket over the recent past, oldest first. Feeds the sparkline: the
    /// shape answers "am I burning harder than a moment ago" without needing a number.
    public var burnSeries: [Double] = []

    /// Cost incurred inside the current 5-hour window.
    public var sessionCostUSD: Double = 0

    /// How full the running session's context window is, straight from Claude Code. Nothing
    /// else surfaces this, and it is the thing that actually triggers a compaction.
    public var contextUsedPercent: Double?
    public var contextWindowSize: Int?

    public init() {}

    /// Headline lines for the UI, already ranked by how much they matter.
    ///
    /// Returns finished sentences rather than numbers so the view stays a renderer and the
    /// judgement about what is worth saying lives with the data.
    public var headlines: [String] {
        var out: [String] = []

        if let top = byAgent.first, top.costUSD > 0 {
            out.append("\(top.name) is your priciest subagent at \(Format.money(top.costUSD)) over \(top.turns) turns.")
        }
        if let skill = bySkill.first, skill.costUSD > 0 {
            out.append("The \(skill.name) skill accounts for \(Format.money(skill.costUSD)).")
        }
        if thinkingShare > 0.15 {
            out.append("\(Format.percent(thinkingShare)) of output was thinking, costing \(Format.money(thinkingCostUSD)).")
        }
        if cacheHitRate > 0, cacheHitRate < 0.80 {
            out.append("Cache hit rate is \(Format.percent(cacheHitRate)) — below the 90%+ a warm session usually holds.")
        }
        if let worst = tools.first(where: { $0.errorRate > 0.15 && $0.calls >= 10 && $0.errors >= 5 }) {
            out.append("\(worst.name) fails \(Format.percent(worst.errorRate)) of the time across \(worst.calls) calls.")
        }
        if rateLimited > 0 {
            out.append("You were rate-limited \(rateLimited) time\(rateLimited == 1 ? "" : "s").")
        }
        if webSearches + webFetches > 0 {
            out.append("\(webSearches + webFetches) server-side web calls, billed separately from tokens.")
        }
        if let ctx = contextUsedPercent, ctx > 0.7 {
            out.append("Context window is \(Format.percent(ctx)) full; a compaction is close.")
        }
        if let branch = byBranch.first, byBranch.count > 1, branch.costUSD > 0 {
            out.append("Branch \(branch.name) cost \(Format.money(branch.costUSD)).")
        }
        return out
    }

    /// Small shared formatters so headline strings and the UI agree.
    public enum Format {
        public static func money(_ usd: Double) -> String {
            usd >= 100 ? String(format: "$%.0f", usd) : String(format: "$%.2f", usd)
        }
        public static func percent(_ fraction: Double) -> String {
            String(format: "%.0f%%", fraction * 100)
        }
    }
}

/// Builds `Insights` from deduplicated records.
public enum InsightBuilder {

    /// Buckets recent activity for the sparkline.
    ///
    /// Fixed-width buckets across a fixed lookback, so the bars always mean the same span of
    /// time. Empty buckets are kept rather than dropped — a gap in work is information, and
    /// compressing it out would make an idle hour look like a busy one.
    public static func burnSeries(records: [TranscriptRecord],
                                  buckets: Int = 14,
                                  span: TimeInterval = 5 * 3600) -> [Double] {
        let now = Date()
        let start = now.addingTimeInterval(-span)
        let width = span / Double(buckets)
        var series = [Double](repeating: 0, count: buckets)

        for r in records where r.timestamp >= start {
            let offset = r.timestamp.timeIntervalSince(start)
            let index = min(buckets - 1, max(0, Int(offset / width)))
            series[index] += Double(r.tokens.billableWeight)
        }
        return series
    }

    public static func build(records: [TranscriptRecord],
                             projects: [String: String] = [:],
                             pricing: PricingTable,
                             toolErrors: [String: Int] = [:],
                             refusals: [TranscriptRecord.Refusal] = [],
                             sessionStart: Date? = nil) -> Insights {
        var out = Insights()
        guard !records.isEmpty else { return out }

        var agents: [String: Attribution] = [:]
        var skills: [String: Attribution] = [:]
        var branches: [String: Attribution] = [:]
        var toolCalls: [String: Int] = [:]

        var totalOutput = 0
        var totalThinking = 0
        var totalCost = 0.0

        for r in records {
            let cost = pricing.cost(of: r.tokens, model: r.modelID)
            totalCost += cost
            totalOutput += r.tokens.output
            totalThinking += r.tokens.thinking
            out.webSearches += r.webSearches
            out.webFetches += r.webFetches
            out.turns += 1


            func add(_ dict: inout [String: Attribution], _ key: String?) {
                guard let key, !key.isEmpty else { return }
                var entry = dict[key] ?? Attribution(name: key)
                entry.tokens += r.tokens
                entry.costUSD += cost
                entry.turns += 1
                dict[key] = entry
            }
            add(&agents, r.agentName)
            add(&skills, r.skillName)
            // "HEAD" is what a detached checkout reports, not a branch anyone recognises;
            // attributing spend to it is noise.
            add(&branches, r.gitBranch == "HEAD" ? nil : r.gitBranch)

            for tool in r.toolCalls { toolCalls[tool, default: 0] += 1 }
        }

        let totals = records.reduce(into: TokenCounts.zero) { $0 += $1.tokens }
        out.cacheHitRate = totals.cacheHitRate
        out.thinkingShare = totalOutput > 0 ? Double(totalThinking) / Double(totalOutput) : 0

        // Thinking is billed at the output rate, so its cost is its share of output spend.
        // Priced per model rather than at a blended rate, since Opus output is 5x Haiku's.
        var thinkingCost = 0.0
        for r in records where r.tokens.thinking > 0 {
            let slice = TokenCounts(output: r.tokens.thinking)
            thinkingCost += pricing.cost(of: slice, model: r.modelID)
        }
        out.thinkingCostUSD = thinkingCost

        // Refusals arrive separately: they are synthetic turns with no usage, so the usage
        // parser never sees them.
        out.rateLimited = refusals.filter(\.isRateLimit).count
        out.overloaded = refusals.filter(\.isOverload).count

        out.burnSeries = burnSeries(records: records)

        // Cost inside the ACTIVE SESSION BLOCK — the same span the gauge measures.
        //
        // This previously used a fixed trailing five hours from now, which is a different window
        // whenever the block opened later than five hours ago. Replaying a real case, the true
        // block ran 18:00-19:30 and cost $47.89, while the trailing window reached back to 14:30
        // and swept in the tail of the previous, already-closed block: $61.34, a 28% overcount
        // sitting directly beside a gauge measuring something else.
        if let start = sessionStart {
            out.sessionCostUSD = records
                .filter { $0.timestamp >= start }
                .reduce(0) { $0 + pricing.cost(of: $1.tokens, model: $1.modelID) }
        }

        out.byAgent = agents.values.sorted { $0.costUSD > $1.costUSD }
        out.bySkill = skills.values.sorted { $0.costUSD > $1.costUSD }
        out.byBranch = branches.values.sorted { $0.costUSD > $1.costUSD }
        // Rank by failures actually incurred, not by rate: a tool that failed once out of one
        // call has a 100% rate and matters far less than one failing 25 times out of 58.
        out.tools = toolCalls
            .map { ToolStat(name: $0.key, calls: $0.value, errors: min(toolErrors[$0.key] ?? 0, $0.value)) }
            .filter { $0.calls > 0 }
            .sorted { ($0.errors, $0.calls) > ($1.errors, $1.calls) }

        _ = totalCost
        return out
    }
}
