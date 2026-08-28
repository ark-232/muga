import Foundation

/// A 5-hour billing window.
public struct SessionBlock: Sendable, Hashable {
    public let start: Date
    public let end: Date
    public var tokens: TokenCounts
    public var costUSD: Double
    public var requestCount: Int
    /// The API refused a request inside this window with 429. A direct observation that the
    /// real ceiling is at or below this block's usage.
    public var hitRateLimit: Bool = false

    public var isActive: Bool { Date() < end }
    public var timeRemaining: TimeInterval { max(0, end.timeIntervalSinceNow) }

    public init(start: Date, end: Date, tokens: TokenCounts = .zero,
                costUSD: Double = 0, requestCount: Int = 0, hitRateLimit: Bool = false) {
        self.start = start
        self.end = end
        self.tokens = tokens
        self.costUSD = costUSD
        self.requestCount = requestCount
        self.hitRateLimit = hitRateLimit
    }
}

/// Groups usage into Claude's 5-hour session windows.
///
/// The window is not a fixed clock division: it opens on the first message after a gap and runs
/// five hours from there, floored to the hour. This mirrors how the limit actually behaves and
/// matches the algorithm ccusage settled on, so figures are comparable between the two.
public enum SessionBlocks {
    public static let duration: TimeInterval = 5 * 3600

    /// Builds blocks from timestamped records, oldest first.
    ///
    /// A gap of a full window with no activity closes the current block; the next record opens
    /// a fresh one. Without the gap rule a single overnight pause would smear two days of work
    /// into one window.
    public static func build(from records: [(date: Date, tokens: TokenCounts, cost: Double, limited: Bool)]) -> [SessionBlock] {
        let sorted = records.filter { $0.date != .distantPast }.sorted { $0.date < $1.date }
        guard !sorted.isEmpty else { return [] }

        var blocks: [SessionBlock] = []
        var current: SessionBlock?

        for r in sorted {
            if var block = current, r.date < block.end {
                block.tokens += r.tokens
                block.costUSD += r.cost
                block.requestCount += 1
                if r.limited { block.hitRateLimit = true }
                current = block
            } else {
                if let finished = current { blocks.append(finished) }
                let start = floorToHour(r.date)
                var block = SessionBlock(start: start, end: start.addingTimeInterval(duration))
                block.tokens = r.tokens
                block.costUSD = r.cost
                block.requestCount = 1
                block.hitRateLimit = r.limited
                current = block
            }
        }
        if let last = current { blocks.append(last) }
        return blocks
    }

    /// The block covering now, if one is open.
    public static func active(in blocks: [SessionBlock]) -> SessionBlock? {
        blocks.last { $0.isActive }
    }

    static func floorToHour(_ date: Date) -> Date {
        let cal = Calendar(identifier: .gregorian)
        return cal.date(from: cal.dateComponents([.year, .month, .day, .hour], from: date)) ?? date
    }
}

/// Describes how heavy the current session is, without pretending to know a limit.
///
/// # Why this no longer claims to measure "percent of limit"
///
/// Two earlier designs both failed, and both failed for the same underlying reason: **there is
/// no ceiling in this data to find.**
///
/// 1. A p90-of-history ceiling made any busier-than-usual session read over 100%.
/// 2. Calibrating from observed `429` refusals was verified unworkable on two counts. The
///    refusals were never even reaching this code — Claude Code writes them as synthetic turns
///    with zero usage, which the usage parser correctly discards — and once captured, the four
///    real incidents in a 51-day corpus sat at 10.4M, 13.7M, 26.5M and 25.4M billable weight, a
///    3.8x spread. Refusals do not cluster, so they cannot locate a ceiling.
/// 3. A max-over-history ceiling is worse than it looks: because history is a rolling 7-day
///    window, an old outlier ageing out moved the ceiling 4.5x in a single day (69.2M to 15.3M)
///    with no change in behaviour at all. The same session would have read 17% one day and
///    166% the next.
///
/// So this type no longer produces a percentage of a limit. It produces a **relative** figure —
/// how this session compares to the user's own recent typical session — and the UI labels it as
/// such. When Claude Code's own rate-limit figures are available through the statusline bridge,
/// those replace this entirely and are marked `.reported`. That is the only honest source of a
/// real percentage, and it is available whenever the user has the hook installed.
public struct SessionScale: Sendable {
    /// Reference point: the user's typical recent session, as a median rather than a maximum,
    /// so one marathon does not distort it.
    public private(set) var typical: Int
    /// The heaviest session seen. Used only to keep the gauge's top end stable.
    public private(set) var heaviest: Int

    /// Floor, so a first quiet session does not read as enormous.
    public static let minimumTypical = 1_000_000

    public init(typical: Int = SessionScale.minimumTypical, heaviest: Int = 0) {
        self.typical = max(typical, Self.minimumTypical)
        self.heaviest = heaviest
    }

    public mutating func learn(from blocks: [SessionBlock]) {
        let completed = blocks.filter { !$0.isActive }.map(\.tokens.billableWeight).sorted()
        guard !completed.isEmpty else { return }
        typical = max(completed[completed.count / 2], Self.minimumTypical)
        heaviest = max(completed.last ?? 0, blocks.map(\.tokens.billableWeight).max() ?? 0)
    }

    /// How this session compares to a typical one. 1.0 means "about normal".
    public func ratio(for block: SessionBlock?) -> Double {
        guard let block, typical > 0 else { return 0 }
        return Double(block.tokens.billableWeight) / Double(typical)
    }

    /// The gauge fraction.
    ///
    /// Scaled so a typical session sits near a third and the heaviest session ever seen sits
    /// near the top without touching it. Full is deliberately unreachable: nothing in local data
    /// justifies telling someone they are out of headroom.
    public func window(for block: SessionBlock?) -> UsageWindow {
        guard let block else {
            return UsageWindow(kind: .session, utilization: 0, resetsAt: nil, confidence: .relative)
        }
        let top = Double(max(heaviest, typical * 3))
        let fraction = min(Double(block.tokens.billableWeight) / top, 0.95)
        return UsageWindow(kind: .session,
                           utilization: fraction,
                           resetsAt: block.end,
                           confidence: .relative)
    }
}
