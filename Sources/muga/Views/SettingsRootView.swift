import SwiftUI
import ServiceManagement
import MugaKit

/// Settings, hosted in a window the delegate owns.
///
/// Three flat, unrelated sections is toolbar-tab territory, not sidebar territory: a sidebar
/// earns its chrome at five or more destinations, and System Settings only moved to one because
/// it has thirty. Sizes and rhythm below follow what crafted Mac utilities actually use —
/// 24pt outer padding, 24pt between sections, 11pt uppercase secondary section headers — rather
/// than SwiftUI's defaults, which are what make a settings pane read as unstyled.
struct SettingsRootView: View {
    @Bindable var state: AppState

    var body: some View {
        TabView {
            Tab("Slab", systemImage: "rectangle.righthalf.inset.filled") {
                SlabPane(state: state)
            }
            Tab("Providers", systemImage: "circle.hexagongrid") {
                ProvidersPane(state: state)
            }
            Tab("About", systemImage: "info.circle") {
                AboutPane()
            }
        }
        .frame(width: Metrics.windowWidth, height: Metrics.windowHeight)
    }
}

enum Metrics {
    static let windowWidth: CGFloat = 600
    static let windowHeight: CGFloat = 486
    static let outerPadding: CGFloat = 24
    static let sectionSpacing: CGFloat = 24
    static let rowSpacing: CGFloat = 10
}

/// Section header: 11pt uppercase semibold secondary, with an optional explanatory line.
/// Replaces `Section("Title")`, whose default styling is the clearest tell of an unstyled form.
struct PaneSection<Content: View>: View {
    let title: String
    var note: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .kerning(0.4)
            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            GroupBox {
                VStack(alignment: .leading, spacing: Metrics.rowSpacing) {
                    content
                }
                .padding(4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// A settings row with a fixed-width leading label, which is what makes a column of controls
/// read as a form rather than a stack of unrelated widgets.
struct SettingRow<Control: View>: View {
    let label: String
    var help: String?
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.system(size: 13))
                .frame(width: 118, alignment: .leading)
            control
            Spacer(minLength: 0)
        }
        .help(help ?? "")
    }
}

// MARK: - Slab

