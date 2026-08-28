import SwiftUI
import AppKit
import MugaKit

/// `Muga --render <dir>` writes PNGs of the marks and the slab, then exits.
///
/// Design iteration otherwise means rebuilding the app, relaunching it, and screenshotting the
/// corner of a display — slow, and it renders each element only at one size against whatever
/// happens to be behind it. This renders the pieces in isolation, on both light and dark
/// grounds, at the sizes they actually ship at.
@MainActor
enum PreviewRender {

    /// Renders the full iconset Apple requires, ready for `iconutil`.
    ///
    /// Each size is rendered at its own scale rather than downsampling one master, because a
    /// stroke tuned at 512pt turns to mush at 16pt. Apple redraws symbols per optical size for
    /// the same reason.
    static func exportIconSet(into directory: String) {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let variants: [(CGFloat, CGFloat, String)] = [
            (16, 1, "icon_16x16"),      (16, 2, "icon_16x16@2x"),
            (32, 1, "icon_32x32"),      (32, 2, "icon_32x32@2x"),
            (128, 1, "icon_128x128"),   (128, 2, "icon_128x128@2x"),
            (256, 1, "icon_256x256"),   (256, 2, "icon_256x256@2x"),
            (512, 1, "icon_512x512"),   (512, 2, "icon_512x512@2x"),
        ]
        for (size, scale, name) in variants {
            write(MugaIcon(size: size), to: dir.appending(path: "\(name).png"), scale: scale)
        }
        print("wrote \(variants.count) icon sizes")
    }

    /// Marketing shots, rendered rather than screenshotted.
    ///
    /// Screenshotting the running app would capture whatever happens to be on the desktop
    /// behind it, which is both visually noisy and a privacy problem for anyone producing
    /// assets from their own machine. Rendering the same views over a controlled background
    /// gives a clean, repeatable image with nothing personal in it.
    static func exportDeckAssets(into directory: String) {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        write(heroShot, to: dir.appending(path: "hero.png"), scale: 2)
        write(analyticsShot, to: dir.appending(path: "analytics.png"), scale: 2)
        write(iconSheet, to: dir.appending(path: "icon-sheet.png"), scale: 2)
        write(rampSheet, to: dir.appending(path: "ramp.png"), scale: 2)
        print("wrote deck assets")
    }

    /// A representative snapshot, so the shots show a realistic state rather than zeros.
    private static var demoSnapshot: UsageSnapshot {
        var snap = UsageSnapshot(
            provider: .claude,
            windows: [
                UsageWindow(kind: .session, utilization: 0.73,
                            resetsAt: Date().addingTimeInterval(51 * 60), confidence: .reported),
                UsageWindow(kind: .weekly, utilization: 0.41,
                            resetsAt: Date().addingTimeInterval(9 * 3600), confidence: .reported),
                UsageWindow(kind: .weeklyOpus, utilization: 0.21,
                            resetsAt: Date().addingTimeInterval(9 * 3600), confidence: .relative),
            ],
            models: [
                ModelUsage(modelID: "claude-opus-4-8",
                           tokens: TokenCounts(input: 2_100_000, output: 2_300_000,
                                               cacheCreation: 14_000_000, cacheRead: 320_000_000,
                                               thinking: 840_000),
                           costUSD: 402.73),
                ModelUsage(modelID: "claude-sonnet-5",
                           tokens: TokenCounts(input: 900_000, output: 1_400_000,
                                               cacheCreation: 6_000_000, cacheRead: 140_000_000),
                           costUSD: 63.14),
            ],
            subagentTokens: TokenCounts(cacheRead: 347_400_000),
            isActive: true)

        var i = Insights()
        i.contextUsedPercent = 0.52
        i.contextWindowSize = 200_000
        i.sessionCostUSD = 127
        i.burnSeries = [2, 5, 3, 8, 4, 11, 7, 14, 9, 18, 12, 22, 16, 27]
        i.cacheHitRate = 0.96
        i.thinkingShare = 0.35
        i.thinkingCostUSD = 69
        i.byAgent = [
            Attribution(name: "general-purpose", costUSD: 274.04, turns: 2903),
            Attribution(name: "workflow-subagent", costUSD: 219.73, turns: 1948),
            Attribution(name: "Explore", costUSD: 24.93, turns: 249),
        ]
        i.bySkill = [
            Attribution(name: "ahots", costUSD: 12.34, turns: 72),
            Attribution(name: "task-triage", costUSD: 3.55, turns: 14),
        ]
        i.tools = [
            ToolStat(name: "WebFetch", calls: 1118, errors: 199),
            ToolStat(name: "Bash", calls: 3103, errors: 99),
        ]
        i.rateLimited = 2
        i.webSearches = 280
        snap.insights = i
        return snap
    }

