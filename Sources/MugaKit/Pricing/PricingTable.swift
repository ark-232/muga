import Foundation

/// Per-token rates for one model, in USD per token.
///
/// A missing rate is `0`, never a guess. Inventing a plausible-looking rate for an unknown
/// model would produce a confident wrong number, which is worse than an obvious zero.
public struct ModelRates: Codable, Sendable, Hashable {
    public var input: Double
    public var output: Double
    public var cacheWrite: Double
    /// Writes to the 1-hour ephemeral cache cost more than the 5-minute default —
    /// verified upstream: Opus 4.8 is $10/Mtok at 1h against $6.25/Mtok at 5m, a 1.6x
    /// difference. Tools that collapse the two overcharge or undercharge every long session.
    public var cacheWrite1h: Double
    public var cacheRead: Double
    public var maxInput: Int
    public var maxOutput: Int

    enum CodingKeys: String, CodingKey {
        case input = "in", output = "out"
        case cacheWrite, cacheWrite1h, cacheRead, maxInput, maxOutput
    }

    public init(input: Double = 0, output: Double = 0, cacheWrite: Double = 0,
                cacheWrite1h: Double = 0, cacheRead: Double = 0,
                maxInput: Int = 0, maxOutput: Int = 0) {
        self.input = input
        self.output = output
        self.cacheWrite = cacheWrite
        self.cacheWrite1h = cacheWrite1h
        self.cacheRead = cacheRead
        self.maxInput = maxInput
        self.maxOutput = maxOutput
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        input        = try c.decodeIfPresent(Double.self, forKey: .input) ?? 0
        output       = try c.decodeIfPresent(Double.self, forKey: .output) ?? 0
        cacheWrite   = try c.decodeIfPresent(Double.self, forKey: .cacheWrite) ?? 0
        cacheRead    = try c.decodeIfPresent(Double.self, forKey: .cacheRead) ?? 0
        maxInput     = try c.decodeIfPresent(Int.self, forKey: .maxInput) ?? 0
        maxOutput    = try c.decodeIfPresent(Int.self, forKey: .maxOutput) ?? 0
        // Fall back to the 5-minute rate when the 1-hour tier isn't published, rather than
        // to zero — otherwise 1h cache writes would silently become free.
        cacheWrite1h = try c.decodeIfPresent(Double.self, forKey: .cacheWrite1h) ?? cacheWrite
    }

    public var isEmpty: Bool { input == 0 && output == 0 }
}

/// The bundled price list, with optional refresh from upstream.
public struct PricingTable: Sendable {
    public let models: [String: ModelRates]
    public let generated: String

    public init(models: [String: ModelRates], generated: String = "") {
        self.models = models
        self.generated = generated
    }

    private struct Document: Codable {
        var generated: String?
        var modelCount: Int?
        var models: [String: ModelRates]
    }

    /// Loads the table bundled with the package. Never throws in normal operation; a corrupt
    /// bundle degrades to an empty table so the app still runs and simply shows no cost.
    public static func bundled() -> PricingTable {
        guard let url = Bundle.module.url(forResource: "model-prices", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let doc = try? JSONDecoder().decode(Document.self, from: data)
        else {
            return PricingTable(models: [:])
        }
        return PricingTable(models: doc.models, generated: doc.generated ?? "")
    }

    public static func decode(_ data: Data) throws -> PricingTable {
        let doc = try JSONDecoder().decode(Document.self, from: data)
        return PricingTable(models: doc.models, generated: doc.generated ?? "")
    }

    /// Resolves rates for a model identifier, tolerating the naming drift seen in real
    /// transcripts: exact match first, then a date-suffix-stripped match, then the closest
    /// same-family prefix. A brand-new point release therefore prices at its family's rate
    /// instead of silently costing nothing.
    public func rates(for modelID: String) -> ModelRates? {
        if let exact = models[modelID] { return exact }

        let lower = modelID.lowercased()
        if let exact = models[lower] { return exact }

        // Strip a trailing yyyyMMdd build stamp: claude-opus-4-5-20251101 -> claude-opus-4-5
        let parts = lower.split(separator: "-")
        if let last = parts.last, last.count >= 8, last.allSatisfy(\.isNumber) {
            let stripped = parts.dropLast().joined(separator: "-")
            if let hit = models[stripped] { return hit }
        }

        // Same-family fallback. An unknown point release (`claude-opus-4-9`, shipped after
        // this table was generated) must price at the Opus rate, not at zero. Prefer a
        // prefix relationship where one exists, otherwise take the highest-versioned known
        // sibling — rates within a family move slowly, so the newest sibling is the best
        // available estimate.
        let family = ModelNaming.family(for: modelID)
        guard family != "Other" else { return nil }

        let siblings = models.keys.filter { ModelNaming.family(for: $0) == family }
        guard !siblings.isEmpty else { return nil }

        for key in siblings.sorted(by: { $0.count > $1.count })
        where lower.hasPrefix(key) || key.hasPrefix(lower) {
            return models[key]
        }

        // Only fall back for identifiers that look like the same vendor's naming scheme,
        // so an arbitrary string can't accidentally inherit a real model's price.
        guard let vendorPrefix = lower.split(separator: "-").first,
              siblings.contains(where: { $0.hasPrefix(vendorPrefix) })
        else { return nil }

        let newest = siblings.max { a, b in
            versionKey(a).lexicographicallyPrecedes(versionKey(b))
        }
        return newest.flatMap { models[$0] }
    }

    /// Numeric version components, for ordering siblings. `claude-opus-4-8` -> [4, 8].
    private func versionKey(_ id: String) -> [Int] {
        id.split(separator: "-")
            .compactMap { $0.count < 8 ? Int($0) : nil }
    }

    /// Cost in USD for a set of token counts against one model.
    ///
    /// Prices the ephemeral cache split explicitly. When a provider reports only the flat
    /// `cacheCreation` total (no 5m/1h breakdown), the whole amount is charged at the
    /// cheaper 5-minute rate — deliberately conservative, so we under-report rather than
    /// invent charges the user never incurred.
    public func cost(of tokens: TokenCounts, model modelID: String) -> Double {
        guard let r = rates(for: modelID) else { return 0 }

        let split = tokens.cacheCreation5m + tokens.cacheCreation1h
        let writeCost: Double
        if split > 0 {
            writeCost = Double(tokens.cacheCreation5m) * r.cacheWrite
                      + Double(tokens.cacheCreation1h) * r.cacheWrite1h
        } else {
            writeCost = Double(tokens.cacheCreation) * r.cacheWrite
        }

        return Double(tokens.input)     * r.input
             + Double(tokens.output)    * r.output
             + Double(tokens.cacheRead) * r.cacheRead
             + writeCost
    }
}
