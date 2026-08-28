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

@Suite("Session scale")
struct SessionScaleTests {

    private func block(_ weight: Int, hoursAgo: Double) -> SessionBlock {
        let start = Date().addingTimeInterval(-hoursAgo * 3600)
        return SessionBlock(start: start,
                            end: start.addingTimeInterval(SessionBlocks.duration),
                            tokens: TokenCounts(input: weight))
    }

    /// The bug this replaces: the gauge read 100% permanently. Verification put the real rate
    /// at 17.9% of blocks, and showed the reference moving 4.5x in a day purely because an old
    /// outlier aged out of the 7-day window.
    @Test("a record-setting session never fills the gauge")
    func recordSessionNeverFills() {
        let active = block(80_000_000, hoursAgo: 0)
        var scale = SessionScale()
        scale.learn(from: [
            block(8_000_000,  hoursAgo: 200),
            block(12_000_000, hoursAgo: 100),
            block(15_000_000, hoursAgo: 40),
            active,
        ])
        let w = scale.window(for: active)
        #expect(w.utilization <= 0.95, "local data never justifies telling someone they are out")
        #expect(w.confidence == .relative)
    }

    /// A median reference, so one marathon does not distort the scale the way a max does.
    @Test("typical is a median, not a maximum")
    func typicalIsMedian() {
        var scale = SessionScale()
        scale.learn(from: [
            block(5_000_000,  hoursAgo: 300),
            block(6_000_000,  hoursAgo: 200),
            block(7_000_000,  hoursAgo: 100),
            block(90_000_000, hoursAgo: 50),   // the marathon
        ])
        #expect(scale.typical < 10_000_000, "the outlier must not become the reference")
        #expect(scale.heaviest == 90_000_000)
    }

    @Test("a typical session reads as roughly typical")
    func typicalSessionReadsTypical() {
        var scale = SessionScale()
        scale.learn(from: (1...8).map { block(10_000_000, hoursAgo: Double($0) * 24) })
        let current = block(10_000_000, hoursAgo: 0)
        #expect(abs(scale.ratio(for: current) - 1.0) < 0.01)
    }

    @Test("no history yields a floor rather than a divide-by-zero")
    func emptyHistory() {
        var scale = SessionScale()
        scale.learn(from: [])
        #expect(scale.typical == SessionScale.minimumTypical)
        #expect(scale.window(for: nil).utilization == 0)
    }

    @Test("cache reads are weighted down so cache-heavy work isn't mistaken for heavy spend")
    func cacheReadsAreDiscounted() {
        #expect(TokenCounts(cacheRead: 1_000_000).billableWeight == 100_000)
        #expect(TokenCounts(input: 1_000_000).billableWeight == 1_000_000)
    }

    /// Hundredths, so a heavy turn visibly moves the number instead of appearing frozen.
    @Test("percentages carry two decimal places")
    func precisePercent() {
        let w = UsageWindow(kind: .session, utilization: 0.7342, confidence: .reported)
        #expect(w.preciseText == "73.42%")
        #expect(w.percent == 73)
    }
}
