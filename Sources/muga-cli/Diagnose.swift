import Foundation
import MugaKit

/// `Muga --diagnose` prints what the engine actually sees.
///
/// Exists because every bug report for a tool like this is really the question "what is on your
/// disk?", and the answer is otherwise invisible. Prints counts, shapes and totals only — never
/// prompt content, file contents, or credentials.
enum Diagnose {
    static func run() async {
        print("Muga diagnostics")
        print(String(repeating: "=", count: 60))

        let table = PricingTable.bundled()
        print("\npricing table: \(table.models.count) models, generated \(table.generated)")

        await claude(table)
        await codex(table)
    }

    private static func claude(_ table: PricingTable) async {
        print("\nCLAUDE")
        print(String(repeating: "-", count: 60))
        let store = TranscriptStore()
        print("root: \(store.root.path)")
        guard FileManager.default.fileExists(atPath: store.root.path) else {
            print("  not present — Claude Code has never run here")
            return
        }

        let t0 = Date()
        let files = store.discover(modifiedSince: Date().addingTimeInterval(-7 * 24 * 3600))
        let bytes = files.reduce(UInt64(0)) { $0 + $1.size }
        print("  files (7d): \(files.count)  (\(files.filter(\.isSubagent).count) subagent)")
        print("  bytes:      \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))")
        print("  discover:   \(String(format: "%.2fs", Date().timeIntervalSince(t0)))")

        let t1 = Date()
        let snap = await ClaudeProvider(pricing: table).snapshot()
        print("  snapshot:   \(String(format: "%.2fs", Date().timeIntervalSince(t1)))")
        report(snap)
    }

    private static func codex(_ table: PricingTable) async {
        print("\nCODEX")
        print(String(repeating: "-", count: 60))
        let provider = CodexProvider(pricing: table)
        print("root: \(provider.sessionsRoot.path)")
        guard FileManager.default.fileExists(atPath: provider.sessionsRoot.path) else {
            print("  not present — Codex has never run here")
            return
        }
        // Widen the window: a machine that has not run Codex recently still proves the parser.
        let recent = provider.discover(modifiedSince: Date().addingTimeInterval(-7 * 24 * 3600))
        let everything = provider.discover(modifiedSince: .distantPast)
        print("  files: \(everything.count) total, \(recent.count) in the last 7 days")
        if recent.isEmpty && !everything.isEmpty {
            print("  (no recent activity; parsing full history to verify the reader)")
        }
        let snap = await provider.snapshot(lookback: everything.isEmpty ? 0 : 3600 * 24 * 3650)
        report(snap)
    }

    private static func report(_ snap: UsageSnapshot) {
        print("  active: \(snap.isActive)")
        for w in snap.windows {
            let mark = w.confidence.isExact ? "reported" : "estimated"
            let reset = w.resetsAt.map { " resets \($0.formatted(.dateTime.month().day().hour().minute()))" } ?? ""
            print("  \(w.kind.label): \(w.percent)% (\(mark))\(reset)")
        }
        let t = snap.totalTokens
        guard t.total > 0 else { print("  no tokens in window"); return }
        print("  tokens: in(traffic) \(t.inputTraffic.formatted()), out \(t.output.formatted()), " +
              "thinking \(t.thinking.formatted()), cacheRead \(t.cacheRead.formatted()), " +
              "cacheWrite \(t.cacheCreation.formatted())")
        print("  cache hit: \(String(format: "%.1f%%", t.cacheHitRate * 100))  " +
              "billable weight: \(t.billableWeight.formatted())")
        if snap.subagentTokens.total > 0 {
            let share = Double(snap.subagentTokens.total) / Double(t.total) * 100
            print("  subagents: \(snap.subagentTokens.total.formatted()) (\(String(format: "%.0f%%", share)))")
        }
        print("  cost: \(String(format: "$%.2f", snap.totalCostUSD))")
        for m in snap.models.prefix(6) {
            print("    \(m.shortName): \(m.tokens.total.formatted()) tokens, \(String(format: "$%.2f", m.costUSD))")
        }

        let i = snap.insights
        guard i.turns > 0 else { return }
        print("\n  INSIGHTS (\(i.turns) turns)")
        for line in i.headlines { print("    • \(line)") }
        if !i.byAgent.isEmpty {
            print("    subagents:")
            for a in i.byAgent.prefix(6) {
                print("      \(a.name): \(String(format: "$%.2f", a.costUSD)) over \(a.turns) turns, \(a.tokens.total.formatted()) tokens")
            }
        }
        if !i.bySkill.isEmpty {
            print("    skills:")
            for a in i.bySkill.prefix(5) {
                print("      \(a.name): \(String(format: "$%.2f", a.costUSD)) over \(a.turns) turns")
            }
        }
        if !i.byBranch.isEmpty {
            print("    branches:")
            for a in i.byBranch.prefix(5) {
                print("      \(a.name): \(String(format: "$%.2f", a.costUSD))")
            }
        }
        if !i.tools.isEmpty {
            print("    tools (by error rate then volume):")
            for t in i.tools.prefix(8) {
                print("      \(t.name): \(t.calls) calls, \(t.errors) errors")
            }
        }
    }
}
