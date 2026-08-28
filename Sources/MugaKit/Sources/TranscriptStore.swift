import Foundation

/// One transcript file on disk.
public struct TranscriptFile: Sendable, Hashable {
    public let url: URL
    /// Decoded working directory, e.g. `/Users/x/Development/muga`.
    public let projectPath: String
    public let isSubagent: Bool
    public let modifiedAt: Date
    public let size: UInt64
}

/// Aggregated usage over some span, keyed the ways the UI needs to slice it.
public struct UsageRollup: Sendable {
    public var byModel: [String: TokenCounts] = [:]
    public var byProject: [String: TokenCounts] = [:]
    public var subagent: TokenCounts = .zero
    public var main: TokenCounts = .zero
    public var total: TokenCounts = .zero
    public var recordCount = 0
    public var uniqueRequests = 0
    public var firstSeen: Date?
    public var lastSeen: Date?

    public init() {}

    mutating func add(_ r: TranscriptRecord, project: String) {
        byModel[r.modelID, default: .zero] += r.tokens
        byProject[project, default: .zero] += r.tokens
        if r.isSubagent { subagent += r.tokens } else { main += r.tokens }
        total += r.tokens
        recordCount += 1
        if r.timestamp != .distantPast {
            if firstSeen == nil || r.timestamp < firstSeen! { firstSeen = r.timestamp }
            if lastSeen == nil || r.timestamp > lastSeen! { lastSeen = r.timestamp }
        }
    }

    public func models(pricedWith table: PricingTable) -> [ModelUsage] {
        byModel
            .map { ModelUsage(modelID: $0.key, tokens: $0.value,
                              costUSD: table.cost(of: $0.value, model: $0.key)) }
            .sorted { $0.tokens.total > $1.tokens.total }
    }
}

/// Discovers and reads Claude Code transcripts.
///
/// The corpus layout is irregular and deeper than commonly documented — see DATA.md. On the
/// machine this was built against there were 1,705 subagent transcripts against 37 main-session
/// files, so anything that globs a fixed depth or assumes one file per session misses roughly
/// 98% of the tokens.
public struct TranscriptStore: Sendable {
    public let root: URL

