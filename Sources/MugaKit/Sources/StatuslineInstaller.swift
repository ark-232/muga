import Foundation

/// Installs and removes Muga's statusline hook in `~/.claude/settings.json`.
///
/// The hook is what turns every percentage in the app from an estimate into the provider's own
/// number, so getting the install right matters. Two rules:
///
/// 1. **Chain, never clobber.** If the user already has a statusline command it is preserved and
///    invoked by the shim, with the payload passed through unchanged. A tool that silently
///    replaced someone's statusline to harvest data would be a bad trade for something installed
///    to be helpful.
/// 2. **Show the change and be reversible.** The caller renders a diff before writing, and
///    uninstall restores exactly what was there — including the case where there was nothing.
public struct StatuslineInstaller: Sendable {

    public enum State: Sendable, Equatable {
        case notInstalled
        case installed
        /// Something is configured, but it is not ours and not wrapped by us.
        case foreignCommand(String)
    }

    public enum Failure: Error, Sendable {
        case settingsUnreadable(String)
        case settingsUnwritable(String)
        case helperMissing
    }

    public let settingsURL: URL
    /// Path to the `muga-statusline` helper inside the app bundle.
    public let helperPath: String

    public init(settingsURL: URL? = nil, helperPath: String) {
        self.settingsURL = settingsURL ?? FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".claude/settings.json")
        self.helperPath = helperPath
    }

    /// Key under which the user's previous command is preserved.
    public static let preservedKey = "mugaPreviousStatusLine"

    private func loadSettings() throws(Failure) -> [String: Any] {
        guard FileManager.default.fileExists(atPath: settingsURL.path) else { return [:] }
        guard let data = try? Data(contentsOf: settingsURL) else {
            throw Failure.settingsUnreadable(settingsURL.path)
        }
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else {
            throw Failure.settingsUnreadable("settings.json is not a JSON object")
        }
        return dict
    }

    public func state() -> State {
        guard let settings = try? loadSettings() else { return .notInstalled }
        guard let line = settings["statusLine"] as? [String: Any],
              let command = line["command"] as? String else { return .notInstalled }
        if command.contains("muga-statusline") { return .installed }
        return .foreignCommand(command)
    }

    /// The command that will be written.
    public var command: String { "\"\(helperPath)\"" }

    /// A human-readable preview of the change, for the confirmation UI.
    public func plan() -> String {
        switch state() {
        case .installed:
            return "Already installed."
        case .notInstalled:
            return """
            ~/.claude/settings.json

              + "statusLine": { "type": "command", "command": "\(helperPath)" }
            """
        case let .foreignCommand(existing):
            return """
            ~/.claude/settings.json

              - "command": "\(existing)"
              + "command": "\(helperPath)"

            Your existing statusline is preserved and will still run — Muga passes the
            payload through to it and prints its output unchanged.
            """
        }
    }

    public func install() throws(Failure) {
        guard FileManager.default.isExecutableFile(atPath: helperPath) else {
            throw Failure.helperMissing
        }
        var settings = try loadSettings()

        // Preserve whatever was there, so uninstall can put it back exactly.
        if case let .foreignCommand(existing) = state() {
            settings[Self.preservedKey] = existing
            UserDefaults.standard.set(existing, forKey: "muga.innerStatusline")
        }

        settings["statusLine"] = ["type": "command", "command": helperPath]
        try write(settings)
    }

    public func uninstall() throws(Failure) {
        var settings = try loadSettings()

        if let previous = settings[Self.preservedKey] as? String {
            settings["statusLine"] = ["type": "command", "command": previous]
            settings.removeValue(forKey: Self.preservedKey)
        } else {
            // Nothing was there before Muga, so leave nothing behind.
            settings.removeValue(forKey: "statusLine")
        }
        UserDefaults.standard.removeObject(forKey: "muga.innerStatusline")
        try write(settings)
    }

    private func write(_ settings: [String: Any]) throws(Failure) {
        guard let data = try? JSONSerialization.data(
            withJSONObject: settings,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        else { throw Failure.settingsUnwritable("could not serialise settings") }

        let dir = settingsURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // Back up before touching a file the user's own tooling depends on.
        if FileManager.default.fileExists(atPath: settingsURL.path) {
            let backup = settingsURL.appendingPathExtension("muga-backup")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.copyItem(at: settingsURL, to: backup)
        }

        do {
            try data.write(to: settingsURL, options: .atomic)
        } catch {
            throw Failure.settingsUnwritable(error.localizedDescription)
        }
    }
}
