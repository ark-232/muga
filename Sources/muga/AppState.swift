import SwiftUI
import MugaKit

/// UI-facing state. Everything the views read lives here and only here.
///
/// `@Observable` classes are not implicitly main-actor isolated, and mutating one from a
/// background task is a Swift 6 error rather than a subtle race, so the isolation is explicit.
/// Providers do their heavy reading off-actor and hand back value types; the single hop happens
/// at the assignments in `refresh()`.
@Observable
@MainActor
final class AppState {
    var claude = UsageSnapshot(provider: .claude)
    var codex = UsageSnapshot(provider: .codex)

    /// The pointer is within the slab's hit region.
    var isPointerInside = false

    /// Collapsed to a sliver. Only ever true when the preference is on and nothing is pinned.
    var isMinimized: Bool {
        preferences.minimizeWhenIdle && !isPointerInside && detailProvider == nil
    }

    /// Which ring the pointer is over, if any. Drives the callout.
    var hoveredProvider: Provider?
    /// Which ring was clicked, if any. Drives the expanded detail inside the callout.
    var detailProvider: Provider?
    /// Ring centre Y within the slab, reported by the layout, so the tail points correctly.
    var ringAnchors: [Provider: CGFloat] = [:]
    /// The slab's rect in the panel's SwiftUI (top-left origin) coordinate space.
    var slabRect: CGRect = .zero

    /// Which ring a pointer position falls on.
    ///
    /// Takes a point already converted to top-left origin coordinates. Picks the nearest ring
    /// centre within a tolerance rather than requiring an exact hit, so the gap between two
    /// rings resolves to whichever is closer instead of dismissing the callout.
    func provider(atSlabY y: CGFloat) -> Provider? {
        let relative = y - slabRect.minY
        var best: (Provider, CGFloat)?
        for (provider, anchor) in ringAnchors {
            let distance = abs(anchor - relative)
            if best == nil || distance < best!.1 { best = (provider, distance) }
        }
        guard let (provider, distance) = best, distance < 46 else { return nil }
        return provider
    }

    var lastRefresh: Date?
    var isRefreshing = false

    var preferences: Preferences {
        didSet {
            guard preferences != oldValue else { return }
            PreferencesStore.save(preferences)
            onPreferencesChanged?(preferences)
        }
    }

    /// Called when preferences change so the delegate can move or rebuild the panels. Set by
    /// the delegate; kept as a closure so AppState has no knowledge of AppKit.
    var onPreferencesChanged: ((Preferences) -> Void)?

    init(preferences: Preferences = PreferencesStore.load()) {
        self.preferences = preferences
    }

    /// A state seeded with a fixed snapshot, for rendering marketing shots and previews without
    /// touching the user's real data.
    static func demo(_ snapshot: UsageSnapshot) -> AppState {
        var prefs = Preferences()
        prefs.slots = [ProviderSlot(provider: .claude, enabled: true),
                       ProviderSlot(provider: .codex, enabled: false)]
        let state = AppState(preferences: prefs)
        state.claude = snapshot
        return state
    }

    var orderedProviders: [Provider] { preferences.activeProviders }

    func snapshot(for provider: Provider) -> UsageSnapshot {
        switch provider {
        case .claude: claude
        case .codex:  codex
        }
    }

    /// The provider whose callout should be showing.
    var calloutProvider: Provider? { detailProvider ?? hoveredProvider }

    var isIdle: Bool { !claude.isActive && !codex.isActive }

    /// Whether the slab should be on screen at all, per the visibility preference.
    var shouldShowSlab: Bool {
        switch preferences.visibility {
        case .always:     true
        case .hidden:     false
        case .whenActive: !isIdle || withinIdleGrace
        }
    }

    /// Keeps the slab up briefly after work stops, so it doesn't flicker between turns.
    private var withinIdleGrace: Bool {
        guard let last = lastActivity else { return false }
        return Date().timeIntervalSince(last) < preferences.idleFadeSeconds
    }

    private var lastActivity: Date?

    func hoverProvider(_ provider: Provider?) {
        // A pinned detail is not a hover state and must not follow the pointer. Once the user
        // has clicked a ring open, moving the mouse away has to leave it there — otherwise the
        // extra data is unreadable, because reading it means moving the pointer off the slab.
        guard detailProvider == nil else { return }
        withAnimation(provider == nil ? Theme.collapse : Theme.peek) {
            hoveredProvider = provider
        }
    }

    func toggleDetail(for provider: Provider) {
        withAnimation(detailProvider == provider ? Theme.collapse : Theme.expand) {
            detailProvider = detailProvider == provider ? nil : provider
        }
    }

    /// Called when the pointer leaves the slab. Clears the hover peek only; a pinned detail
    /// survives until it is explicitly dismissed.
    func dismissCallout() {
        guard detailProvider == nil else { return }
        withAnimation(Theme.collapse) { hoveredProvider = nil }
    }

    /// Explicit close: clicking the ring again, clicking away, or Escape.
    func closeDetail() {
        withAnimation(Theme.collapse) {
            detailProvider = nil
            hoveredProvider = nil
        }
    }

    // MARK: Refresh

    private let claudeProvider = ClaudeProvider()
    private let codexProvider = CodexProvider()
    private let oauth = AnthropicOAuth()

    /// Surfaced in Settings when the opt-in path is on but not working.
    var oauthProblem: String?
    private var refreshTask: Task<Void, Never>?

    /// A `Task.sleep` loop rather than a `Timer`: cancellable, actor-isolated, no run loop
    /// needed. The cadence is deliberately slow because a full read costs seconds; live
    /// responsiveness will come from watching the hot file, not from polling harder.
    func startRefreshing(every interval: Duration = .seconds(45)) {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: interval)
            }
        }
    }

    func stopRefreshing() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        // Opt-in only, and a failure here must never degrade the local reading.
        var reported: AnthropicOAuth.Report?
        if preferences.useAnthropicOAuth {
            do {
                reported = try await oauth.fetch()
                oauthProblem = nil
            } catch {
                reported = nil
                oauthProblem = (error as? AnthropicOAuth.Failure)?.userMessage
                    ?? error.localizedDescription
            }
        } else {
            oauthProblem = nil
        }

        // Read independently: one provider being absent or failing must not blank the other.
        async let c = claudeProvider.snapshot(reported: reported)
        async let x = codexProvider.snapshot()
        let (claudeSnap, codexSnap) = await (c, x)

        withAnimation(Theme.ringValue) {
            claude = claudeSnap
            codex = codexSnap
        }
        if claudeSnap.isActive || codexSnap.isActive { lastActivity = .now }
        lastRefresh = .now
    }
}
