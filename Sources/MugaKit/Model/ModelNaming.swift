import Foundation

/// Turns raw model identifiers into things a human can read in a 300pt panel.
///
/// The identifier set is messier than documentation suggests. Verified live on one machine:
/// `claude-fable-5`, `claude-sonnet-5`, `claude-opus-4-8`, `claude-opus-4-7`, `claude-opus-4-6`,
/// `claude-opus-4-5-20251101`, `claude-sonnet-4-6`, `claude-sonnet-4-5-20250929`,
/// `claude-haiku-4-5-20251001`. Some carry a date suffix, some do not; version separators are
/// hyphens, not dots. Parsing is therefore positional and tolerant rather than table-driven —
/// a new model must degrade to something sensible, never to a crash or an empty label.
public enum ModelNaming {

    /// Coarse bucket for the segmented donut. Point releases collapse together so the
    /// breakdown stays readable instead of fragmenting into slivers.
    public static func family(for modelID: String) -> String {
        let id = modelID.lowercased()

        // Anthropic tiers, longest-token-first so "sonnet" can't shadow anything.
        if id.contains("opus")   { return "Opus" }
        if id.contains("sonnet") { return "Sonnet" }
        if id.contains("haiku")  { return "Haiku" }
        if id.contains("fable")  { return "Fable" }
        if id.contains("mythos") { return "Mythos" }

        // OpenAI. `codex` is checked first: `gpt-5-codex` is a Codex model, not a plain GPT-5.
        if id.contains("codex") { return "Codex" }
        if id.contains("gpt")   { return "GPT" }
        if id.contains("o3") || id.contains("o4") { return "Reasoning" }

        // Unknown model: use the first alphabetic path component rather than the whole
        // identifier, so an unrecognised `vendor-newthing-2-1` reads as "Newthing".
        let parts = id.split(separator: "-").filter { $0.allSatisfy(\.isLetter) }
        if let candidate = parts.dropFirst().first ?? parts.first {
            return candidate.capitalized
        }
        return "Other"
    }

    /// Human label with version, e.g. `claude-opus-4-8` -> "Opus 4.8", `claude-sonnet-5` -> "Sonnet 5".
    /// Trailing date stamps (`-20251101`) are dropped: they are build metadata, not version.
    public static func short(for modelID: String) -> String {
        let fam = family(for: modelID)
        guard let version = version(for: modelID) else { return fam }
        return "\(fam) \(version)"
    }

    /// Extracts the dotted version. `claude-opus-4-5-20251101` -> "4.5" (the 8-digit stamp is
    /// recognised as a date and discarded, not read as a version component).
    public static func version(for modelID: String) -> String? {
        let parts = modelID.lowercased().split(separator: "-").map(String.init)
        var numbers: [String] = []
        for part in parts where part.allSatisfy(\.isNumber) {
            // An 8-digit run is a yyyyMMdd build stamp. Anything shorter is a version segment.
            if part.count >= 8 { continue }
            numbers.append(part)
        }
        guard !numbers.isEmpty else { return nil }
        return numbers.joined(separator: ".")
    }

    /// Whether this model counts against Claude's separate weekly Opus allowance.
    public static func isOpusClass(_ modelID: String) -> Bool {
        family(for: modelID) == "Opus"
    }
}