    public init(root: URL? = nil) {
        self.root = root ?? FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".claude/projects", directoryHint: .isDirectory)
    }

    /// Decodes a project directory name back into a filesystem path.
    ///
    /// Claude Code encodes the cwd by replacing `/` with `-`, which is lossy: a directory whose
    /// own name contains a hyphen is indistinguishable from a path separator. We therefore
    /// recover a *display* path, not a guaranteed-real one, and never use it to touch disk.
    public static func decodeProjectName(_ encoded: String) -> String {
        guard encoded.hasPrefix("-") else { return encoded }
        return "/" + encoded.dropFirst().replacingOccurrences(of: "-", with: "/")
    }

    /// Short label for the UI: the last path component.
    public static func projectLabel(_ encoded: String) -> String {
        let decoded = decodeProjectName(encoded)
        return URL(fileURLWithPath: decoded).lastPathComponent
    }

    /// Every transcript under the root, at any depth.
    ///
    /// Uses a lazy directory enumerator with the resource keys prefetched, so file size and
    /// mtime come from the same stat the walk already performs rather than a second syscall
    /// per file.
    public func discover(modifiedSince cutoff: Date? = nil) -> [TranscriptFile] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles],
            errorHandler: { _, _ in true }   // an unreadable subtree must not abort the scan
        ) else { return [] }

        var out: [TranscriptFile] = []
        for case let url as URL in walker {
            guard url.pathExtension == "jsonl" else { continue }
            guard let v = try? url.resourceValues(forKeys: Set(keys)),
                  v.isRegularFile == true else { continue }

            let mtime = v.contentModificationDate ?? .distantPast
            if let cutoff, mtime < cutoff { continue }

            // The project directory is the first component below the root, regardless of how
            // deeply the file is nested beneath it.
            let rel = url.path.replacingOccurrences(of: root.path + "/", with: "")
            let encodedProject = rel.split(separator: "/").first.map(String.init) ?? "unknown"

            out.append(TranscriptFile(
                url: url,
                projectPath: encodedProject,
                isSubagent: url.path.contains("/subagents/"),
                modifiedAt: mtime,
                size: UInt64(v.fileSize ?? 0)
            ))
        }
        return out
    }

    /// Reads a set of files into a rollup.
    ///
    /// **Dedup keeps the LAST record for a `requestId`, not the first.** Claude Code writes a
    /// record mid-stream and then rewrites it when the turn completes, so the same `requestId`
    /// appears repeatedly — 7,160 of 8,965 requests were repeated in a sampled 7-day window.
    /// The early copies carry a partial `output_tokens` (one observed request went 2 -> 115),
    /// while input and cache figures are settled from the first write. Taking the first
    /// occurrence therefore undercounts output by roughly 4x; taking the last is correct.
    ///
    /// This is why the rollup buffers by request instead of skipping on sight: we cannot know a
    /// record is final until the file ends.
    public func rollup(files: [TranscriptFile], since: Date? = nil) -> UsageRollup {
        // Final record per requestId, plus the project it belongs to.
        var byRequest: [String: (record: TranscriptRecord, project: String)] = [:]
        // Records with no requestId can't be deduped and are always counted.
        var unkeyed: [(TranscriptRecord, String)] = []

        for file in files {
            guard let reader = try? LineReader(url: file.url) else { continue }
            while let line = try? reader.next() {
                guard let rec = TranscriptRecord.parse(line: line, pathIsSubagent: file.isSubagent)
                else { continue }
                if let since, rec.timestamp < since { continue }
                if let rid = rec.requestID {
                    byRequest[rid] = (rec, file.projectPath)   // last write wins
                } else {
                    unkeyed.append((rec, file.projectPath))
                }
            }
        }

        var out = UsageRollup()
        for (_, entry) in byRequest { out.add(entry.record, project: entry.project) }
        for (rec, project) in unkeyed { out.add(rec, project: project) }
        out.uniqueRequests = byRequest.count
        return out
    }

    /// Records plus the tool-error tally that only lives on user records.
    public struct Scan: Sendable {
        public var records: [TranscriptRecord] = []
        /// Tool name -> number of failed results.
        public var toolErrors: [String: Int] = [:]
        /// Rate-limit and overload refusals, which carry no usage and so are invisible to the
        /// usage parser.
        public var refusals: [TranscriptRecord.Refusal] = []
    }

    /// Reads records **and** tool failures in one pass.
    ///
    /// Tool errors cannot be read from assistant records at all: the assistant emits a
    /// `tool_use` block, and the *failure* comes back later on a USER record as a `tool_result`
    /// with `is_error`. Counting error rates therefore means reading both record types and
    /// joining them on `tool_use_id` — which is why a reader that only parses assistant turns
    /// (as every token counter does) reports a 0% error rate no matter how much is failing.
    public func scan(files: [TranscriptFile], since: Date? = nil) -> Scan {
        var byRequest: [String: TranscriptRecord] = [:]
        var unkeyed: [TranscriptRecord] = []
        var toolNameByUseID: [String: String] = [:]
        var errors: [String: Int] = [:]
        var refusals: [TranscriptRecord.Refusal] = []

        for file in files {
            guard let reader = try? LineReader(url: file.url) else { continue }
            while let line = try? reader.next() {
                guard let obj = try? JSONSerialization.jsonObject(with: line),
                      let rec = obj as? [String: Any] else { continue }

                // Refusals are synthetic assistant turns with no usage, so they must be read
                // before the usage parser's guards discard them.
                if let refusal = TranscriptRecord.parseRefusal(line: line) {
                    if since == nil || refusal.timestamp >= since! { refusals.append(refusal) }
                }

                switch rec["type"] as? String {
                case "assistant":
                    // Remember which tool each id refers to, so a later failure can be named.
                    if let message = rec["message"] as? [String: Any],
                       let content = message["content"] as? [[String: Any]] {
                        for block in content where (block["type"] as? String) == "tool_use" {
                            if let id = block["id"] as? String,
                               let name = block["name"] as? String {
                                toolNameByUseID[id] = name
                            }
                        }
                    }
                    guard let parsed = TranscriptRecord.parse(line: line,
                                                              pathIsSubagent: file.isSubagent)
                    else { continue }
                    if let since, parsed.timestamp < since { continue }
                    if let rid = parsed.requestID { byRequest[rid] = parsed }
                    else { unkeyed.append(parsed) }

                case "user":
                    // Apply the same time window as the records, or errors from outside the
                    // period get counted against calls from inside it and a tool can report
                    // more failures than invocations.
                    if let since {
                        let ts = (rec["timestamp"] as? String).flatMap(TranscriptRecord.parseDate)
                        guard let ts, ts >= since else { continue }
                    }
                    guard let message = rec["message"] as? [String: Any],
                          let content = message["content"] as? [[String: Any]] else { continue }
                    for block in content
                    where (block["type"] as? String) == "tool_result"
                        && ((block["is_error"] as? Bool) ?? false) {
                        let id = block["tool_use_id"] as? String
                        let name = id.flatMap { toolNameByUseID[$0] } ?? "unknown"
                        errors[name, default: 0] += 1
                    }

                default: continue
                }
            }
        }

        var scan = Scan()
        scan.records = (Array(byRequest.values) + unkeyed).sorted { $0.timestamp < $1.timestamp }
        scan.toolErrors = errors
        scan.refusals = refusals
        return scan
    }

    /// Deduplicated records, for callers that need the individual turns rather than a sum
    /// (session-block construction, burn-rate forecasting). Same last-write-wins rule.
    public func records(files: [TranscriptFile], since: Date? = nil) -> [TranscriptRecord] {
        var byRequest: [String: TranscriptRecord] = [:]
        var unkeyed: [TranscriptRecord] = []

        for file in files {
            guard let reader = try? LineReader(url: file.url) else { continue }
            while let line = try? reader.next() {
                guard let rec = TranscriptRecord.parse(line: line, pathIsSubagent: file.isSubagent)
                else { continue }
                if let since, rec.timestamp < since { continue }
                if let rid = rec.requestID { byRequest[rid] = rec } else { unkeyed.append(rec) }
            }
        }
        return (Array(byRequest.values) + unkeyed).sorted { $0.timestamp < $1.timestamp }
    }
}
