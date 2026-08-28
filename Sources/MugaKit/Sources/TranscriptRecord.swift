import Foundation

/// One usage-bearing turn parsed out of a Claude Code transcript.
///
/// Parsing is deliberately hand-rolled over `JSONSerialization` rather than `Codable`. The
/// transcript schema is undocumented and drifts between CLI releases; a `Codable` struct
/// throws on the first unexpected shape and loses the whole line. Here an unknown or missing
/// key costs one field, never the record, and never the file.
public struct TranscriptRecord: Sendable, Hashable {
    public let requestID: String?
    public let sessionID: String?
    public let modelID: String
    public let timestamp: Date
    public let tokens: TokenCounts
    /// True when the turn came from a subagent rather than the main conversation.
    public let isSubagent: Bool

    /// Readable name of the subagent that produced this turn, when there was one.
    ///
    /// Verified present in real transcripts with values like `general-purpose`, `Explore`,
    /// `plan-critic`, `code-explorer`, `workflow-subagent`. Subagents are the majority of spend
    /// on a heavy user's machine and no other tracker names them, so this single field turns
    /// "62% went somewhere" into "62% went to these, by name".
    public let agentName: String?

    /// Skill in effect for this turn. Values seen: `dataviz`, `ahots`, `task-triage`.
    /// Cost-per-skill appears in no other tool.
    public let skillName: String?

    /// Git branch the work happened on, for cost-per-branch.
    public let gitBranch: String?

    /// HTTP status when the request failed — `429` rate-limited, `529` overloaded.
    public let apiErrorStatus: String?

    /// Tool calls made in this turn, by name.
    public let toolCalls: [String]

    /// Server-side tool usage, billed separately from tokens.
    public let webSearches: Int
    public let webFetches: Int

    public init(requestID: String?, sessionID: String?, modelID: String,
                timestamp: Date, tokens: TokenCounts, isSubagent: Bool,
                agentName: String? = nil, skillName: String? = nil, gitBranch: String? = nil,
                apiErrorStatus: String? = nil, toolCalls: [String] = [],
                webSearches: Int = 0, webFetches: Int = 0) {
        self.requestID = requestID
        self.sessionID = sessionID
        self.modelID = modelID
        self.timestamp = timestamp
        self.tokens = tokens
        self.isSubagent = isSubagent
        self.agentName = agentName
        self.skillName = skillName
        self.gitBranch = gitBranch
        self.apiErrorStatus = apiErrorStatus
        self.toolCalls = toolCalls
        self.webSearches = webSearches
        self.webFetches = webFetches
    }

    /// Transcripts carry ISO-8601 with fractional seconds (`2026-06-02T06:55:36.392Z`).
    ///
    /// `ISO8601DateFormatter` is a reference type and not `Sendable`, so a shared static
    /// instance is a data race the Swift 6 compiler rejects outright. `Date.ISO8601FormatStyle`
    /// is a value type and safe to share across concurrent parses.
    private static let isoFractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let isoPlain = Date.ISO8601FormatStyle()

    static func parseDate(_ s: String) -> Date? {
        if let d = try? isoFractional.parse(s) { return d }
        return try? isoPlain.parse(s)
    }

    /// A rate-limit refusal, which carries no usage of its own.
    ///
    /// Claude Code records a 429 or 529 as a SYNTHETIC assistant turn: `model` is
    /// `"<synthetic>"` and every token field is zero. The usage parser drops those on purpose,
    /// which meant refusals were invisible to it — verified across all 39 such records in a real
    /// corpus, 100% of them synthetic. They have to be read separately, before that guard.
    public struct Refusal: Sendable, Hashable {
        public let status: String
        public let timestamp: Date
        public var isRateLimit: Bool { status == "429" }
        /// 529 is Anthropic's servers being overloaded. It says nothing about the user's quota.
        public var isOverload: Bool { status == "529" }
    }

    public static func parseRefusal(line: Data) -> Refusal? {
        guard let obj = try? JSONSerialization.jsonObject(with: line),
              let rec = obj as? [String: Any] else { return nil }
        guard let status = rec["apiErrorStatus"].map({ "\($0)" }), !status.isEmpty else { return nil }
        let ts = (rec["timestamp"] as? String).flatMap(parseDate) ?? .distantPast
        return Refusal(status: status, timestamp: ts)
    }

    /// Parses one NDJSON line. Returns nil for anything that isn't a usage-bearing assistant
    /// turn — user records, summaries, meta lines, malformed JSON.
    ///
    /// `pathIsSubagent` comes from the file's location because it is more reliable than any
    /// in-record flag: subagent transcripts live under `.../subagents/`, and that holds even
    /// for older records written before `isSidechain` existed.
    public static func parse(line: Data, pathIsSubagent: Bool) -> TranscriptRecord? {
        guard let obj = try? JSONSerialization.jsonObject(with: line),
              let rec = obj as? [String: Any],
              rec["type"] as? String == "assistant",
              let message = rec["message"] as? [String: Any],
              let model = message["model"] as? String
        else { return nil }

        // Synthetic placeholder emitted when a request never reached a model. It carries no
        // real spend and would otherwise inflate counts.
        guard model != "<synthetic>" else { return nil }

        guard let usage = message["usage"] as? [String: Any] else { return nil }

        func int(_ key: String, in d: [String: Any]) -> Int {
            if let i = d[key] as? Int { return i }
            if let d2 = d[key] as? Double { return Int(d2) }
            return 0
        }

        let creation = usage["cache_creation"] as? [String: Any] ?? [:]
        let outDetails = usage["output_tokens_details"] as? [String: Any] ?? [:]

        let tokens = TokenCounts(
            input:           int("input_tokens", in: usage),
            output:          int("output_tokens", in: usage),
            cacheCreation:   int("cache_creation_input_tokens", in: usage),
            cacheRead:       int("cache_read_input_tokens", in: usage),
            cacheCreation5m: int("ephemeral_5m_input_tokens", in: creation),
            cacheCreation1h: int("ephemeral_1h_input_tokens", in: creation),
            thinking:        int("thinking_tokens", in: outDetails)
        )

        // A turn with no tokens at all is noise, not spend.
        guard tokens.total > 0 else { return nil }

        let ts = (rec["timestamp"] as? String).flatMap(parseDate) ?? .distantPast

        let sidechain = (rec["isSidechain"] as? Bool) ?? false
        let hasAgentID = rec["agentId"] != nil

        let serverTools = usage["server_tool_use"] as? [String: Any] ?? [:]

        // Tool names invoked this turn, for the error/usage breakdown.
        var tools: [String] = []
        if let content = message["content"] as? [[String: Any]] {
            for block in content where (block["type"] as? String) == "tool_use" {
                if let name = block["name"] as? String { tools.append(name) }
            }
        }

        return TranscriptRecord(
            requestID:  rec["requestId"] as? String,
            sessionID:  (rec["sessionId"] as? String) ?? (rec["session_id"] as? String),
            modelID:    model,
            timestamp:  ts,
            tokens:     tokens,
            isSubagent: pathIsSubagent || sidechain || hasAgentID,
            agentName:  rec["attributionAgent"] as? String,
            skillName:  rec["attributionSkill"] as? String,
            gitBranch:  (rec["gitBranch"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            apiErrorStatus: rec["apiErrorStatus"].map { "\($0)" },
            toolCalls:  tools,
            webSearches: int("web_search_requests", in: serverTools),
            webFetches:  int("web_fetch_requests", in: serverTools)
        )
    }
}
