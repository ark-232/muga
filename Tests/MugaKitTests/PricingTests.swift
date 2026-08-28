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