struct SlabPane: View {
    @Bindable var state: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.sectionSpacing) {
                DisplayPreview(state: state)

                PaneSection(title: "Placement") {
                    SettingRow(label: "Position") {
                        Picker("", selection: $state.preferences.edge) {
                            ForEach(SlabEdge.allCases) { Text($0.label).tag($0) }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 190)
                    }
                    Text(state.preferences.edge.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if state.preferences.edge != .besideNotch {
                        Divider().opacity(0.5)
                        SettingRow(label: "Vertical offset",
                                   help: "Distance from the centre of the screen edge.") {
                            HStack(spacing: 10) {
                                Slider(value: $state.preferences.verticalOffset, in: -260...260)
                                    .frame(width: 190)
                                Text("\(Int(state.preferences.verticalOffset))")
                                    .font(.system(size: 12))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .frame(width: 32, alignment: .trailing)
                                    .fixedSize()
                                Button("Centre") { state.preferences.verticalOffset = 0 }
                                    .controlSize(.small)
                                    .disabled(state.preferences.verticalOffset == 0)
                            }
                        }
                    }
                }

                PaneSection(title: "Visibility") {
                    SettingRow(label: "Show slab") {
                        Picker("", selection: $state.preferences.visibility) {
                            ForEach(SlabVisibility.allCases) { Text($0.label).tag($0) }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 190)
                    }
                    Text(state.preferences.visibility.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if state.preferences.visibility == .whenActive {
                        Divider().opacity(0.5)
                        SettingRow(label: "Fade out after") {
                            HStack(spacing: 10) {
                                Slider(value: $state.preferences.idleFadeSeconds, in: 15...600)
                                    .frame(width: 190)
                                Text("\(Int(state.preferences.idleFadeSeconds))s")
                                    .font(.system(size: 12))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .frame(width: 40, alignment: .trailing)
                                    .fixedSize()
                            }
                        }
                    }
                }

                PaneSection(title: "General") {
                    LaunchAtLoginToggle()
                    Text("Muga is excluded from screenshots and screen shares, so your usage "
                         + "is not visible when you present.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(Metrics.outerPadding)
        }
    }
}

/// A to-scale mock of the display with the slab drawn where it will actually sit.
///
/// Proportions are taken from the **actual attached screen**, not invented. A MacBook Pro 14"
/// is 1512x982pt — an aspect of 1.539:1 — and drawing a preview at whatever shape the container
/// happens to be makes the mock read as a generic rectangle rather than as the user's Mac. The
/// notch is drawn at its real relative width too (185pt of 1512, about 12%).
struct DisplayPreview: View {
    @Bindable var state: AppState

    /// Aspect and notch proportions of the screen this window is on, with a 14" MacBook Pro as
    /// the fallback when no screen can be read.
    private var screenAspect: CGFloat {
        guard let s = NSScreen.main, s.frame.height > 0 else { return 1512.0 / 982.0 }
        return s.frame.width / s.frame.height
    }

    private var notchWidthFraction: CGFloat {
        guard let s = NSScreen.main, s.frame.width > 0,
              let left = s.auxiliaryTopLeftArea, let right = s.auxiliaryTopRightArea
        else { return 185.0 / 1512.0 }
        return max(0, (right.minX - left.maxX)) / s.frame.width
    }

    private var hasNotch: Bool { (NSScreen.main?.safeAreaInsets.top ?? 0) > 0 }

    /// Menu bar height as a fraction of screen height (32 of 982 on this hardware).
    private var menuBarFraction: CGFloat {
        guard let s = NSScreen.main, s.frame.height > 0 else { return 32.0 / 982.0 }
        let bar = s.safeAreaInsets.top > 0 ? s.safeAreaInsets.top : 24
        return bar / s.frame.height
    }

    var body: some View {
        GroupBox {
            VStack(spacing: 8) {
                screen
                    .aspectRatio(screenAspect, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }

    private var caption: String {
        if state.preferences.visibility == .hidden { return "Menu bar only" }
        return state.preferences.edge.label
    }

    private var screen: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let radius = w * 0.035          // display corner radius, proportional
            let barHeight = max(3, h * menuBarFraction)

            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color(white: 0.09))
                    .overlay {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(.quaternary, lineWidth: 1)
                    }
                    .shadow(color: .black.opacity(0.28), radius: 4, y: 2)

                // Menu bar, with the physical notch cut into it when the Mac has one.
                ZStack {
                    Rectangle().fill(Color.white.opacity(0.09))
                        .frame(height: barHeight)
                    if hasNotch {
                        HStack {
                            Spacer()
                            UnevenRoundedRectangle(
                                cornerRadii: .init(bottomLeading: barHeight * 0.35,
                                                   bottomTrailing: barHeight * 0.35),
                                style: .continuous)
                                .fill(Color.black)
                                .frame(width: w * notchWidthFraction, height: barHeight)
                            Spacer()
                        }
                    }
                }
                .frame(width: w, height: barHeight)

                slab(width: w, height: h, barHeight: barHeight)
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }

    @ViewBuilder
    private func slab(width w: CGFloat, height h: CGFloat, barHeight: CGFloat) -> some View {
        if state.preferences.visibility != .hidden {
            // Slab drawn at its true proportion of the screen: 58pt wide on a 1512pt display.
            let sw = max(6, w * (Theme.slabWidth / 1512))
            let sh = max(20, h * (202.0 / 982.0))
            let mirrored = state.preferences.edge == .leftEdge
            let fraction = state.preferences.verticalOffset / 260
            let y: CGFloat = {
                switch state.preferences.edge {
                case .besideNotch: barHeight + sh / 2
                default: h / 2 - CGFloat(fraction) * (h / 2 - sh / 2 - 4)
                }
            }()
            let x: CGFloat = {
                switch state.preferences.edge {
                case .leftEdge:    sw / 2
                case .rightEdge:   w - sw / 2
                case .besideNotch: w / 2 + w * notchWidthFraction / 2 + sw
                }
            }()

            EdgeSlab(edgeRadius: sw * 0.5, leadingRadius: sw * 0.48)
                .fill(Color.black)
                .frame(width: sw, height: sh)
                .scaleEffect(x: mirrored ? -1 : 1, y: 1)
                .position(x: x, y: min(max(y, sh / 2 + barHeight), h - sh / 2))
                .animation(.snappy(duration: 0.28), value: state.preferences.edge)
                .animation(.snappy(duration: 0.28), value: state.preferences.verticalOffset)
        }
    }
}

struct LaunchAtLoginToggle: View {
    /// Bumped to force a re-read of the real system state; never itself the source of truth.
    @State private var revision = 0
    @State private var problem: String?

    private var status: SMAppService.Status { SMAppService.mainApp.status }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // The binding reads the SYSTEM state and writes only on user interaction.
            //
            // The obvious version — @State mirroring the status with .onChange calling
            // register() — fires on any programmatic sync (an .onAppear, a view rebuild) and
            // would register a login item the user never asked for. Changing the user's login
            // items must happen only on a click.
            Toggle("Launch at login", isOn: Binding(
                get: { _ = revision; return status == .enabled },
                set: { apply($0) }
            ))
            if let problem {
                Text(problem).font(.caption).foregroundStyle(.secondary)
            } else if status == .requiresApproval {
                HStack(spacing: 6) {
                    Text("Approve Muga in Login Items.")
                        .font(.caption).foregroundStyle(.orange)
                    Button("Open System Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .controlSize(.small)
                }
            }
        }
        // Re-read on appear rather than trusting a cached value: the user can change this
        // directly in System Settings while the app is running.
        .onAppear { revision += 1 }
    }

    private func apply(_ want: Bool) {
        do {
            if want { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
        revision += 1
    }
}

// MARK: - Providers

struct ProvidersPane: View {
    @Bindable var state: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.sectionSpacing) {
                PaneSection(title: "Order",
                            note: "Drag to reorder. The slab shows them top to bottom in this order.") {
                    List {
                        ForEach($state.preferences.slots) { $slot in
                            HStack(spacing: 10) {
                                Image(systemName: "line.3.horizontal")
                                    .foregroundStyle(.tertiary)
                                ZStack {
                                    Circle()
                                        .fill(Color.black.opacity(0.85))
                                        .frame(width: 24, height: 24)
                                    ProviderMark(provider: slot.provider, size: 13)
                                        .foregroundStyle(.white)
                                }
                                .opacity(slot.enabled ? 1 : 0.4)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(slot.provider.displayName)
                                        .font(.system(size: 13, weight: .medium))
                                    Text(source(for: slot.provider))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Toggle("", isOn: $slot.enabled)
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                    .controlSize(.small)
                            }
                            .padding(.vertical, 5)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 0, leading: 2, bottom: 0, trailing: 2))
                        }
                        // On macOS `.onMove` needs no EditMode; List supplies the drag affordance.
                        .onMove { indices, destination in
                            withAnimation(.snappy(duration: 0.25)) {
                                state.preferences.slots.move(fromOffsets: indices,
                                                             toOffset: destination)
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollDisabled(true)
                    .frame(height: CGFloat(state.preferences.slots.count) * 42 + 6)
                }

                AccuracySection(state: state)
            }
            .padding(Metrics.outerPadding)
        }
    }

    private func source(for provider: Provider) -> String {
        switch provider {
        case .claude: "~/.claude/projects"
        case .codex:  "~/.codex/sessions"
        }
    }
}

/// The opt-in that turns inferred percentages into server-reported ones.
///
/// Presented with the trade-off stated plainly rather than buried, because enabling it uses a
/// credential belonging to another application and Anthropic's terms speak to that directly.
struct AccuracySection: View {
    @Bindable var state: AppState

    var body: some View {
        PaneSection(
            title: "Accuracy",
            note: "By default Muga reads only the local transcripts these tools already write. "
                + "Providers do not publish plan ceilings, so percentages are inferred from your "
                + "own history and drawn with a dotted ring."
        ) {
            Toggle("Use exact figures from Anthropic", isOn: $state.preferences.useAnthropicOAuth)

            Text("Reads the credential Claude Code stores in your Keychain and calls an "
                 + "undocumented Anthropic endpoint. macOS will ask your permission the first "
                 + "time. Anthropic's terms restrict third-party use of subscription "
                 + "credentials, and the endpoint can change without notice. Everything else "
                 + "keeps working either way.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let problem = state.oauthProblem, state.preferences.useAnthropicOAuth {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - About

struct AboutPane: View {
    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "Version \(v) (\(b))"
    }

    var body: some View {
        VStack(spacing: 12) {
            Spacer()
            MugaIcon(size: 108)
                .shadow(color: .black.opacity(0.28), radius: 12, y: 6)

            VStack(spacing: 3) {
                Text("Muga").font(.system(size: 20, weight: .semibold))
                Text("See the line before you cross it.")
                    .foregroundStyle(.secondary)
                Text(version).font(.caption).foregroundStyle(.tertiary)
            }

            Text("Basque: limit, boundary. Pronounced MOO-gah.")
                .font(.caption)
                .foregroundStyle(.tertiary)

            Spacer()

            Text("Inferred percentages are drawn with a dotted ring and a dimmed numeral. "
                 + "Server-reported ones are solid and full strength.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 48)
                .padding(.bottom, Metrics.outerPadding)
        }
        .frame(maxWidth: .infinity)
    }
}
