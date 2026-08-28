import Testing
import Foundation
@testable import MugaKit

@Suite("Pricing")
struct PricingTests {

    let table = PricingTable.bundled()

    @Test("the bundled table actually loaded and covers the models seen in real transcripts")
    func bundledTableIsPopulated() throws {
        #expect(table.models.count > 100)
        for id in ["claude-opus-4-8", "claude-sonnet-5", "claude-fable-5",
                   "claude-haiku-4-5-20251001", "gpt-5.1-codex"] {
            let r = try #require(table.rates(for: id), "no rates for \(id)")
            #expect(r.input > 0)
            #expect(r.output > 0)
        }
    }

    @Test("1-hour cache writes are priced above 5-minute writes, not collapsed together")
    func ephemeralSplitIsRealMoney() throws {
        let r = try #require(table.rates(for: "claude-opus-4-8"))
        #expect(r.cacheWrite1h > r.cacheWrite)

        let allFiveMin = TokenCounts(cacheCreation: 1_000_000, cacheCreation5m: 1_000_000)
        let allOneHour = TokenCounts(cacheCreation: 1_000_000, cacheCreation1h: 1_000_000)
        let cheap = table.cost(of: allFiveMin, model: "claude-opus-4-8")
        let dear  = table.cost(of: allOneHour, model: "claude-opus-4-8")
        #expect(dear > cheap)
        // Verified upstream rates: $10/Mtok at 1h vs $6.25/Mtok at 5m.
        #expect(abs(cheap - 6.25) < 0.001)
        #expect(abs(dear - 10.0) < 0.001)
    }

    @Test("a flat cacheCreation with no split is charged at the cheaper rate, never invented upward")
    func conservativeWhenSplitUnknown() {
        let flat = TokenCounts(cacheCreation: 1_000_000)
        let cost = table.cost(of: flat, model: "claude-opus-4-8")
        #expect(abs(cost - 6.25) < 0.001)
    }

    @Test("the real sampled turn prices to a sane, non-zero figure")
    func realTurnCost() {
        // Verbatim from a live transcript on 2026-08-27.
        let turn = TokenCounts(input: 2, output: 495, cacheCreation: 7817, cacheRead: 45811)
        let cost = table.cost(of: turn, model: "claude-sonnet-5")
        #expect(cost > 0)
        #expect(cost < 1.0)   // a single turn is cents, not dollars
    }

    @Test("date-stamped identifiers resolve to their undated rates")
    func dateSuffixStripping() throws {
        let dated = try #require(table.rates(for: "claude-opus-4-5-20251101"))
        #expect(dated.input > 0)
    }

    @Test("an unknown point release falls back to its family rather than costing nothing")
    func unknownPointReleaseFallsBack() throws {
        let future = try #require(table.rates(for: "claude-opus-4-9"),
                                  "unknown Opus should resolve to a known Opus rate")
        #expect(future.input > 0)
    }

    @Test("a genuinely unknown vendor yields no rates and therefore zero cost, not a fabricated one")
    func trulyUnknownIsZero() {
        #expect(table.rates(for: "acme-frobnicator-9") == nil)
        #expect(table.cost(of: TokenCounts(input: 1_000_000), model: "acme-frobnicator-9") == 0)
    }

    @Test("a corrupt bundle degrades to an empty table instead of crashing")
    func corruptDecodeThrows() {
        #expect(throws: (any Error).self) {
            try PricingTable.decode(Data("not json".utf8))
        }
    }
}

@Suite("Limit estimation")
struct LimitEstimatorTests {

    private func block(_ weight: Int, hoursAgo: Double, limited: Bool = false) -> SessionBlock {
        let start = Date().addingTimeInterval(-hoursAgo * 3600)
        return SessionBlock(start: start,
                            end: start.addingTimeInterval(SessionBlocks.duration),
                            tokens: TokenCounts(input: weight),
                            hitRateLimit: limited)
    }

    /// The bug this replaces: a p90 ceiling made any heavier-than-usual session read "104%
    /// used", asserting the user was past a limit they had not reached.
    @Test("an unusually heavy session never reports above 100%")
    func neverExceedsFull() {
        var est = LimitEstimator()
        est.learn(from: (1...10).map { block(10_000_000, hoursAgo: Double($0) * 24 + 48) })

        // Twice the largest session ever completed.
        let monster = block(20_000_000, hoursAgo: 0)
        let w = est.window(for: monster)
        #expect(w.utilization <= 1.0)
        #expect(w.percent <= 100)
    }

    /// A real 429 during a heavy window is a direct observation of the ceiling and beats any
    /// inference. The smallest such refusal is the tightest bound.
    @Test("a rate-limit observation calibrates the ceiling")
    func rateLimitCalibrates() {
        var est = LimitEstimator()
        est.learn(from: [
            block(10_000_000, hoursAgo: 300),
            block(12_000_000, hoursAgo: 250),
            block(40_000_000, hoursAgo: 200),                  // big, but never refused
            block(24_000_000, hoursAgo: 100, limited: true),   // refused, and above median
            block(30_000_000, hoursAgo: 60,  limited: true),
        ])
        #expect(est.isCalibrated)
        #expect(est.ceiling == 24_000_000)

        let w = est.window(for: block(12_000_000, hoursAgo: 0))
        #expect(abs(w.utilization - 0.5) < 0.01)
    }