    private static var backdrop: some View {
        LinearGradient(
            colors: [Color(red: 0.10, green: 0.11, blue: 0.18),
                     Color(red: 0.04, green: 0.04, blue: 0.06)],
            startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// The slab in situ, bleeding off the right edge exactly as it does on a real display.
    private static var heroShot: some View {
        ZStack(alignment: .trailing) {
            backdrop
            SlabView(state: AppState.demo(demoSnapshot), edge: .rightEdge)
        }
        .frame(width: 620, height: 420)
    }

    private static var analyticsShot: some View {
        ZStack(alignment: .center) {
            backdrop
            CalloutView(provider: .claude, snapshot: demoSnapshot, showDetail: true, tailY: 34)
                .padding(28)
        }
        .frame(width: 460, height: 760)
    }

    static func run(into directory: String) {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        write(markSheet, to: dir.appending(path: "marks.png"), scale: 4)
        write(slabSheet, to: dir.appending(path: "slab.png"), scale: 3)
        write(calloutSheet, to: dir.appending(path: "callout.png"), scale: 2)
        write(rampSheet, to: dir.appending(path: "ramp.png"), scale: 3)
        write(sparkVariants, to: dir.appending(path: "sparks.png"), scale: 4)
        write(iconSheet, to: dir.appending(path: "icon.png"), scale: 2)
        print("rendered into \(dir.path)")
    }

    /// Every mark at the sizes it is actually drawn, on both grounds.
    private static var markSheet: some View {
        VStack(spacing: 18) {
            ForEach([15.0, 24.0, 48.0], id: \.self) { size in
                HStack(spacing: 22) {
                    Text("\(Int(size))pt")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(width: 34, alignment: .trailing)
                    ForEach(Provider.allCases, id: \.self) { p in
                        ZStack {
                            Circle().fill(Theme.ringFaceFill).frame(width: size * 1.8, height: size * 1.8)
                            ProviderMark(provider: p, size: size).foregroundStyle(.white)
                        }
                    }
                    // The sparkle is reserved for a third provider; render it so the set can be
                    // judged together.
                    ZStack {
                        Circle().fill(Theme.ringFaceFill).frame(width: size * 1.8, height: size * 1.8)
                        FourPointSparkle().fill(.white).frame(width: size, height: size)
                    }
                    // Inverted: a mark that only works white-on-dark is fragile.
                    ForEach(Provider.allCases, id: \.self) { p in
                        ZStack {
                            Circle().fill(Color.white).frame(width: size * 1.8, height: size * 1.8)
                            ProviderMark(provider: p, size: size).foregroundStyle(.black)
                        }
                    }
                }
            }
        }
        .padding(26)
        .background(Color.black)
    }

    /// The slab silhouette on a light ground, where the S-curve is actually legible.
    private static var slabSheet: some View {
        HStack(spacing: 34) {
            ForEach([0.5, 0.64, 0.8], id: \.self) { ratio in
                VStack(spacing: 6) {
                    EdgeSlab(edgeRadius: Theme.slabEdgeRadius,
                             leadingRadius: Theme.slabLeadingRadius,
                             verticalRatio: ratio)
                        .fill(Color.black)
                        .frame(width: Theme.slabWidth, height: 210)
                    Text(String(format: "%.2f", ratio))
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.black.opacity(0.6))
                }
            }
        }
        .padding(30)
        .background(Color(white: 0.86))
    }

    private static var calloutSheet: some View {
        let snap = UsageSnapshot(
            provider: .claude,
            windows: [
                UsageWindow(kind: .session, utilization: 0.73,
                            resetsAt: Date().addingTimeInterval(51 * 60), confidence: .relative),
                UsageWindow(kind: .weekly, utilization: 0.07,
                            resetsAt: Date().addingTimeInterval(9 * 3600), confidence: .relative),
            ],
            models: [ModelUsage(modelID: "claude-opus-4-8",
                                tokens: TokenCounts(input: 2, output: 495,
                                                    cacheCreation: 7817, cacheRead: 45811),
                                costUSD: 1.24)],
            isActive: true)
        return CalloutView(provider: .claude, snapshot: snap, showDetail: false, tailY: 34)
            .padding(30)
            .background(Color(white: 0.86))
    }

    /// The headroom ramp across its whole range, as rings and as bars, so the progression can
    /// be judged as a set rather than one value at a time.
    private static var rampSheet: some View {
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                ForEach([0.07, 0.21, 0.38, 0.52, 0.66, 0.73, 0.88, 1.0], id: \.self) { u in
                    VStack(spacing: 5) {
                        UsageRing(provider: .claude, utilization: u, confidence: .reported)
                        Text("\(Int(u * 100))%")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                    }
                }
            }
            VStack(spacing: 7) {
                ForEach([0.07, 0.38, 0.52, 0.73, 0.95], id: \.self) { u in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.barTrack).frame(height: 5)
                        Capsule().fill(Theme.headroomColor(u))
                            .frame(width: 300 * u, height: 5)
                    }
                    .frame(width: 300)
                }
            }
        }
        .padding(26)
        .background(Color.black)
    }

    /// Arm-count study for the Claude mark. Three arms reads as a tripod, not a spark; too
    /// many thin arms fuse at 15pt. This finds the count that survives both.
    private static var sparkVariants: some View {
        let configs: [(String, [Double], [CGFloat])] = [
            ("3", [-95, 25, 150], [1.0, 0.74, 0.56]),
            ("5", [-90, -18, 54, 126, 198], [1.0, 0.66, 0.86, 0.60, 0.78]),
            ("6", [-90, -30, 30, 90, 150, 210], [1.0, 0.62, 0.88, 0.66, 0.92, 0.58]),
            ("7", [-90, -39, 12, 63, 114, 165, 216], [1.0, 0.64, 0.88, 0.58, 0.82, 0.68, 0.90]),
            ("8", [-90, -45, 0, 45, 90, 135, 180, 225], [1.0, 0.60, 0.86, 0.62, 0.94, 0.58, 0.80, 0.66]),
        ]
        return VStack(spacing: 16) {
            ForEach([15.0, 24.0, 40.0], id: \.self) { size in
                HStack(spacing: 20) {
                    Text("\(Int(size))pt")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(width: 34, alignment: .trailing)
                    ForEach(configs, id: \.0) { cfg in
                        VStack(spacing: 4) {
                            ZStack {
                                Circle().fill(Theme.ringFaceFill)
                                    .frame(width: size * 1.85, height: size * 1.85)
                                AsymmetricSpark(angles: cfg.1, lengths: cfg.2,
                                                tipWidth: size < 18 ? 0.24 : 0.19,
                                                baseWidth: size < 18 ? 0.34 : 0.28)
                                    .fill(.white)
                                    .frame(width: size, height: size)
                            }
                            if size == 15 {
                                Text(cfg.0)
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.4))
                            }
                        }
                    }
                }
            }
        }
        .padding(24)
        .background(Color.black)
    }

    /// The icon at the sizes that decide whether it works, on both grounds.
    private static var iconSheet: some View {
        VStack(spacing: 20) {
            ForEach([Color(white: 0.92), Color(white: 0.12)], id: \.self) { ground in
                HStack(alignment: .center, spacing: 20) {
                    ForEach([16.0, 32.0, 64.0, 128.0, 256.0], id: \.self) { s in
                        MugaIcon(size: s)
                    }
                }
                .padding(18)
                .background(ground)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(22)
        .background(Color(white: 0.55))
    }

    private static func write(_ view: some View, to url: URL, scale: CGFloat) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:])
        else { return }
        try? png.write(to: url)
    }
}
