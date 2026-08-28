import SwiftUI
import ServiceManagement
import MugaKit

/// Settings, hosted in a window the delegate owns.
struct SettingsRootView: View {
    @Bindable var state: AppState

    var body: some View {
        TabView {
            Tab("Slab", systemImage: "rectangle.righthalf.inset.filled") {
                SlabPane(state: state)
            }
            Tab("Providers", systemImage: "list.bullet") {
                ProvidersPane(state: state)
            }
            Tab("About", systemImage: "info.circle") {
                AboutPane()
            }
        }
        .frame(width: 620, height: 470)
    }
}

// MARK: - Slab

struct SlabPane: View {
    @Bindable var state: AppState

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            Form {
                Section {
                    Picker("Position", selection: $state.preferences.edge) {
                        ForEach(SlabEdge.allCases) { edge in
                            Text(edge.label).tag(edge)
                        }
                    }
                    .pickerStyle(.radioGroup)
                    Text(state.preferences.edge.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Placement")
                }

                if state.preferences.edge != .besideNotch {
                    Section {
                        LabeledContent("Vertical offset") {
                            HStack {
                                Slider(value: $state.preferences.verticalOffset,
                                       in: -260...260)
                                Text("\(Int(state.preferences.verticalOffset))")
                                    .monospacedDigit()
                                    .font(.caption)
                                    .frame(width: 34, alignment: .trailing)
                            }
                        }
                        Button("Centre") { state.preferences.verticalOffset = 0 }
                            .buttonStyle(.link)
                    }
                }

                Section {
                    Picker("Show slab", selection: $state.preferences.visibility) {
                        ForEach(SlabVisibility.allCases) { v in
                            Text(v.label).tag(v)
                        }
                    }
                    Text(state.preferences.visibility.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if state.preferences.visibility == .whenActive {
                        LabeledContent("Fade out after") {
                            HStack {
                                Slider(value: $state.preferences.idleFadeSeconds, in: 15...600)
                                Text("\(Int(state.preferences.idleFadeSeconds))s")
                                    .monospacedDigit()
                                    .font(.caption)
                                    .frame(width: 44, alignment: .trailing)
                            }
                        }
                    }
                } header: {
                    Text("Visibility")
                }

                Section {
                    LaunchAtLoginToggle()
                }
            }
            .formStyle(.grouped)

            SlabPreview(state: state)
                .frame(width: 190)
                .padding(.top, 14)
        }
        .padding(.trailing, 16)
    }
}

/// A miniature of the display showing where the slab will sit.
///
/// Deliberately not the real slab under `.scaleEffect`: materials, corner radii and shadows do
/// not scale coherently, which is exactly why scaled previews look subtly wrong. This draws the
/// same silhouette at preview metrics.
struct SlabPreview: View {
    @Bindable var state: AppState

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { geo in
                let screen = CGRect(origin: .zero, size: geo.size)
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.secondary.opacity(0.12))
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.secondary.opacity(0.35), lineWidth: 1)

                    // Menu bar and notch, for orientation.
                    Rectangle()
                        .fill(Color.secondary.opacity(0.18))
                        .frame(height: 7)
                    Capsule()
                        .fill(Color.black.opacity(0.65))
                        .frame(width: geo.size.width * 0.16, height: 7)
                        .position(x: screen.midX, y: 3.5)

                    miniSlab(in: geo.size)
                }
            }
            .frame(height: 118)

            Text(state.preferences.visibility == .hidden
                 ? "Menu bar only"
                 : state.preferences.edge.label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func miniSlab(in size: CGSize) -> some View {
        if state.preferences.visibility != .hidden {
            let w: CGFloat = 13
            let h: CGFloat = 46
            let offsetFraction = state.preferences.verticalOffset / 260
            let y: CGFloat = {
                switch state.preferences.edge {
                case .besideNotch: return 7 + h / 2
                default: return size.height / 2 + CGFloat(offsetFraction) * (size.height / 2 - h / 2)
                }
            }()
            let x: CGFloat = {
                switch state.preferences.edge {
                case .leftEdge: return w / 2
                case .rightEdge: return size.width - w / 2
                case .besideNotch: return size.width * 0.66
                }
            }()

            EdgeSlab(edgeRadius: 5, leadingRadius: 6)
                .fill(Color.black)
                .frame(width: w, height: h)
                // The left-edge variant is the same silhouette mirrored.
                .scaleEffect(x: state.preferences.edge == .leftEdge ? -1 : 1, y: 1)
                .position(x: x, y: min(max(y, h / 2 + 7), size.height - h / 2))
                .animation(.snappy(duration: 0.25), value: state.preferences.edge)
                .animation(.snappy(duration: 0.25), value: state.preferences.verticalOffset)
        }
    }
}

struct LaunchAtLoginToggle: View {
    @State private var enabled = SMAppService.mainApp.status == .enabled
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Launch at login", isOn: $enabled)
                .onChange(of: enabled) { _, want in apply(want) }
            if let problem {
                Text(problem).font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear {
            // Re-read rather than trusting cached state: the user can change this directly in
            // System Settings while the app is running.
            enabled = SMAppService.mainApp.status == .enabled
        }
    }

    private func apply(_ want: Bool) {
        do {
            if want { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            problem = SMAppService.mainApp.status == .requiresApproval
                ? "Approve Muga in System Settings › General › Login Items."
                : nil
        } catch {
            problem = error.localizedDescription
            enabled = SMAppService.mainApp.status == .enabled
        }
    }
}

// MARK: - Providers

struct ProvidersPane: View {
    @Bindable var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Drag to reorder. The slab shows them top to bottom in this order.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 10)

            List {
                ForEach($state.preferences.slots) { $slot in
                    HStack(spacing: 10) {
                        Image(systemName: "line.3.horizontal")
                            .foregroundStyle(.tertiary)
                        ProviderMark(provider: slot.provider, size: 13)
                            .foregroundStyle(slot.enabled ? Color.primary : .secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(slot.provider.displayName)
                                .font(.system(size: 13, weight: .medium))
                            Text(sourceDescription(for: slot.provider))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: $slot.enabled).labelsHidden()
                    }
                    .padding(.vertical, 3)
                }
                // On macOS, onMove works without any EditMode; List provides the drag
                // affordance on hover.
                .onMove { indices, destination in
                    withAnimation(.snappy(duration: 0.25)) {
                        state.preferences.slots.move(fromOffsets: indices, toOffset: destination)
                    }
                }
            }
            .listStyle(.inset)

            Divider()
            Text("Muga reads only the local transcripts these tools already write. It never opens your Keychain and makes no network requests.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(16)
        }
    }

    private func sourceDescription(for provider: Provider) -> String {
        switch provider {
        case .claude: "~/.claude/projects"
        case .codex:  "~/.codex/sessions"
        }
    }
}

// MARK: - About

struct AboutPane: View {
    var body: some View {
        VStack(spacing: 10) {
            Spacer()
            EdgeSlab(edgeRadius: 10, leadingRadius: 12)
                .fill(Color.black)
                .frame(width: 34, height: 76)
                .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
            Text("Muga").font(.title2.weight(.semibold))
            Text("See the line before you cross it.")
                .foregroundStyle(.secondary)
            Text("Basque: limit, boundary. Pronounced MOO-gah.")
                .font(.caption)
                .foregroundStyle(.tertiary)
            Spacer()
            Text("Estimated figures are marked with a dashed ring and a tilde. Providers do not publish plan ceilings, so those percentages are inferred from your own history.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 40)
                .padding(.bottom, 20)
        }
    }
}
