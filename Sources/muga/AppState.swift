import SwiftUI
import MugaKit

/// UI-facing state. Everything the views read lives here and only here.
///
/// `@Observable` classes are not implicitly main-actor isolated, and mutating one from a
/// background task is a Swift 6 error rather than a subtle race, so the isolation is explicit.
/// Providers do their heavy reading off-actor and hand back a value type; the single hop
/// happens at the assignment below.
@Observable
@MainActor
final class AppState {
    var claude: UsageSnapshot = UsageSnapshot(provider: .claude)
    var codex: UsageSnapshot = UsageSnapshot(provider: .codex)

    var isExpanded = false
    var isHovering = false
    var lastRefresh: Date?
    var isRefreshing = false

    /// Providers shown in the pill, in display order.
    var visibleProviders: [Provider] { [.claude, .codex] }

    func snapshot(for provider: Provider) -> UsageSnapshot {
        switch provider {
        case .claude: claude
        case .codex:  codex
        }
    }

    /// True when nothing is happening anywhere — the pill should go quiet.
    var isIdle: Bool { !claude.isActive && !codex.isActive }

    private let claudeProvider = ClaudeProvider()
    private let codexProvider = CodexProvider()
    private var refreshTask: Task<Void, Never>?

    /// Periodic refresh.
    ///
    /// A `Task.sleep` loop rather than a `Timer`: it is cancellable, actor-isolated, and does
    /// not need a run loop. The cadence is deliberately slow because a full read is expensive
    /// (~2.6 s for a week of history); live responsiveness will come from watching the hot
    /// file, not from polling harder.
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

        // Both providers read independently; a failure or absence of one must not blank the
        // other, so they are awaited as separate tasks rather than in sequence.
        async let claudeSnap = claudeProvider.snapshot()
        async let codexSnap = codexProvider.snapshot()
        let (c, x) = await (claudeSnap, codexSnap)

        withAnimation(Theme.ringValue) {
            claude = c
            codex = x
        }
        lastRefresh = .now
    }
}
