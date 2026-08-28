import Foundation

/// A 5-hour billing window.
public struct SessionBlock: Sendable, Hashable {
    public let start: Date
    public let end: Date
    public var tokens: TokenCounts
    public var costUSD: Double
    public var requestCount: Int

    public var isActive: Bool { Date() < end }
    public var timeRemaining: TimeInterval { max(0, end.timeIntervalSinceNow) }

    public init(start: Date, end: Date, tokens: TokenCounts = .zero,
                costUSD: Double = 0, requestCount: Int = 0) {
        self.start = start
        self.end = end
        self.tokens = tokens
        self.costUSD = costUSD
        self.requestCount = requestCount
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
    public static func build(from records: [(date: Date, tokens: TokenCounts, cost: Double)]) -> [SessionBlock] {
        let sorted = records.filter { $0.date != .distantPast }.sorted { $0.date < $1.date }
        guard !sorted.isEmpty else { return [] }

        var blocks: [SessionBlock] = []
        var current: SessionBlock?

        for r in sorted {
            if var block = current, r.date < block.end {
                block.tokens += r.tokens
                block.costUSD += r.cost
                block.requestCount += 1
                current = block
            } else {
                if let finished = current { blocks.append(finished) }
                let start = floorToHour(r.date)
                var block = SessionBlock(start: start, end: start.addingTimeInterval(duration))
                block.tokens = r.tokens
                block.costUSD = r.cost
                block.requestCount = 1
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

/// Infers "percent of limit" without a published ceiling.
///
/// Anthropic does not publish per-plan token ceilings, so a sanctioned-sources build cannot know
/// the true denominator. Rather than invent one, it is learned from the user's own history.
///
/// Two decisions make the resulting number useful rather than merely arithmetically defensible:
///
/// 1. **Sessions are measured in `billableWeight`, not raw tokens.** Cache reads are a tenth the
///    price and 96% of the volume; counting them at face value makes every session look enormous
///    and the gauge meaningless.
/// 2. **The ceiling is the 90th percentile of completed sessions, not the maximum.** Real history
///    contains outliers — one observed session was 8x the next largest. Anchoring to the maximum
///    pins every ordinary session near 5%, which is technically true and practically useless.
///    p90 means a typical heavy session reads near full, which is the behaviour a gauge needs.
///
/// Every value produced is tagged `.estimated`; none of this pretends to be server truth.
public struct LimitEstimator: Sendable {
    /// Floor for the learned ceiling, so the first quiet session doesn't make 5% look like 90%.
    public static let minimumCeiling = 2_000_000

    public var learnedCeiling: Int

    public init(learnedCeiling: Int = LimitEstimator.minimumCeiling) {
        self.learnedCeiling = max(learnedCeiling, Self.minimumCeiling)
    }

    /// Recomputes the ceiling from completed sessions.
    ///
    /// Deliberately not monotonic: if the user's habits get lighter the gauge should follow them
    /// down, or a single historic marathon would suppress the reading forever.
    public mutating func learn(from blocks: [SessionBlock]) {
        let completed = blocks.filter { !$0.isActive }.map(\.tokens.billableWeight).sorted()
        guard !completed.isEmpty else { return }
        learnedCeiling = max(Self.percentile(completed, 0.9), Self.minimumCeiling)
    }

    /// Linear-interpolated percentile over a sorted array.
    static func percentile(_ sorted: [Int], _ p: Double) -> Int {
        guard !sorted.isEmpty else { return 0 }
        guard sorted.count > 1 else { return sorted[0] }
        let position = p * Double(sorted.count - 1)
        let lower = Int(position.rounded(.down))
        let upper = min(lower + 1, sorted.count - 1)
        let weight = position - Double(lower)
        return Int(Double(sorted[lower]) * (1 - weight) + Double(sorted[upper]) * weight)
    }

    public func window(for block: SessionBlock?) -> UsageWindow {
        guard let block else {
            return UsageWindow(kind: .session, utilization: 0, resetsAt: nil, confidence: .estimated)
        }
        let u = Double(block.tokens.billableWeight) / Double(learnedCeiling)
        return UsageWindow(kind: .session,
                           utilization: min(u, 1.5),
                           resetsAt: block.end,
                           confidence: .estimated)
    }
}