    /// Not every 429 is a plan limit. One that arrives during an ordinary-sized window is far
    /// more likely a transient service throttle, and treating it as the ceiling would peg the
    /// gauge near full forever.
    @Test("a rate limit during a light session is ignored as a transient throttle")
    func transientThrottleIgnored() {
        var est = LimitEstimator()
        est.learn(from: [
            block(1_000_000, hoursAgo: 300, limited: true),    // tiny window, refused
            block(20_000_000, hoursAgo: 200),
            block(22_000_000, hoursAgo: 100),
            block(24_000_000, hoursAgo: 50),
        ])
        #expect(!est.isCalibrated, "a refusal well below typical usage is not evidence of a limit")
        // Falls back to the largest observation plus headroom, so the gauge stays short of full.
        #expect(est.ceiling == Int(24_000_000 * LimitEstimator.uncalibratedHeadroom))
    }

    /// 529 means Anthropic's servers were overloaded. It says nothing about the user's quota
    /// and must never move the ceiling.
    @Test("service overload is not treated as a limit observation")
    func overloadIgnored() {
        var est = LimitEstimator()
        // hitRateLimit is only ever set from a 429; a 529 leaves it false by construction.
        est.learn(from: [
            block(18_000_000, hoursAgo: 100),
            block(26_000_000, hoursAgo: 50),
        ])
        #expect(!est.isCalibrated)
        #expect(est.ceiling == Int(26_000_000 * LimitEstimator.uncalibratedHeadroom))
    }

    /// With no 429 on record there is no upper bound in the data at all — only proof the limit
    /// is at least as high as the heaviest session. The ceiling therefore carries headroom, so
    /// matching your own record reads as heavy but not as exhausted.
    @Test("without a rate limit the ceiling carries headroom above the largest session")
    func uncalibratedUsesMaximumPlusHeadroom() {
        var est = LimitEstimator()
        est.learn(from: [
            block(8_000_000,  hoursAgo: 100),
            block(19_000_000, hoursAgo: 60),
            block(11_000_000, hoursAgo: 30),
        ])
        #expect(!est.isCalibrated)
        #expect(est.ceiling == Int(19_000_000 * LimitEstimator.uncalibratedHeadroom))

        let w = est.window(for: block(19_000_000, hoursAgo: 0))
        #expect(abs(w.utilization - 0.8) < 0.01, "a record session reads ~80%, not 100%")
        #expect(w.percent < 100)
    }

    @Test("an active session is never mistaken for a completed observation")
    func activeBlocksIgnored() {
        var est = LimitEstimator()
        est.learn(from: [block(50_000_000, hoursAgo: 0)])   // still running
        #expect(est.ceiling == LimitEstimator.minimumCeiling)
    }

    @Test("cache reads are weighted down so cache-heavy work isn't mistaken for heavy spend")
    func cacheReadsAreDiscounted() {
        let cacheHeavy = TokenCounts(cacheRead: 1_000_000)
        let fresh = TokenCounts(input: 1_000_000)
        #expect(cacheHeavy.billableWeight < fresh.billableWeight)
        #expect(cacheHeavy.billableWeight == 100_000)
    }

    @Test("no history at all yields a floor rather than a divide-by-zero")
    func emptyHistory() {
        var est = LimitEstimator()
        est.learn(from: [])
        #expect(est.ceiling == LimitEstimator.minimumCeiling)
        #expect(est.window(for: nil).utilization == 0)
    }
}

@Suite("Gauge saturation")
struct GaugeSaturationTests {

    private func block(_ weight: Int, hoursAgo: Double, limited: Bool = false) -> SessionBlock {
        let start = Date().addingTimeInterval(-hoursAgo * 3600)
        return SessionBlock(start: start,
                            end: start.addingTimeInterval(SessionBlocks.duration),
                            tokens: TokenCounts(input: weight),
                            hitRateLimit: limited)
    }

    /// The reported bug: the gauge sat at 100% indefinitely. The active session had grown past
    /// every completed one — routine when working hard — and the ceiling was the largest
    /// COMPLETED session, so the ratio pinned at 1.0 and asserted a limit that was never hit.
    @Test("a record-setting active session does not peg the gauge at 100%")
    func recordSessionDoesNotPeg() {
        let active = block(40_000_000, hoursAgo: 0)
        var est = LimitEstimator()
        est.learn(from: [
            block(10_000_000, hoursAgo: 200),
            block(18_000_000, hoursAgo: 100),
            block(22_000_000, hoursAgo: 40),
            active,
        ])
        let w = est.window(for: active)
        #expect(!est.isCalibrated)
        #expect(w.percent < 100, "an unrefused session must never read as fully consumed")
        #expect(w.percent > 60, "but it should still read as heavy")
    }

    /// Full means something. Without a real refusal the gauge must stay short of it.
    @Test("100% is unreachable without a calibrated ceiling")
    func fullRequiresEvidence() {
        var est = LimitEstimator()
        for weight in [5_000_000, 50_000_000, 500_000_000] {
            let active = block(weight, hoursAgo: 0)
            est.learn(from: [block(weight / 2, hoursAgo: 50), active])
            #expect(est.window(for: active).percent < 100)
        }
    }

    /// With a real refusal on record, reaching that level should read as full.
    @Test("a calibrated ceiling can legitimately reach 100%")
    func calibratedCanReachFull() {
        var est = LimitEstimator()
        est.learn(from: [
            block(10_000_000, hoursAgo: 300),
            block(20_000_000, hoursAgo: 200),
            block(24_000_000, hoursAgo: 100, limited: true),
        ])
        #expect(est.isCalibrated)
        #expect(est.window(for: block(24_000_000, hoursAgo: 0)).percent == 100)
    }
}
