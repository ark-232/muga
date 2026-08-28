import Foundation
import MugaKit

// `muga-statusline` — a statusline command for Claude Code.
//
// Claude Code pipes a JSON payload to its configured statusline command on every turn. That
// payload carries the CLI's own parsed rate-limit figures, which come from the
// `anthropic-ratelimit-unified-*` response headers — the same numbers `/usage` prints. This
// helper captures them for Muga and then gets out of the way.
//
// It CHAINS rather than replaces. If the user already had a statusline command, Muga stores it
// and runs it here, passing the payload through on stdin and its output through on stdout, so
// their statusline looks exactly as it did before. Silently replacing someone's statusline to
// harvest data would be a poor trade for a tool they installed to be helpful.

let payload = FileHandle.standardInput.readDataToEndOfFile()

if let reading = StatuslineReading.parse(payload: payload) {
    reading.write()
}

// Chain to whatever the user had configured before Muga was installed.
let inner = ProcessInfo.processInfo.environment["MUGA_INNER_STATUSLINE"]
    ?? UserDefaults.standard.string(forKey: "muga.innerStatusline")

if let inner, !inner.trimmingCharacters(in: .whitespaces).isEmpty {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", inner]

    let stdin = Pipe()
    process.standardInput = stdin
    process.standardOutput = FileHandle.standardOutput
    process.standardError = FileHandle.standardError

    do {
        try process.run()
        stdin.fileHandleForWriting.write(payload)
        try? stdin.fileHandleForWriting.close()
        process.waitUntilExit()
        exit(process.terminationStatus)
    } catch {
        // A broken inner command must not break the user's statusline entirely.
        FileHandle.standardError.write(Data("muga: inner statusline failed\n".utf8))
    }
}

// No inner command: print something small and useful rather than nothing.
if let reading = StatuslineReading.load(), reading.isFresh,
   let session = reading.sessionFivePercent {
    let pct = Int((session * 100).rounded())
    var line = "session \(pct)%"
    if let ctx = reading.contextUsedPercent {
        line += "  ·  context \(Int((ctx * 100).rounded()))%"
    }
    print(line)
}
