import AppKit
import MugaKit

// M1 diagnostic: prove the engine against the real corpus before any UI exists.
let store = TranscriptStore()
let table = PricingTable.bundled()

let t0 = Date()
let sevenDaysAgo = Date().addingTimeInterval(-7 * 24 * 3600)
let files = store.discover(modifiedSince: sevenDaysAgo)
let discoverTime = Date().timeIntervalSince(t0)

let totalBytes = files.reduce(UInt64(0)) { $0 + $1.size }
print("discover: \(files.count) files, \(ByteCountFormatter.string(fromByteCount: Int64(totalBytes), countStyle: .file)) in \(String(format: "%.2fs", discoverTime))")
print("  subagent files: \(files.filter(\.isSubagent).count)  main: \(files.filter { !$0.isSubagent }.count)")

let t1 = Date()
let roll = store.rollup(files: files, since: sevenDaysAgo)
let parseTime = Date().timeIntervalSince(t1)

print("\nparse: \(roll.recordCount) usage records in \(String(format: "%.2fs", parseTime))")
if parseTime > 0 {
    let mbps = Double(totalBytes) / 1_048_576.0 / parseTime
    print("  throughput: \(String(format: "%.0f MB/s", mbps))")
}
print("  unique requests after dedup: \(roll.uniqueRequests)")

print("\ntokens (last 7 days):")
let t = roll.total
print("  input traffic: \(t.inputTraffic.formatted())   (raw input field: \(t.input.formatted()))")
print("  output:        \(t.output.formatted())  of which thinking: \(t.thinking.formatted())")
print("  cache read:    \(t.cacheRead.formatted())")
print("  cache write:   \(t.cacheCreation.formatted())  (5m: \(t.cacheCreation5m.formatted()) / 1h: \(t.cacheCreation1h.formatted()))")
print("  cache hit rate: \(String(format: "%.1f%%", t.cacheHitRate * 100))")

print("\nmain vs subagent:")
print("  main:     \(roll.main.total.formatted()) tokens")
print("  subagent: \(roll.subagent.total.formatted()) tokens  (\(String(format: "%.0f%%", roll.total.total > 0 ? Double(roll.subagent.total) / Double(roll.total.total) * 100 : 0)) of all spend)")

print("\nby model:")
var totalCost = 0.0
for m in roll.models(pricedWith: table) {
    totalCost += m.costUSD
    print("  \(m.shortName.padding(toLength: 14, withPad: " ", startingAt: 0)) \(m.tokens.total.formatted().padding(toLength: 14, withPad: " ", startingAt: 0)) $\(String(format: "%.2f", m.costUSD))")
}
print("  TOTAL cost: $\(String(format: "%.2f", totalCost))")

print("\ntop projects:")
for (proj, tok) in roll.byProject.sorted(by: { $0.value.total > $1.value.total }).prefix(8) {
    let label = TranscriptStore.projectLabel(proj)
    let share = roll.total.total > 0 ? Double(tok.total) / Double(roll.total.total) * 100 : 0
    print("  \(label.padding(toLength: 24, withPad: " ", startingAt: 0)) \(tok.total.formatted().padding(toLength: 14, withPad: " ", startingAt: 0)) \(String(format: "%.1f%%", share))")
}
