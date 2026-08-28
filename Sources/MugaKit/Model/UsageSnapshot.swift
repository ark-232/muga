import Foundation

/// Which assistant a snapshot describes. Ring identity and colour derive from this.
public enum Provider: String, Codable, Sendable, CaseIterable, Hashable {
    case claude
    case codex

    public var displayName: String {
        switch self {
        case .claude: "Claude"
        case .codex:  "Codex"
        }
    }

    /// SF Symbol shown inside the ring.
    ///
    /// Deliberately generic system symbols rather than vendor logos: a third-party utility
    /// reproducing another company's mark invites a trademark complaint, and system symbols
    /// carry the weight and optical alignment of the rest of the OS for free.
    public var symbolName: String {
        switch self {
        case .claude: "sparkle"
        case .codex:  "chevron.left.forwardslash.chevron.right"
        }
    }
}

/// Whether a number came from the provider's own servers or was derived locally.
///
/// This is the most important type in the app. Anthropic does not publish plan ceilings, so
/// without the opt-in OAuth path a "% of limit" is an INFERENCE from burn rate, not a fact.
/// The UI is contractually required to render `.estimated` differently (dashed ring track,
/// `~` prefix). Several competitors blur this line; we do not.
public enum Confidence: String, Codable, Sendable, Hashable {
    /// Server-reported. Matches what `/usage` or `/status` would print.
    case reported
    /// Derived locally against a ceiling calibrated by an observed rate-limit refusal. The
    /// denominator is a real, measured limit rather than a guess.
    case calibrated
    /// Derived locally against the largest session on record, which is only a LOWER BOUND on
    /// the real ceiling. This number answers "how does this compare to my heaviest session",
    /// not "how much of my limit is gone", and must be labelled accordingly.
    case relative

    public var isExact: Bool { self == .reported }

    /// Whether the value can honestly be called a percentage of a limit.
    public var isAgainstRealLimit: Bool { self != .relative }

    /// What the number is measured against, for the UI to say out loud.
    public var basis: String {
        switch self {
        case .reported:   "reported by the provider"
        case .calibrated: "against the limit you last hit"
        case .relative:   "against your heaviest session"
        }
    }
}

/// Raw token counts for a span of work.
///
/// Field reliability is NOT uniform, and this is verified against a live corpus rather than
/// assumed (see DATA.md). On a sampled real turn: `input_tokens` was 2 while
/// `cache_read_input_tokens` was 45,811. Claude Code writes a streaming snapshot into
/// `input_tokens` that is frequently never patched to the final value, so treating it as
/// "tokens in" understates reality by orders of magnitude. `cacheRead`, `cacheCreation`
/// and `output` are trustworthy.
public struct TokenCounts: Codable, Sendable, Hashable {
    /// Fresh, uncached input. UNRELIABLE on its own — see `inputTraffic`.
    public var input: Int
    public var output: Int
    /// Total cache writes. Equals `cacheCreation5m + cacheCreation1h` when the split is known.
    public var cacheCreation: Int
    public var cacheRead: Int

    /// Ephemeral cache-write split. Priced differently (~1.25x vs ~2x base input), so cost
    /// math that ignores this is wrong. Zero when the provider doesn't report the split.
    public var cacheCreation5m: Int
    public var cacheCreation1h: Int

    /// Reasoning tokens, carved out of `output`. Lets the UI say "of 495 out, 300 was thinking."
    public var thinking: Int

    public init(input: Int = 0,
                output: Int = 0,
                cacheCreation: Int = 0,
                cacheRead: Int = 0,
                cacheCreation5m: Int = 0,
                cacheCreation1h: Int = 0,
                thinking: Int = 0) {
        self.input = input
        self.output = output
        self.cacheCreation = cacheCreation
        self.cacheRead = cacheRead
        self.cacheCreation5m = cacheCreation5m
        self.cacheCreation1h = cacheCreation1h
        self.thinking = thinking
    }

    /// What the UI should show as "in". Every token that entered the model, cached or not —
    /// the honest figure, unlike the raw `input` field.
    public var inputTraffic: Int { input + cacheCreation + cacheRead }

    /// Every token that crossed the wire.
    public var total: Int { inputTraffic + output }

    /// Output that was not reasoning.
    public var visibleOutput: Int { max(0, output - thinking) }

    /// Tokens weighted the way they are billed, so a cache-heavy session is not mistaken for
    /// an expensive one.
    ///
    /// Cache reads are ~10% the price of fresh input across every Anthropic model, and they
    /// dominate real usage by two orders of magnitude (96% of input traffic on the corpus this
    /// was built against). Measuring a session in raw totals therefore says almost nothing about
    /// how much of the limit was consumed; this weighting tracks actual resource use closely
    /// enough to drive a gauge.
    public var billableWeight: Int {
        input + output + cacheCreation + Int(Double(cacheRead) * 0.1)
    }

    /// Share of input served from cache. Drives the "cache efficiency" readout; high is good
    /// and is the number that explains why a long session costs less than users fear.
    public var cacheHitRate: Double {
        let denom = inputTraffic
        return denom > 0 ? Double(cacheRead) / Double(denom) : 0
    }

    public static let zero = TokenCounts()

