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

/// Infers the session ceiling without a published one.
///
/// # Why the first version produced "104% used"
///
/// It took the 90th percentile of past sessions as the ceiling. That is a *relative benchmark*,
/// not a limit: a busier-than-usual session exceeds it by construction, and the UI then claimed
/// the user was over a limit they had not reached. A percentage whose denominator is "your
/// typical peak" cannot honestly be labelled "percent of limit used".
///
/// # What replaces it
///
/// This is a censored-observation problem, and the data contains both kinds:
///
/// * A window in which the API answered **429** is a *direct* observation — usage reached the
///   real ceiling. The smallest such observation is the tightest upper bound we have.
/// * A window that completed without a 429 is **right-censored** — it proves only that the
///   ceiling is *at least* that high.
///
/// So: if the user has ever been rate-limited, the ceiling is the smallest usage at which that
/// happened. Otherwise the best available statement is a lower bound — the largest session ever
/// completed — and the honest reading of a session that reaches it is "at your known maximum",
/// not "over the limit". `isCalibrated` reports which case we are in so the UI can say so.
public struct LimitEstimator: Sendable {
    /// Floor for the ceiling, so an initial quiet session does not read as nearly full.
    public static let minimumCeiling = 2_000_000

    /// Margin applied above the largest observation when no refusal has ever been seen.
    ///
    /// Without a 429 the data contains no upper bound at all — only the proof that the limit is
    /// at least as high as the heaviest session so far. This margin keeps the gauge strictly
    /// below full in that case, so a full ring always means something real.
    public static let uncalibratedHeadroom = 1.25

    public private(set) var ceiling: Int
    /// True when a real 429 informed the ceiling. False means the ceiling is a lower bound.
    public private(set) var isCalibrated: Bool

    public init(ceiling: Int = LimitEstimator.minimumCeiling, isCalibrated: Bool = false) {
        self.ceiling = max(ceiling, Self.minimumCeiling)
        self.isCalibrated = isCalibrated
    }

    public mutating func learn(from blocks: [SessionBlock]) {
        let completed = blocks.filter { !$0.isActive }
        guard !completed.isEmpty else { return }

        let weights = completed.map(\.tokens.billableWeight).sorted()
        let median = weights[weights.count / 2]

        // Direct observations beat inference — but not every 429 is a plan limit.
        //
        // A 429 arriving while usage is around normal is far more likely a transient service
        // throttle than a quota, and treating it as the ceiling would peg the gauge near full
        // permanently. Only refusals during a genuinely heavy window count. (A 529 is service
        // overload and never counts — it says nothing about the user's quota.)
        let credible = completed
            .filter { $0.hitRateLimit && $0.tokens.billableWeight >= median }
            .map(\.tokens.billableWeight)

        if let observed = credible.min(), observed > 0 {
            ceiling = max(observed, Self.minimumCeiling)
            isCalibrated = true
            return
        }

        // No credible refusal on record, so there is no evidence of where the ceiling is —
        // only a floor. Every session that completed without being refused proves the limit is
        // at least that high, and the ACTIVE session proves it too, right now.
        //
        // The previous version used the largest COMPLETED session, which produced the bug this
        // replaces: as soon as the running session became the biggest one yet — routine for
        // anyone working hard — the ratio hit 1.0 and the gauge sat at 100% indefinitely,
        // asserting a limit had been reached that had never actually been hit.
        //
        // Including the active session and adding headroom fixes it. A record-setting session
        // now reads around 80%, which is the honest statement: "this is the most you have ever
        // used, and you have still not been refused."
        let allObservations = blocks.map(\.tokens.billableWeight)
        let largest = allObservations.max() ?? 0
        ceiling = max(Int(Double(largest) * Self.uncalibratedHeadroom), Self.minimumCeiling)
        isCalibrated = false
    }

    public func window(for block: SessionBlock?) -> UsageWindow {
        // A calibrated ceiling came from a real refusal, so the number is a genuine share of a
        // measured limit. An uncalibrated one is only a comparison against the user's own
        // heaviest session and must not be presented as a limit.
        let basis: Confidence = isCalibrated ? .calibrated : .relative
        guard let block else {
            return UsageWindow(kind: .session, utilization: 0, resetsAt: nil, confidence: basis)
        }
        // Clamped to 1. Without a calibrated ceiling there is no honest way to report "over",
        // and with one, being over is impossible by definition — the request would have failed.
        let raw = Double(block.tokens.billableWeight) / Double(ceiling)
        return UsageWindow(kind: .session,
                           utilization: min(raw, 1.0),
                           resetsAt: block.end,
                           confidence: basis)
    }
}
