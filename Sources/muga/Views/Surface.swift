import SwiftUI

/// The shell material shared by the pill and the expanded panel.
///
/// Deliberately not `.glassEffect`: Apple's guidance puts Liquid Glass on chrome that floats
/// over *content*, and there is a known macOS 26 defect where a second, non-key glass panel
/// renders foggy while another is on screen. This surface is a background agent's readout that
/// must look identical whether or not the app is active, so it uses an explicit near-black fill
/// that matches the notch itself, lifted off the desktop by a hairline and a shadow.
enum Surface {
    static var pill: some View {
        RoundedRectangle(cornerRadius: Theme.pillCorner, style: .continuous)
            .fill(Color.black.opacity(0.93))
    }

    static var panel: some View {
        RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous)
            .fill(Color.black.opacity(0.95))
    }

    /// A single hairline of light along the top edge, the way physical glass catches a highlight.
    static let hairline = LinearGradient(
        colors: [Color.white.opacity(0.22), Color.white.opacity(0.05)],
        startPoint: .top,
        endPoint: .bottom
    )
}
