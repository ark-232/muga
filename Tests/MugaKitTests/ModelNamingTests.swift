import Testing
@testable import MugaKit

@Suite("Model naming")
struct ModelNamingTests {

    /// Every identifier here was observed in a real ~/.claude corpus on 2026-08-27.
    @Test("families bucket real observed model IDs", arguments: [
        ("claude-fable-5",                "Fable"),
        ("claude-haiku-4-5-20251001",     "Haiku"),
        ("claude-opus-4-5-20251101",      "Opus"),
        ("claude-opus-4-6",               "Opus"),
        ("claude-opus-4-7",               "Opus"),
        ("claude-opus-4-8",               "Opus"),
        ("claude-sonnet-4-5-20250929",    "Sonnet"),
        ("claude-sonnet-4-6",             "Sonnet"),
        ("claude-sonnet-5",               "Sonnet"),
    ])
    func family(id: String, expected: String) {
        #expect(ModelNaming.family(for: id) == expected)
    }

    @Test("codex wins over gpt so gpt-5-codex is not filed as plain GPT")
    func codexBeatsGPT() {
        #expect(ModelNaming.family(for: "gpt-5-codex") == "Codex")
        #expect(ModelNaming.family(for: "gpt-5") == "GPT")
    }

    @Test("date stamps are not read as version components", arguments: [
        ("claude-opus-4-5-20251101",   "Opus 4.5"),
        ("claude-haiku-4-5-20251001",  "Haiku 4.5"),
        ("claude-opus-4-8",            "Opus 4.8"),
        ("claude-sonnet-5",            "Sonnet 5"),
    ])
    func shortName(id: String, expected: String) {
        #expect(ModelNaming.short(for: id) == expected)
    }

    @Test("unknown models degrade to something printable, never empty")
    func unknownDegrades() {
        let label = ModelNaming.short(for: "vendor-newthing-2-1")
        #expect(!label.isEmpty)
        #expect(label.contains("Newthing"))
    }

    @Test("opus-class detection drives the separate weekly allowance")
    func opusClass() {
        #expect(ModelNaming.isOpusClass("claude-opus-4-8"))
        #expect(!ModelNaming.isOpusClass("claude-sonnet-5"))
    }
}

@Suite("Token counts")
struct TokenCountsTests {

    /// The real sampled turn: input_tokens=2 while cache_read=45811. Proves why the raw
    /// `input` field must never be shown as "tokens in".
    @Test("inputTraffic reflects reality when the raw input field is stale")
    func staleInputField() {
        let t = TokenCounts(input: 2, output: 495, cacheCreation: 7817, cacheRead: 45811)
        #expect(t.inputTraffic == 53630)
        #expect(t.total == 54125)
        #expect(t.cacheHitRate > 0.85)
    }

    @Test("thinking tokens carve out of output rather than adding to it")
    func thinkingIsSubsetOfOutput() {
        let t = TokenCounts(output: 495, thinking: 300)
        #expect(t.visibleOutput == 195)
        #expect(t.total == 495)
    }

    @Test("summing preserves the ephemeral cache split needed for correct pricing")
    func additionKeepsSplit() {
        let a = TokenCounts(cacheCreation: 100, cacheCreation5m: 60, cacheCreation1h: 40)
        let b = TokenCounts(cacheCreation: 50,  cacheCreation5m: 50, cacheCreation1h: 0)
        let sum = a + b
        #expect(sum.cacheCreation == 150)
        #expect(sum.cacheCreation5m == 110)
        #expect(sum.cacheCreation1h == 40)
    }
}