    public static func + (a: TokenCounts, b: TokenCounts) -> TokenCounts {
        TokenCounts(input: a.input + b.input,
                    output: a.output + b.output,
                    cacheCreation: a.cacheCreation + b.cacheCreation,
                    cacheRead: a.cacheRead + b.cacheRead,
                    cacheCreation5m: a.cacheCreation5m + b.cacheCreation5m,
                    cacheCreation1h: a.cacheCreation1h + b.cacheCreation1h,
                    thinking: a.thinking + b.thinking)
    }

    public static func += (a: inout TokenCounts, b: TokenCounts) { a = a + b }
}

/// Usage attributed to one concrete model (e.g. `claude-opus-4-8`).
public struct ModelUsage: Codable, Sendable, Hashable, Identifiable {
    /// The raw model string exactly as the provider wrote it.
    public let modelID: String
    public var tokens: TokenCounts
    public var costUSD: Double

    public var id: String { modelID }

    public init(modelID: String, tokens: TokenCounts = .zero, costUSD: Double = 0) {
        self.modelID = modelID
        self.tokens = tokens
        self.costUSD = costUSD
    }

    public var shortName: String { ModelNaming.short(for: modelID) }
    public var family: String { ModelNaming.family(for: modelID) }
}

/// A rate-limit window: the 5-hour session, or the 7-day roll.
public struct UsageWindow: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable, Hashable, CaseIterable {
        case session    // Claude five_hour, Codex primary
        case weekly     // Claude seven_day, Codex secondary
        case weeklyOpus // Claude seven_day_opus

        public var label: String {
            switch self {
            case .session:    "Current session"
            case .weekly:     "All models"
            case .weeklyOpus: "Opus"
            }
        }
    }

    public let kind: Kind
    /// 0...1 fraction consumed. Values above 1 are legal and render as an overflow lap.
    public var utilization: Double
    public var resetsAt: Date?
    public var confidence: Confidence

    public init(kind: Kind, utilization: Double, resetsAt: Date? = nil, confidence: Confidence) {
        self.kind = kind
        self.utilization = utilization
        self.resetsAt = resetsAt
        self.confidence = confidence
    }

    public var percent: Int { Int((utilization * 100).rounded()) }

    /// Two decimal places.
    ///
    /// A whole-number percentage hides movement: during a heavy turn the figure can climb for
    /// half a minute without the display changing, which reads as frozen. Hundredths make the
    /// gauge visibly live.
    public var preciseText: String {
        String(format: "%.2f%%", min(utilization, 9.99) * 100)
    }
}

/// Everything the UI needs about one provider at one instant.
///
/// Providers produce these; views consume them and never ask where the data came from beyond
/// `Confidence`. That indirection is what lets the sanctioned and opt-in OAuth paths share a
/// single rendering layer.
public struct UsageSnapshot: Codable, Sendable, Hashable {
    public let provider: Provider
    public var windows: [UsageWindow]
    public var models: [ModelUsage]
    public var capturedAt: Date

    /// Tokens spent by subagents rather than the main thread of conversation. Claude Code
    /// transcripts are ~98% subagent files on a heavy user's machine, so this is a large and
    /// completely unsurfaced number in every competing tool.
    public var subagentTokens: TokenCounts

    /// The analysis layer: named subagent spend, skills, tools, thinking share, and the rest.
    public var insights = Insights()

    /// Nil-equivalent state: provider installed but idle. The UI collapses to a quiet glyph
    /// rather than animating a meaningless zero.
    public var isActive: Bool

    public init(provider: Provider,
                windows: [UsageWindow] = [],
                models: [ModelUsage] = [],
                capturedAt: Date = .now,
                subagentTokens: TokenCounts = .zero,
                isActive: Bool = false) {
        self.provider = provider
        self.windows = windows
        self.models = models
        self.capturedAt = capturedAt
        self.subagentTokens = subagentTokens
        self.isActive = isActive
    }

    public func window(_ kind: UsageWindow.Kind) -> UsageWindow? {
        windows.first { $0.kind == kind }
    }

    /// The number the collapsed ring shows: session, falling back to weekly.
    public var headlineWindow: UsageWindow? { window(.session) ?? window(.weekly) }

    public var totalTokens: TokenCounts {
        models.reduce(into: TokenCounts.zero) { $0 += $1.tokens }
    }

    public var totalCostUSD: Double { models.reduce(0) { $0 + $1.costUSD } }

    /// Family-level rollup for the segmented donut, largest share first so the dominant model
    /// always leads. Point releases collapse into one arc instead of fragmenting into slivers.
    public var familyBreakdown: [FamilyShare] {
        var byFamily: [String: (TokenCounts, Double)] = [:]
        for m in models {
            var e = byFamily[m.family] ?? (.zero, 0)
            e.0 += m.tokens
            e.1 += m.costUSD
            byFamily[m.family] = e
        }
        return byFamily
            .map { FamilyShare(family: $0.key, tokens: $0.value.0, costUSD: $0.value.1) }
            .sorted { $0.tokens.total > $1.tokens.total }
    }
}

/// One arc of the expanded-tier donut.
public struct FamilyShare: Sendable, Hashable, Identifiable {
    public let family: String
    public let tokens: TokenCounts
    public let costUSD: Double
    public var id: String { family }

    public init(family: String, tokens: TokenCounts, costUSD: Double) {
        self.family = family
        self.tokens = tokens
        self.costUSD = costUSD
    }
}
