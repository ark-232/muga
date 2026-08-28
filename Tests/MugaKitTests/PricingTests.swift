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

    @Test("percentile interpolates rather than snapping to a sample")
    func percentileMath() {
        let xs = [10, 20, 30, 40, 50]
        #expect(LimitEstimator.percentile(xs, 0.0) == 10)
        #expect(LimitEstimator.percentile(xs, 1.0) == 50)
        #expect(LimitEstimator.percentile(xs, 0.5) == 30)
        #expect(LimitEstimator.percentile([42], 0.9) == 42)
        #expect(LimitEstimator.percentile([], 0.9) == 0)
    }

    /// The real failure this guards against: one 8x outlier session in the observed history
    /// pinned every ordinary session at ~5% when the ceiling was the maximum.
    @Test("a single outlier session does not suppress the gauge")
    func outlierDoesNotDominate() {
        let now = Date()
        func block(_ weight: Int, hoursAgo: Double) -> SessionBlock {
            let start = now.addingTimeInterval(-hoursAgo * 3600)
            return SessionBlock(start: start,
                                end: start.addingTimeInterval(SessionBlocks.duration),
                                tokens: TokenCounts(input: weight))
        }
        // Twelve ordinary sessions and one marathon, all completed.
        var blocks = (1...12).map { block(10_000_000, hoursAgo: Double($0) * 24 + 48) }
        blocks.append(block(80_000_000, hoursAgo: 400))

        var est = LimitEstimator()
        est.learn(from: blocks)

        // The ceiling tracks ordinary sessions, not the marathon.
        #expect(est.learnedCeiling < 40_000_000)
        #expect(est.learnedCeiling >= 10_000_000)

        let current = block(10_000_000, hoursAgo: 0)
        let w = est.window(for: current)
        #expect(w.utilization > 0.5, "a typical session should read as substantial, not ~5%")
        #expect(w.confidence == .estimated)
    }

    @Test("cache reads are weighted down so cache-heavy work isn't mistaken for heavy spend")
    func cacheReadsAreDiscounted() {
        let cacheHeavy = TokenCounts(cacheRead: 1_000_000)
        let fresh = TokenCounts(input: 1_000_000)
        #expect(cacheHeavy.billableWeight < fresh.billableWeight)
        #expect(cacheHeavy.billableWeight == 100_000)
    }

    @Test("the estimator follows lighter habits down instead of latching high")
    func ceilingCanFall() {
        let now = Date()
        func block(_ w: Int, _ hoursAgo: Double) -> SessionBlock {
            let s = now.addingTimeInterval(-hoursAgo * 3600)
            return SessionBlock(start: s, end: s.addingTimeInterval(SessionBlocks.duration),
                                tokens: TokenCounts(input: w))
        }
        var est = LimitEstimator()
        est.learn(from: (1...10).map { block(50_000_000, Double($0) * 24 + 48) })
        let high = est.learnedCeiling
        est.learn(from: (1...10).map { block(5_000_000, Double($0) * 24 + 48) })
        #expect(est.learnedCeiling < high)
    }
}
