import Foundation

/// Which screen edge the slab attaches to.
public enum SlabEdge: String, Codable, Sendable, CaseIterable, Identifiable {
    case rightEdge
    case leftEdge
    case besideNotch

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .rightEdge:   "Right edge"
        case .leftEdge:    "Left edge"
        case .besideNotch: "Beside the notch"
        }
    }

    public var detail: String {
        switch self {
        case .rightEdge:   "Moulded into the right side of the display."
        case .leftEdge:    "Mirrored onto the left side."
        case .besideNotch: "Hangs from the menu bar next to the camera housing."
        }
    }
}

/// When the slab is on screen.
public enum SlabVisibility: String, Codable, Sendable, CaseIterable, Identifiable {
    case always
    case whenActive
    case hidden

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .always:     "Always"
        case .whenActive: "Only during a session"
        case .hidden:     "Hidden"
        }
    }

    public var detail: String {
        switch self {
        case .always:     "Stays put whenever Muga is running."
        case .whenActive: "Appears when an assistant is working and fades out when it stops."
        case .hidden:     "Menu bar only. Nothing is drawn over your screen."
        }
    }
}

/// One provider's slot in the slab.
public struct ProviderSlot: Codable, Sendable, Hashable, Identifiable {
    public var provider: Provider
    public var enabled: Bool

    public var id: Provider { provider }

    public init(provider: Provider, enabled: Bool = true) {
        self.provider = provider
        self.enabled = enabled
    }
}

/// Everything the user can change.
///
/// Stored as ONE Codable value under ONE key rather than a scatter of `@AppStorage` scalars:
/// the ordered provider list is an array, which `@AppStorage` cannot hold, and splitting
/// related fields across keys invites partially-written state.
public struct Preferences: Codable, Sendable, Hashable {
    public var slots: [ProviderSlot]
    public var edge: SlabEdge
    public var visibility: SlabVisibility
    /// Offset down from the vertical centre of the chosen edge, in points.
    public var verticalOffset: Double
    public var showPercentages: Bool
    public var launchAtLogin: Bool
    /// Seconds of quiet before `whenActive` fades the slab out.
    public var idleFadeSeconds: Double
    /// Opt-in: read the Claude Code OAuth credential to get server-reported figures.
    ///
    /// Off by default and must stay that way. See `AnthropicOAuth` for why.
    public var useAnthropicOAuth: Bool
    /// Collapse to a thin sliver until the pointer approaches.
    public var minimizeWhenIdle: Bool

    public init(slots: [ProviderSlot] = Provider.allCases.map { ProviderSlot(provider: $0) },
                edge: SlabEdge = .rightEdge,
                visibility: SlabVisibility = .always,
                verticalOffset: Double = 0,
                showPercentages: Bool = true,
                launchAtLogin: Bool = false,
                idleFadeSeconds: Double = 90,
                useAnthropicOAuth: Bool = false,
                minimizeWhenIdle: Bool = false) {
        self.slots = slots
        self.edge = edge
        self.visibility = visibility
        self.verticalOffset = verticalOffset
        self.showPercentages = showPercentages
        self.launchAtLogin = launchAtLogin
        self.idleFadeSeconds = idleFadeSeconds
        self.useAnthropicOAuth = useAnthropicOAuth
        self.minimizeWhenIdle = minimizeWhenIdle
    }

    /// Enabled providers, in the user's chosen order.
    public var activeProviders: [Provider] {
        slots.filter(\.enabled).map(\.provider)
    }

    /// Decoding tolerates an older or partial stored value, and reconciles the slot list against
    /// the providers this build actually knows about — otherwise adding a provider in a future
    /// version would leave existing users unable to see it, and removing one would crash on a
    /// stale entry.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let stored = try c.decodeIfPresent([ProviderSlot].self, forKey: .slots) ?? []
        var reconciled = stored.filter { Provider.allCases.contains($0.provider) }
        for p in Provider.allCases where !reconciled.contains(where: { $0.provider == p }) {
            reconciled.append(ProviderSlot(provider: p))
        }
        slots = reconciled.isEmpty ? Provider.allCases.map { ProviderSlot(provider: $0) } : reconciled

        edge = try c.decodeIfPresent(SlabEdge.self, forKey: .edge) ?? .rightEdge
        visibility = try c.decodeIfPresent(SlabVisibility.self, forKey: .visibility) ?? .always
        verticalOffset = try c.decodeIfPresent(Double.self, forKey: .verticalOffset) ?? 0
        showPercentages = try c.decodeIfPresent(Bool.self, forKey: .showPercentages) ?? true
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        idleFadeSeconds = try c.decodeIfPresent(Double.self, forKey: .idleFadeSeconds) ?? 90
        // Defaults to false even if an older stored value is absent: an opt-in must never
        // switch itself on through a decoding fallback.
        useAnthropicOAuth = try c.decodeIfPresent(Bool.self, forKey: .useAnthropicOAuth) ?? false
        minimizeWhenIdle = try c.decodeIfPresent(Bool.self, forKey: .minimizeWhenIdle) ?? false
    }
}

/// Reads and writes `Preferences`. Deliberately tiny; no dependency needed for this much.
public enum PreferencesStore {
    public static let key = "muga.preferences"

    public static func load(from defaults: UserDefaults = .standard) -> Preferences {
        guard let data = defaults.data(forKey: key),
              let prefs = try? JSONDecoder().decode(Preferences.self, from: data)
        else { return Preferences() }
        return prefs
    }

    public static func save(_ prefs: Preferences, to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(prefs) else { return }
        defaults.set(data, forKey: key)
    }
}
