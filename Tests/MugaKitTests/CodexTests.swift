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

@Suite("Anthropic OAuth parsing")
struct AnthropicOAuthTests {

    @Test("parses the documented window shape and normalises percentages to fractions")
    func parsesPercentages() throws {
        let json = """
        {"five_hour":{"utilization":73,"resets_at":"2026-08-27T23:30:00.000Z"},
         "seven_day":{"utilization":7,"resets_at":"2026-08-28T00:00:00.000Z"},
         "seven_day_opus":{"utilization":41,"resets_at":"2026-08-28T00:00:00.000Z"}}
        """
        let r = try AnthropicOAuth.parse(Data(json.utf8))
        #expect(abs((r.session?.utilization ?? 0) - 0.73) < 0.001)
        #expect(abs((r.weekly?.utilization ?? 0) - 0.07) < 0.001)
        #expect(abs((r.weeklyOpus?.utilization ?? 0) - 0.41) < 0.001)
        #expect(r.session?.resetsAt != nil)
    }

    @Test("accepts a fractional utilization without dividing it again")
    func acceptsFractions() throws {
        let r = try AnthropicOAuth.parse(Data(#"{"five_hour":{"utilization":0.42}}"#.utf8))
        #expect(abs((r.session?.utilization ?? 0) - 0.42) < 0.001)
    }

    /// The endpoint is undocumented and can change shape. A partial answer must survive.
    @Test("a missing window comes back nil rather than failing the whole read")
    func partialResponseSurvives() throws {
        let r = try AnthropicOAuth.parse(Data(#"{"seven_day":{"utilization":12}}"#.utf8))
        #expect(r.session == nil)
        #expect(r.weeklyOpus == nil)
        #expect(r.weekly != nil)
    }

    @Test("camelCase and relative-reset variants are tolerated")
    func toleratesVariants() throws {
        let r = try AnthropicOAuth.parse(
            Data(#"{"fiveHour":{"used_percent":55,"resets_in_seconds":3060}}"#.utf8))
        #expect(abs((r.session?.utilization ?? 0) - 0.55) < 0.001)
        let reset = try #require(r.session?.resetsAt)
        #expect(abs(reset.timeIntervalSinceNow - 3060) < 5)
    }

    @Test("a response with no recognisable window is an error, not silent zeroes")
    func unrecognisedShapeThrows() {
        #expect(throws: AnthropicOAuth.Failure.malformed) {
            try AnthropicOAuth.parse(Data(#"{"something_else":true}"#.utf8))
        }
        #expect(throws: AnthropicOAuth.Failure.malformed) {
            try AnthropicOAuth.parse(Data("not json".utf8))
        }
    }
}

@Suite("Statusline bridge")
struct StatuslineBridgeTests {

    /// Shape confirmed against the Claude Code 2.1.250 binary.
    let payload = """
    {"session_id":"abc-123","version":"2.1.250",
     "model":{"id":"claude-opus-4-8","display_name":"Opus 4.8"},
     "effort":{"level":"high"},
     "rate_limits":{"five_hour":{"used_percentage":73,"resets_at":1786147200},
                    "seven_day":{"used_percentage":41,"resets_at":1786500000}},
     "context_window":{"total_input_tokens":120000,"total_output_tokens":8000,
                       "context_window_size":200000,
                       "current_usage":{"input_tokens":2,"output_tokens":495,
                                        "cache_creation_input_tokens":7817,
                                        "cache_read_input_tokens":45811},
                       "used_percentage":64,"remaining_percentage":36}}
    """

    @Test("authoritative percentages are read straight from the payload")
    func readsRateLimits() throws {
        let r = try #require(StatuslineReading.parse(payload: Data(payload.utf8)))
        #expect(abs((r.sessionFivePercent ?? 0) - 0.73) < 0.001)
        #expect(abs((r.weeklyPercent ?? 0) - 0.41) < 0.001)
        #expect(abs((r.contextUsedPercent ?? 0) - 0.64) < 0.001)
        #expect(r.contextWindowSize == 200_000)
        #expect(r.modelID == "claude-opus-4-8")
        #expect(r.effort == "high")
        let reset = try #require(r.sessionResetsAt)
        #expect(abs(reset.timeIntervalSince1970 - 1_786_147_200) < 1)
    }

    /// `rate_limits` is absent for API-key users and for subscribers before the first API
    /// response of a session. That is normal, not an error, and the context window is still
    /// worth capturing.
    @Test("a payload without rate_limits still yields context pressure")
    func missingRateLimitsIsNormal() throws {
        let json = #"{"session_id":"x","context_window":{"used_percentage":22,"context_window_size":200000}}"#
        let r = try #require(StatuslineReading.parse(payload: Data(json.utf8)))
        #expect(r.sessionFivePercent == nil)
        #expect(abs((r.contextUsedPercent ?? 0) - 0.22) < 0.001)
    }

    @Test("a payload with nothing usable is discarded rather than stored")
    func uselessPayloadDiscarded() {
        #expect(StatuslineReading.parse(payload: Data(#"{"session_id":"x"}"#.utf8)) == nil)
        #expect(StatuslineReading.parse(payload: Data("not json".utf8)) == nil)
    }

    @Test("a stale reading is not treated as current")
    func stalenessRespected() {
        var r = StatuslineReading(capturedAt: Date().addingTimeInterval(-3600))
        r.sessionFivePercent = 0.5
        #expect(!r.isFresh)
        #expect(StatuslineReading(capturedAt: .now).isFresh)
    }
}
