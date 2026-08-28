import Foundation

// `muga-cli` is the headless companion to the app: it answers "what does the engine actually
// see on this machine?" without launching a UI. Kept as its own executable because running the
// async engine from inside a SwiftUI App's initialiser deadlocks against the main actor.

let args = Array(CommandLine.arguments.dropFirst())

switch args.first {
case "diagnose", nil:
    await Diagnose.run()
case "--help", "-h", "help":
    print("""
    muga-cli — diagnostics for Muga

      diagnose   Report what the engine reads from local transcripts (default)
      help       This message

    Prints counts, shapes and totals only. Never prompt content or credentials.
    """)
default:
    FileHandle.standardError.write(Data("unknown command: \(args[0])\n".utf8))
    exit(2)
}
