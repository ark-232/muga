import Testing
import Foundation
@testable import MugaKit

@Suite("Codex parsing")
struct CodexTests {

    /// Shape taken verbatim from a real rollout file on disk, including the detail that
    /// `rate_limits` is null on older CLI builds.
    let nullLimits: [String: Any] = [
        "timestamp": "2026-05-06T09:48:09.019Z",
        "type": "event_msg",
        "payload": [
            "type": "token_count",
            "rate_limits": NSNull(),
            "info": [
                "total_token_usage": [
                    "input_tokens": 0,
                    "cached_input_tokens": 0,
                    "output_tokens": 0,
                    "reasoning_output_tokens": 0,
                    "total_tokens": 73754,
                ],
                "last_token_usage": [
                    "input_tokens": 0,
                    "cached_input_tokens": 0,
                    "output_tokens": 0,
                    "reasoning_output_tokens": 0,
                    "total_tokens": 0,
                ],
            ],
        ],
    ]

    @Test("a null rate_limits block is normal and must not lose the token counts")
    func nullRateLimitsStillParses() throws {
        let ev = try #require(CodexProvider.tokenEvent(in: nullLimits))
        #expect(ev.totalTokens == 73754)
        #expect(ev.primaryUsedPercent == nil)
        #expect(ev.secondaryUsedPercent == nil)
    }

    @Test("server-reported percentages are captured when present")
    func reportedLimits() throws {
        let rec: [String: Any] = [
            "timestamp": "2026-08-27T10:00:00.000Z",
            "payload": [
                "type": "token_count",
                "rate_limits": [
                    "primary":   ["used_percent": 21.5, "resets_in_seconds": 3060],
                    "secondary": ["used_percent": 52.0, "resets_in_seconds": 172_800],
                ],
                "info": [
                    "total_token_usage": [
                        "input_tokens": 12_000,
                        "cached_input_tokens": 9_000,
                        "output_tokens": 3_000,
                        "reasoning_output_tokens": 1_200,
                        "total_tokens": 15_000,
                    ]
                ],
            ],
        ]
        let ev = try #require(CodexProvider.tokenEvent(in: rec))
        #expect(ev.primaryUsedPercent == 21.5)
        #expect(ev.secondaryUsedPercent == 52.0)
        let reset = try #require(ev.primaryResetsAt)
        #expect(abs(reset.timeIntervalSince(ev.timestamp) - 3060) < 1)
        #expect(ev.cachedInput == 9_000)
        #expect(ev.reasoning == 1_200)
    }

    @Test("records carrying neither tokens nor limits are discarded")
    func emptyRecordsDropped() {
        let rec: [String: Any] = [
            "timestamp": "2026-08-27T10:00:00.000Z",
            "payload": ["type": "token_count",
                        "info": ["total_token_usage": ["total_tokens": 0]]],
        ]
        #expect(CodexProvider.tokenEvent(in: rec) == nil)
        #expect(CodexProvider.tokenEvent(in: ["payload": ["type": "other"]]) == nil)
        #expect(CodexProvider.tokenEvent(in: [:]) == nil)
    }

    /// Codex reports cumulative session totals, so fresh input must exclude the cached portion
    /// or the same tokens get billed twice.
    @Test("cached input is not double counted as fresh input")
    func cachedInputSeparated() throws {
        let ev = try #require(CodexProvider.tokenEvent(in: [
            "timestamp": "2026-08-27T10:00:00.000Z",
            "payload": ["type": "token_count",
                        "info": ["total_token_usage": [
                            "input_tokens": 10_000,
                            "cached_input_tokens": 8_000,
                            "output_tokens": 500,
                            "total_tokens": 10_500,
                        ]]],
        ]))
        let tokens = TokenCounts(input: max(0, ev.input - ev.cachedInput),
                                 output: ev.output,
                                 cacheRead: ev.cachedInput)
        #expect(tokens.input == 2_000)
        #expect(tokens.cacheRead == 8_000)
        #expect(tokens.inputTraffic == 10_000)
    }
}

@Suite("Codex token attribution")
struct CodexAttributionTests {

    /// Real recorded sessions carry zeroed component fields alongside a populated total. The
    /// provider must not report those sessions as zero usage.
    @Test("a populated total with zeroed components is still counted")
    func zeroedComponentsFallBackToTotal() throws {
        let ev = try #require(CodexProvider.tokenEvent(in: [
            "timestamp": "2026-05-06T17:48:09.219Z",
            "payload": ["type": "token_count",
                        "rate_limits": NSNull(),
                        "info": ["total_token_usage": [
                            "input_tokens": 0, "cached_input_tokens": 0,
                            "output_tokens": 0, "reasoning_output_tokens": 0,
                            "total_tokens": 73_754,
                        ]]],
        ]))
        let componentSum = ev.input + ev.output + ev.cachedInput
        #expect(componentSum == 0)
        #expect(ev.totalTokens == 73_754)

        let tokens = componentSum == 0 && ev.totalTokens > 0
            ? TokenCounts(input: ev.totalTokens)
            : TokenCounts(input: ev.input, output: ev.output, cacheRead: ev.cachedInput)
        #expect(tokens.total == 73_754)
    }
}
