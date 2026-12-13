import SwiftUI
import UIKit

// MARK: - Coda × iDuanJu Fused Music Design System (Isolated strictly to STV/Music/)

enum CodaTheme {
    /// Harmonized with iDuanJu global palette: Acid Lime (#C8F542 dark) / Olive Lime (#4F6B00 light)
    /// + Heart Pink (#FF5FA8) + Deep Obsidian (#0A0A0C) / Warm Paper (#F6F5F1).
    static let accent = STVTheme.accent
    static let accentDeep = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.45, green: 0.72, blue: 0.12, alpha: 1)
            : UIColor(red: 0.22, green: 0.32, blue: 0.00, alpha: 1)
    })
    static let heart = YMTheme.heart

    static func onAccent(_ s: ColorScheme) -> Color {
        s == .dark ? Color(red: 0.04, green: 0.04, blue: 0.05) : .white
    }

    static func accentGradient(_ s: ColorScheme) -> LinearGradient {
        LinearGradient(
            colors: s == .dark
                ? [YMTheme.lime, Color(red: 0.38, green: 0.86, blue: 0.34)]
                : [Color(red: 0.39, green: 0.54, blue: 0.02), YMTheme.limeLight],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static let heartGradient = LinearGradient(
        colors: [Color(red: 1.0, green: 0.42, blue: 0.70), Color(red: 0.84, green: 0.20, blue: 0.48)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let limeMixPalette: [Color] = [0x82DE24, 0xC8F542, 0x246212, 0x5CD65C].map(rgb)
    static let heartMixPalette: [Color] = [0xFF5FA8, 0xFF9AC7, 0xB81D66, 0xFF7EB6].map(rgb)
    static let oceanMixPalette: [Color] = [0x00A8E8, 0x5CE1E6, 0x0A4B78, 0x48CAE4].map(rgb)

    static func canvas(_ s: ColorScheme) -> Color {
        YMTheme.base(s)
    }

    static func groupedCanvas(_ s: ColorScheme) -> Color {
        s == .dark ? Color(red: 0.055, green: 0.055, blue: 0.068) : Color(red: 0.942, green: 0.938, blue: 0.920)
    }

    static func surface(_ s: ColorScheme) -> Color {
        s == .dark ? Color(red: 0.078, green: 0.078, blue: 0.094) : .white
    }

    static func sidebarSurface(_ s: ColorScheme) -> Color {
        s == .dark ? Color(red: 0.078, green: 0.078, blue: 0.094) : Color(red: 0.948, green: 0.944, blue: 0.926)
    }

    static func selectionTint(_ s: ColorScheme) -> Color {
        s == .dark ? YMTheme.lime.opacity(0.14) : YMTheme.limeLight.opacity(0.10)
    }

    static func fg(_ s: ColorScheme) -> Color {
        s == .dark ? Color(red: 0.957, green: 0.957, blue: 0.965) : Color(red: 0.078, green: 0.078, blue: 0.086)
    }

    static func secondary(_ s: ColorScheme) -> Color {
        s == .dark ? Color.white.opacity(0.60) : Color.black.opacity(0.52)
    }

    static func tertiary(_ s: ColorScheme) -> Color {
        s == .dark ? Color.white.opacity(0.38) : Color.black.opacity(0.34)
    }

    static func fill(_ s: ColorScheme) -> Color {
        s == .dark ? Color.white.opacity(0.085) : Color.black.opacity(0.055)
    }

    static func subtleFill(_ s: ColorScheme) -> Color {
        s == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.032)
    }

    static func divider(_ s: ColorScheme) -> Color {
        s == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.075)
    }

    static func primaryCTA(_ s: ColorScheme) -> Color {
        s == .dark ? YMTheme.lime : Color(red: 0.078, green: 0.078, blue: 0.086)
    }

    static func onPrimaryCTA(_ s: ColorScheme) -> Color {
        s == .dark ? Color(red: 0.04, green: 0.04, blue: 0.05) : .white
    }

    enum Radius {
        static let rowArt: CGFloat = 10
        static let smallCard: CGFloat = 14
        static let shelfCover: CGFloat = 18
        static let tile: CGFloat = 16
        static let panel: CGFloat = CodaConcentric.outer(inner: tile, inset: 12) // 28pt = 16 + 12
        static let featured: CGFloat = CodaConcentric.outerForCircle(diameter: 32, inset: 10) // 26pt = 16 + 10
        static let sidebar: CGFloat = 24
        static let iPadBar: CGFloat = CodaConcentric.outer(inner: 12, inset: 10) // 22pt = 12 + 10
    }

    static func rgb(_ hex: UInt32) -> Color {
        Color(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0
        )
    }

    /// 1:1 with Coda's `MusicProviderStyle.palette`.
    static func palette(for source: MusicSourceKind) -> [Color] {
        switch source {
        case .netease: return [0xFF2600, 0xFF8A7A, 0xD4142A, 0xFFB3AE].map(rgb)
        case .qq: return [0x12B86E, 0xF5CC1B, 0x0B8F72, 0x8ED65A].map(rgb)
        case .kugou: return [0x0062FF, 0x5FB2FF, 0x0040C2, 0x8FB4FF].map(rgb)
        case .qishui: return [0x18A83A, 0x9AD03A, 0x0B5A2C, 0x22B3A0].map(rgb)
        case .navidrome, .emby, .fnos: return [0x5B5CE6, 0x9E8CFF, 0x312E91, 0x7CC6FE].map(rgb)
        case .plugin, .itunes: return limeMixPalette
        }
    }

    static func palette(forName name: String) -> [Color] {
        let lower = name.lowercased()
        if lower.contains("网易") || lower.contains("netease") || lower.contains("163") {
            return palette(for: .netease)
        }
        if lower.contains("qq") {
            return palette(for: .qq)
        }
        if lower.contains("酷狗") || lower.contains("kugou") {
            return palette(for: .kugou)
        }
        if lower.contains("汽水") || lower.contains("qishui") || lower.contains("luna") {
            return palette(for: .qishui)
        }
        if lower.contains("波点") || lower.contains("bodian") {
            return [0x05C995, 0x3FD9B4, 0x067A63, 0x7FE3C6].map(rgb)
        }
        if lower.contains("nas") || lower.contains("navidrome") || lower.contains("emby") || lower.contains("飞牛") {
            return palette(for: .navidrome)
        }
        return palette(for: .netease)
    }

    static func sourceSymbol(for source: MusicSourceKind) -> String {
        switch source {
        case .netease: return "dot.radiowaves.left.and.right"
        case .qq: return "music.note"
        case .kugou: return "waveform.circle.fill"
        case .qishui: return "sparkles"
        case .navidrome, .emby, .fnos: return "externaldrive.connected.to.line.below"
        case .plugin, .itunes: return "music.quarternote.3"
        }
    }
}

// MARK: - Concentric Continuous Corners (Apple HIG + Native iOS 26 ConcentricRectangle)

/// Enforces the exact geometric concentric-corner law across all nested Music containers:
///   R_outer = R_inner + inset   <=>   R_inner = max(minimum, R_outer - inset)
/// On iOS 26+, pairs `.containerShape(...)` with native `ConcentricRectangle` continuous squircles;
/// on iOS 16-18, falls back to the mathematically identical `.continuous` RoundedRectangle.
enum CodaConcentric {
    static func outer(inner: CGFloat, inset: CGFloat) -> CGFloat {
        inner + inset
    }

    static func inner(outer: CGFloat, inset: CGFloat, minimum: CGFloat = 6) -> CGFloat {
        max(minimum, outer - inset)
    }

    static func outerForCircle(diameter: CGFloat, inset: CGFloat) -> CGFloat {
        diameter * 0.5 + inset
    }
}

extension View {
    /// Declares a continuous rounded-rectangle container boundary so nested iOS 26 `ConcentricRectangle`
    /// children automatically share this container's exact curvature center.
    @ViewBuilder
    func codaConcentricContainer(radius: CGFloat) -> some View {
        if #available(iOS 26.0, *) {
            self.containerShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            self
        }
    }

    /// Declares a continuous capsule container boundary for nested concentric items (e.g. mini-player bar).
    @ViewBuilder
    func codaConcentricCapsuleContainer() -> some View {
        if #available(iOS 26.0, *) {
            self.containerShape(Capsule(style: .continuous))
        } else {
            self
        }
    }

    /// Clips content to native iOS 26 `ConcentricRectangle` when available, with exact continuous squircle fallback.
    @ViewBuilder
    func codaConcentricClip(fallback radius: CGFloat, isUniform: Bool = true) -> some View {
        if #available(iOS 26.0, *) {
            self.clipShape(ConcentricRectangle(corners: .concentric(minimum: .fixed(radius)), isUniform: isUniform))
        } else {
            self.clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }

    /// Draws an inward hairline border matching `codaConcentricClip`.
    @ViewBuilder
    func codaConcentricBorder<S: ShapeStyle>(
        _ style: S,
        lineWidth: CGFloat = 0.6,
        fallback radius: CGFloat,
        isUniform: Bool = true
    ) -> some View {
        if #available(iOS 26.0, *) {
            let shape = ConcentricRectangle(corners: .concentric(minimum: .fixed(radius)), isUniform: isUniform)
            self.overlay(
                shape
                    .stroke(style, lineWidth: lineWidth * 2)
                    .clipShape(shape)
            )
        } else {
            self.overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(style, lineWidth: lineWidth)
            )
        }
    }
}

// MARK: - Native Liquid Glass / Clean Frosted Chrome for Coda Surfaces

private struct CodaGlassSurfaceModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let onMedia: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(
                    shape
                        .fill(onMedia ? Color.black.opacity(0.82) : CodaTheme.surface(scheme))
                        .overlay(shape.strokeBorder(CodaTheme.divider(scheme), lineWidth: 0.7))
                        .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.12), radius: 14, y: 6)
                )
        } else {
            content
                .liquidGlass(shape, tone: onMedia ? .clear : .regular, interactive: interactive, onMedia: onMedia)
                .shadow(color: .black.opacity(onMedia ? 0.24 : (scheme == .dark ? 0.36 : 0.10)), radius: 16, y: 6)
        }
    }
}

extension View {
    func codaGlassSurface<S: InsettableShape>(_ shape: S, interactive: Bool = true, onMedia: Bool = false) -> some View {
        modifier(CodaGlassSurfaceModifier(shape: shape, interactive: interactive, onMedia: onMedia))
    }

    @ViewBuilder
    func codaCompatScrollClipDisabled() -> some View {
        if #available(iOS 17.0, *) {
            self.scrollClipDisabled()
        } else {
            self
        }
    }
}

// MARK: - Coda Section Header (Clean Apple Music / Coda Typography)

struct CodaSectionHeader<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var showChevron: Bool = false
    var onTapTitle: (() -> Void)? = nil
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.colorScheme) private var scheme

    init(
        _ title: String,
        subtitle: String? = nil,
        showChevron: Bool = false,
        onTapTitle: (() -> Void)? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.subtitle = subtitle
        self.showChevron = showChevron
        self.onTapTitle = onTapTitle
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let onTapTitle {
                Button(action: onTapTitle) {
                    titleContent
                }
                .buttonStyle(.plain)
            } else {
                titleContent
            }
            Spacer(minLength: 8)
            trailing()
        }
    }

    private var titleContent: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(CodaTheme.fg(scheme))
                if showChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(CodaTheme.accent)
                }
            }
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(CodaTheme.secondary(scheme))
            }
        }
    }
}

// MARK: - Animated 4-Bar Equalizer Indicator (Coda PlayingIndicator: 4 bars × 2.5pt)

struct CodaPlayingEqualizer: View {
    var active: Bool = true
    var color: Color = CodaTheme.accent
    var height: CGFloat = 14
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 2.0) {
            bar(minRatio: 0.24, maxRatio: 0.88, restRatio: 0.42, duration: 0.44)
            bar(minRatio: 0.34, maxRatio: 1.00, restRatio: 0.78, duration: 0.35)
            bar(minRatio: 0.22, maxRatio: 0.76, restRatio: 0.56, duration: 0.50)
            bar(minRatio: 0.30, maxRatio: 0.94, restRatio: 0.34, duration: 0.40)
        }
        .frame(width: 16, height: height, alignment: .bottom)
        .opacity(active ? 1.0 : 0.62)
        .onAppear {
            guard active && !reduceMotion else { return }
            phase = true
        }
        .compatOnChange(of: active) { nowActive in
            phase = nowActive && !reduceMotion
        }
    }

    private func bar(minRatio: CGFloat, maxRatio: CGFloat, restRatio: CGFloat, duration: Double) -> some View {
        let ratio: CGFloat = (active && !reduceMotion)
            ? (phase ? maxRatio : minRatio)
            : restRatio
        return RoundedRectangle(cornerRadius: 1.0, style: .continuous)
            .fill(color)
            .frame(width: 2.5, height: max(3.5, height * ratio))
            .animation(
                active && !reduceMotion
                    ? .easeInOut(duration: duration).repeatForever(autoreverses: true)
                    : .easeOut(duration: 0.18),
                value: phase
            )
    }
}

// MARK: - Coda Lossless / Hi-Res Wave Quality Pill (Centered under Now Playing Scrubber)

struct CodaQualityWaveMark: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let midY = rect.midY
        for i in 0..<3 {
            let phase = CGFloat(i) * 0.55
            let amp = rect.height * (0.28 + CGFloat(i) * 0.08)
            for step in 0...16 {
                let t = CGFloat(step) / 16.0
                let x = rect.minX + t * rect.width
                let env = sin(t * .pi)
                let y = midY + sin((t * 2.0 * .pi) + phase) * amp * env
                if step == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
            }
        }
        return p
    }
}

struct CodaQualityCapsule: View {
    let label: String
    var lossless: Bool = false
    var onDark: Bool = true

    var body: some View {
        HStack(spacing: 4) {
            if lossless {
                CodaQualityWaveMark()
                    .stroke(
                        onDark ? Color.white.opacity(0.82) : CodaTheme.accent,
                        style: StrokeStyle(lineWidth: 0.9, lineCap: .round, lineJoin: .round)
                    )
                    .frame(width: 14, height: 10)
            }
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(onDark ? Color.white.opacity(0.76) : CodaTheme.accent)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .frame(height: 21)
        .background(
            Capsule()
                .fill(onDark ? Color.white.opacity(0.08) : CodaTheme.accent.opacity(0.10))
        )
        .overlay(
            Capsule()
                .strokeBorder(
                    onDark ? Color.white.opacity(0.28) : CodaTheme.accent.opacity(0.32),
                    lineWidth: 0.75
                )
        )
    }
}

// MARK: - Coda Flowing Gradient Background (for Hero Mix Cards)

struct CodaFlowingGradient: View {
    let palette: [Color]
    var variant: Int = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drift = false

    private func tone(_ i: Int) -> Color {
        guard !palette.isEmpty else { return CodaTheme.accent }
        return palette[i % palette.count]
    }

    var body: some View {
        let sign: CGFloat = variant.isMultiple(of: 2) ? 1 : -1
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                LinearGradient(
                    colors: [tone(1), tone(3)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                Ellipse()
                    .fill(tone(0).opacity(0.95))
                    .frame(width: w * 1.15, height: h * 0.42)
                    .blur(radius: 26)
                    .rotationEffect(.degrees(Double(24 * sign)))
                    .offset(
                        x: (drift ? 24 : -24) * sign - w * 0.14 * sign,
                        y: (drift ? -16 : 16) - h * 0.22
                    )
                Ellipse()
                    .fill(tone(2).opacity(0.88))
                    .frame(width: w * 0.92, height: h * 0.44)
                    .blur(radius: 24)
                    .rotationEffect(.degrees(Double(-18 * sign)))
                    .offset(
                        x: (drift ? -22 : 22) * sign + w * 0.16 * sign,
                        y: (drift ? 20 : -14) + h * 0.06
                    )
                Ellipse()
                    .fill(tone(3).opacity(0.82))
                    .frame(width: w * 0.78, height: h * 0.30)
                    .blur(radius: 18)
                    .offset(
                        x: (drift ? 18 : -18) * sign,
                        y: (drift ? -12 : 18) + h * 0.24
                    )
                LinearGradient(
                    stops: [
                        .init(color: tone(2).opacity(0.0), location: 0.45),
                        .init(color: tone(2).opacity(0.58), location: 1.0),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .clipped()
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 7.2).repeatForever(autoreverses: true)) {
                    drift = true
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Coda Tall Editorial Featured Card (Mix Flowing Card OR Mirrored-Blur Cover Card)

struct CodaFeaturedCard: View {
    enum Style {
        case mix(palette: [Color], variant: Int)
        case cover(url: String, fallbackPalette: [Color])
    }

    let badgeText: String
    let badgeSymbol: String
    let headline: String
    let caption: String
    let detail: String
    let style: Style
    var width: CGFloat = 228
    var height: CGFloat = 304
    let onTap: () -> Void
    var onPlay: (() -> Void)? = nil

    private var isMix: Bool {
        if case .mix = style { return true }
        return false
    }

    private var primaryTint: Color {
        switch style {
        case .mix(let p, _): return p.indices.contains(2) ? p[2] : CodaTheme.accentDeep
        case .cover(_, let p): return p.indices.contains(2) ? p[2] : CodaTheme.accentDeep
        }
    }

    var body: some View {
        Button(action: onTap) {
            ZStack(alignment: .bottomLeading) {
                backgroundLayer

                if isMix {
                    Text(headline)
                        .font(.system(size: width >= 235 ? 38 : 32, weight: .bold))
                        .minimumScaleFactor(0.55)
                        .lineLimit(1)
                        .shadow(color: .black.opacity(0.14), radius: 6, y: 2)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 16)
                        .frame(maxHeight: .infinity, alignment: .center)
                        .offset(y: -6)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(caption)
                        .font(.system(size: 12.5, weight: .medium))
                        .opacity(0.88)
                        .lineLimit(1)
                    if !isMix {
                        Text(headline)
                            .font(.system(size: 16.5, weight: .bold))
                            .lineLimit(1)
                    }
                    Text(detail)
                        .font(.system(size: 13))
                        .opacity(0.94)
                        .lineLimit(isMix ? 2 : 1)
                        .lineSpacing(2)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .overlay(alignment: .topLeading) {
                HStack(spacing: 5) {
                    Image(systemName: badgeSymbol)
                        .font(.system(size: 13, weight: .bold))
                    Text(badgeText)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                }
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(isMix ? 0.14 : 0.45), radius: 4)
                .padding(.top, 17)
                .padding(.leading, 16)
            }
            .overlay(alignment: .topTrailing) {
                if let onPlay {
                    // Exact concentricity: 32pt circle (R=16) + 10pt inset == 26pt outer featured radius.
                    Button(action: onPlay) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(primaryTint)
                            .offset(x: 1)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(Color.white.opacity(0.94)))
                            .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                    }
                    .buttonStyle(PressScale(scale: 0.92))
                    .padding(10)
                }
            }
            .foregroundStyle(.white)
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: CodaTheme.Radius.featured, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CodaTheme.Radius.featured, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6)
            )
            .codaConcentricContainer(radius: CodaTheme.Radius.featured)
            .shadow(color: primaryTint.opacity(0.24), radius: 14, y: 7)
        }
        .buttonStyle(PressScale(scale: 0.975))
    }

    @ViewBuilder
    private var backgroundLayer: some View {
        switch style {
        case .mix(let palette, let variant):
            CodaFlowingGradient(palette: palette, variant: variant)
        case .cover(let url, let fallback):
            ZStack(alignment: .top) {
                LinearGradient(
                    colors: [fallback.first ?? CodaTheme.accent, primaryTint],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                if !url.isEmpty {
                    let coverH = height * 0.74
                    // Mirrored blurred continuation below artwork (Coda signature cover melt)
                    YMCoverImage(url: url, corner: 0)
                        .scaledToFill()
                        .frame(width: width, height: coverH)
                        .clipped()
                        .blur(radius: 24)
                        .scaleEffect(x: 1.35, y: -1.35)
                        .offset(y: coverH * 0.62)
                    YMCoverImage(url: url, corner: 0)
                        .scaledToFill()
                        .frame(width: width, height: coverH)
                        .clipped()
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .black, location: 0.0),
                                    .init(color: .black, location: 0.76),
                                    .init(color: .clear, location: 1.0),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                }
                // Top scrim ensures white badge & play button stay legible on bright/white covers
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.46), location: 0.0),
                        .init(color: .black.opacity(0.14), location: 0.22),
                        .init(color: .clear, location: 0.36),
                        .init(color: .clear, location: 0.50),
                        .init(color: .black.opacity(0.62), location: 1.0),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(width: width, height: height, alignment: .top)
            .clipped()
        }
    }
}

// MARK: - Coda Listening Mode Mood Tiles (Square Gradient Scene Grid)

struct CodaMoodTileSpec: Identifiable, Hashable {
    let id: String
    let title: String
    let symbol: String
    let hexPalette: [UInt32]
    let keyword: String

    var palette: [Color] { hexPalette.map(CodaTheme.rgb) }

    static let curated: [CodaMoodTileSpec] = [
        .init(id: "default", title: "默认漫游", symbol: "sparkles", hexPalette: [0x18A83A, 0x9AD03A, 0x0B5A2C, 0x22B3A0], keyword: ""),
        .init(id: "focus", title: "专注", symbol: "scope", hexPalette: [0x12799C, 0x55C2D6, 0x07324F, 0x2A5FB8], keyword: "纯音乐 专注"),
        .init(id: "emo", title: "深夜 EMO", symbol: "moon.stars.fill", hexPalette: [0x3A5FC0, 0x8FA3E8, 0x14204F, 0x6A4FB0], keyword: "深夜 伤感"),
        .init(id: "drive", title: "驾车", symbol: "car.fill", hexPalette: [0x2B6BFF, 0x85B8FF, 0x0B2A94, 0x6A63FF], keyword: "车载 节奏"),
        .init(id: "heal", title: "治愈", symbol: "leaf.fill", hexPalette: [0x00B596, 0x7FE8C8, 0x045E5C, 0x2FB9DE], keyword: "治愈 轻柔"),
        .init(id: "chill", title: "Chill", symbol: "cup.and.saucer.fill", hexPalette: [0xFF3F7F, 0xFF9EB8, 0xA0104F, 0xFF6F61], keyword: "Chill R&B"),
        .init(id: "sport", title: "运动燃脂", symbol: "flame.fill", hexPalette: [0xFF3B1F, 0xFF9A3D, 0x9A0A14, 0xF0386B], keyword: "运动 燃"),
        .init(id: "nostalgic", title: "怀旧经典", symbol: "music.mic", hexPalette: [0xC8662B, 0xF2B26A, 0x66280F, 0xB8452F], keyword: "经典 老歌"),
        .init(id: "sleep", title: "助眠", symbol: "bed.double.fill", hexPalette: [0x3B3FD8, 0x8F7BFF, 0x140F5E, 0x6A35D0], keyword: "助眠 轻音乐"),
        .init(id: "rain", title: "雨天", symbol: "cloud.rain.fill", hexPalette: [0x0A8BFF, 0x5FD6FF, 0x00409E, 0x1FC9C0], keyword: "雨天 民谣"),
        .init(id: "electronic", title: "电子派对", symbol: "bolt.fill", hexPalette: [0x8A2BFF, 0xFF4FD8, 0x2A0A7A, 0x2296FF], keyword: "电音 节奏"),
        .init(id: "happy", title: "开心", symbol: "sun.max.fill", hexPalette: [0xFF8A00, 0xFFCB3A, 0xB83A00, 0xFF5F3A], keyword: "轻快 开心"),
        .init(id: "ktv", title: "KTV 热唱", symbol: "music.quarternote.3", hexPalette: [0xC81F9E, 0xFF7AB8, 0x4A0A6B, 0x7A2BE0], keyword: "KTV 热门"),
        .init(id: "chinese", title: "国风韵律", symbol: "wind", hexPalette: [0xD6283A, 0xF2A65A, 0x6E0F1E, 0xC8502B], keyword: "国风 古风"),
    ]
}

struct CodaListeningModeCard: View {
    let spec: CodaMoodTileSpec
    var side: CGFloat = 104
    var flexibleWidth: Bool = false
    var isCurrent: Bool = false
    var isPlaying: Bool = false
    let onTap: () -> Void

    var body: some View {
        let p = spec.palette
        let shape = RoundedRectangle(cornerRadius: CodaTheme.Radius.tile, style: .continuous)
        Button(action: onTap) {
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: [p[0], p[3]], startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle()
                    .fill(p[1].opacity(0.65))
                    .frame(width: side * 0.85, height: side * 0.85)
                    .blur(radius: 14)
                    .offset(x: side * 0.28, y: -side * 0.30)
                LinearGradient(
                    stops: [.init(color: p[2].opacity(0), location: 0.38), .init(color: p[2].opacity(0.72), location: 1.0)],
                    startPoint: .top,
                    endPoint: .bottom
                )

                Image(systemName: spec.symbol)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.95))
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                Text(spec.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .padding(.horizontal, 11)
                    .padding(.bottom, 10)
            }
            .overlay(alignment: .topTrailing) {
                if isCurrent {
                    CodaPlayingEqualizer(active: isPlaying, color: .white, height: 12)
                        .padding(11)
                }
            }
            .frame(maxWidth: flexibleWidth ? .infinity : nil)
            .frame(width: flexibleWidth ? nil : side, height: side)
            .codaConcentricClip(fallback: CodaTheme.Radius.tile)
            .codaConcentricBorder(Color.white.opacity(0.18), lineWidth: 0.5, fallback: CodaTheme.Radius.tile)
            .overlay {
                if isCurrent {
                    RoundedRectangle(cornerRadius: CodaConcentric.inner(outer: CodaTheme.Radius.tile, inset: 3), style: .continuous)
                        .strokeBorder(Color.white.opacity(0.92), lineWidth: 1.5)
                        .padding(3)
                }
            }
            .shadow(color: p[2].opacity(0.20), radius: 8, y: 4)
        }
        .buttonStyle(PressScale(scale: 0.96))
    }
}

// MARK: - Coda Fluid Now Playing Backdrop (Equatable, Cover-Tinted Atmosphere)

struct CodaFluidNowPlayingBackdrop: View, Equatable {
    let coverURL: String
    let seed: UInt64
    var dimForLyrics: Bool = false

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.coverURL == rhs.coverURL && lhs.seed == rhs.seed && lhs.dimForLyrics == rhs.dimForLyrics
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = false

    private var accentOrbs: (Color, Color, Color) {
        let presets: [(UInt32, UInt32, UInt32)] = [
            (0x4A2B5F, 0x1E263D, 0x6E2C3E),
            (0x1D3B53, 0x2F1B41, 0x5C3328),
            (0x2B3A42, 0x4E2A3C, 0x1E2B3A),
            (0x5B2E2E, 0x243447, 0x3A254E),
            (0x1E4239, 0x26294A, 0x4B2B3F),
        ]
        let pick = presets[Int(seed % UInt64(presets.count))]
        return (CodaTheme.rgb(pick.0), CodaTheme.rgb(pick.1), CodaTheme.rgb(pick.2))
    }

    var body: some View {
        let orbs = accentOrbs
        GeometryReader { geo in
            let w = max(geo.size.width, 320)
            let h = max(geo.size.height, 480)
            ZStack {
                Color(red: 0.055, green: 0.055, blue: 0.075)

                // Soft cover color extraction via heavy GPU blur
                if !coverURL.isEmpty {
                    CoverBackdrop(url: coverURL)
                        .frame(width: w * 1.45, height: h * 1.45)
                        .saturation(1.42)
                        .blur(radius: 72)
                        .scaleEffect(phase ? 1.12 : 1.04)
                        .rotationEffect(.degrees(phase ? 10 : -8))
                        .opacity(dimForLyrics ? 0.56 : 0.72)
                }

                // Ambient slowly breathing fluid light blobs
                Circle()
                    .fill(orbs.0.opacity(0.60))
                    .frame(width: w * 0.95, height: w * 0.95)
                    .blur(radius: 85)
                    .offset(
                        x: phase ? -w * 0.24 : -w * 0.06,
                        y: phase ? -h * 0.28 : -h * 0.14
                    )

                Circle()
                    .fill(orbs.1.opacity(0.54))
                    .frame(width: w * 0.90, height: w * 0.90)
                    .blur(radius: 90)
                    .offset(
                        x: phase ? w * 0.28 : w * 0.10,
                        y: phase ? h * 0.22 : h * 0.08
                    )

                Circle()
                    .fill(orbs.2.opacity(0.38))
                    .frame(width: w * 0.72, height: w * 0.72)
                    .blur(radius: 80)
                    .offset(
                        x: phase ? w * 0.12 : -w * 0.20,
                        y: phase ? -h * 0.12 : h * 0.24
                    )

                // Dark readability scrim
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(dimForLyrics ? 0.42 : 0.26), location: 0.0),
                        .init(color: .black.opacity(dimForLyrics ? 0.52 : 0.34), location: 0.55),
                        .init(color: .black.opacity(dimForLyrics ? 0.68 : 0.56), location: 1.0),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 14).repeatForever(autoreverses: true)) {
                phase = true
            }
        }
    }
}

// MARK: - Coda Horizontal 3D Cover Flow Stage (with Mirror Floor Reflection)

struct CodaCoverFlowStage: View {
    let tracks: [MusicTrack]
    @Binding var focusIndex: Double
    let onPlay: (MusicTrack) -> Void
    let onOpenDetail: (MusicTrack) -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragDelta: CGFloat = 0
    @State private var lastTickIndex: Int = 0

    var body: some View {
        let count = tracks.count
        GeometryReader { geo in
            let side = max(132, min(geo.size.height * 0.66, geo.size.width * 0.62, 310))
            let dragStep = max(60, side * 0.42)
            let livePos = count == 0
                ? 0.0
                : max(0.0, min(Double(count - 1), focusIndex - Double(dragDelta / dragStep)))
            let centeredIdx = count == 0 ? 0 : min(count - 1, max(0, Int(livePos.rounded())))
            let lo = max(0, centeredIdx - 4)
            let hi = min(count, centeredIdx + 5)

            ZStack {
                ForEach(Array(lo..<hi), id: \.self) { idx in
                    let dist = CGFloat(Double(idx) - livePos)
                    let absDist = abs(dist)
                    let near = min(1, max(-1, dist))
                    let xOffset = (near * 0.62 + (dist - near) * 0.25) * side
                    let angle = reduceMotion ? 0.0 : Double(-near) * 62.0
                    let scale = reduceMotion ? (absDist < 0.5 ? 1.0 : 0.85) : (1.0 - abs(near) * 0.14 - max(0, absDist - 1) * 0.04)
                    let dim = min(0.55, Double(min(1, absDist) * 0.16 + max(0, absDist - 1) * 0.08))
                    let isCenter = absDist < 0.45
                    let track = tracks[idx]

                    VStack(spacing: 4) {
                        ZStack {
                            YMCoverImage(url: track.coverURL, corner: 16)
                                .frame(width: side, height: side)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .fill(Color.black.opacity(dim))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(Color.white.opacity(isCenter ? 0.22 : 0.08), lineWidth: 0.7)
                                )
                                .overlay(alignment: .topLeading) {
                                    if isCenter {
                                        HStack(spacing: 4) {
                                            Image(systemName: CodaTheme.sourceSymbol(for: track.source))
                                                .font(.system(size: 10.5, weight: .bold))
                                            Text(track.sourceDisplayLabel)
                                                .font(.system(size: 10.5, weight: .bold))
                                        }
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Capsule().fill(Color.black.opacity(0.42)))
                                        .padding(10)
                                    }
                                }
                                .overlay(alignment: .topTrailing) {
                                    if isCenter {
                                        Button {
                                            onPlay(track)
                                        } label: {
                                            Image(systemName: "play.fill")
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundStyle(.white)
                                                .offset(x: 1)
                                                .frame(width: 34, height: 34)
                                                .background(Circle().fill(Color.black.opacity(0.56)))
                                        }
                                        .buttonStyle(PressScale(scale: 0.92))
                                        .padding(10)
                                    }
                                }
                                .shadow(color: .black.opacity(scheme == .dark ? 0.48 : 0.22), radius: isCenter ? 22 : 10, y: isCenter ? 12 : 6)
                        }

                        // Soft floor mirror reflection (signature Coda Cover Flow)
                        YMCoverImage(url: track.coverURL, corner: 16)
                            .frame(width: side, height: side)
                            .scaleEffect(x: 1, y: -1)
                            .frame(width: side, height: side * 0.34, alignment: .top)
                            .clipped()
                            .opacity(scheme == .dark ? 0.24 : 0.20)
                            .mask(
                                LinearGradient(
                                    colors: [.black, .clear],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .allowsHitTesting(false)
                    }
                    .rotation3DEffect(
                        .degrees(angle),
                        axis: (x: 0, y: 1, z: 0),
                        perspective: 0.48
                    )
                    .scaleEffect(scale)
                    .offset(x: xOffset, y: side * 0.10)
                    .zIndex(100.0 - Double(absDist) * 10.0)
                    .onTapGesture {
                        if isCenter {
                            onOpenDetail(track)
                        } else {
                            withAnimation(.spring(response: 0.36, dampingFraction: 0.80)) {
                                focusIndex = Double(idx)
                            }
                            DS.tick()
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { v in
                        dragDelta = v.translation.width
                        let p = max(0.0, min(Double(max(0, count - 1)), focusIndex - Double(dragDelta / dragStep)))
                        let idx = Int(p.rounded())
                        if idx != lastTickIndex {
                            lastTickIndex = idx
                            DS.tick()
                        }
                    }
                    .onEnded { v in
                        let predicted = (focusIndex - Double(v.predictedEndTranslation.width / dragStep)).rounded()
                        let target = max(0.0, min(Double(max(0, count - 1)), predicted))
                        focusIndex = livePos
                        dragDelta = 0
                        withAnimation(reduceMotion ? .easeOut(duration: 0.16) : .spring(response: 0.36, dampingFraction: 0.82)) {
                            focusIndex = target
                        }
                        lastTickIndex = Int(target)
                    }
            )
        }
    }
}


import SwiftUI

/// Coda-inspired Music root tab (`推荐 · 探索 · 典藏 · 音乐库`), with dedicated iPad floating-sidebar
/// two-column layout and crisp iPhone single-column layout. All upstream music logic stays untouched.
struct MusicHomeView: View {
    enum SubTab: String, CaseIterable, Hashable {
        case discover = "推荐"
        case charts = "探索"
        case archive = "典藏"
        case library = "音乐库"

        var icon: String {
            switch self {
            case .discover: return "house.fill"
            case .charts: return "safari.fill"
            case .archive: return "square.stack.fill"
            case .library: return "music.note.list"
            }
        }
    }

    var isRootTab: Bool = true

    init(isRootTab: Bool = true) {
        self.isRootTab = isRootTab
    }

    @Environment(\.colorScheme) var scheme
    @Environment(\.layoutMetrics) var layout
    @Environment(\.railLeadingInset) var railInset
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @ObservedObject var store = MusicStore.shared
    @ObservedObject var player = MusicPlayerEngine.shared
    @ObservedObject var arbiter = AppAudioArbiter.shared
    @ObservedObject var pluginStore = PluginStore.shared
    @ObservedObject var accounts = PluginAccountManager.shared
    @ObservedObject var lxStore = LXMusicSourceStore.shared
    @ObservedObject var mfStore = MusicFreePluginStore.shared

    @State var subTab: SubTab = .discover
    @State var chartPluginID: String? = nil
    @State var charts: [MusicChart] = []
    @State var dailyTracks: [MusicTrack] = []
    @State var dailyIsPersonalized = false
    @State var recommendedPlaylists: [MusicPlaylist] = []
    @State var recPlaylistsPersonalized = false
    @State var fmTracks: [MusicTrack] = []
    @State var fmIsPersonalized = false
    @State var fmSourceLabel = "私人漫游"
    @State var loadingFM = false
    @State var activeMoodID: String? = nil
    @State var heroIndex = 0
    @State var loadingCharts = false
    @State var openedChart: MusicChart?

    struct YueqianPayload: Identifiable {
        let id = UUID()
        let track: MusicTrack
        let coverURL: String
        let hook: String
    }

    @State var searchText = ""
    @State var searchResults: [MusicTrack] = []
    @State var searchPlaylists: [MusicPlaylist] = []
    @State var searching = false
    @State var presentedYueqian: YueqianPayload?
    @State var yueqianHook: String = "谁都只得那双手 靠拥抱亦难任你拥有"
    @State var toastText: String?
    @State var archiveFocus: Double = 0
    @State var archiveDrag: CGFloat = 0
    @State var archiveLastIdx: Int = 0
    @State var librarySegment = 0
    @State var playlistQuery = ""
    @State var showAddNASSheet = false
    @State var showImportMF = false
    @State var showNewPlaylistAlert = false
    @State var newPlaylistName = ""
    @State var editingCookieSource: MusicSourcePref?
    @State var cookieDraft = ""
    @State var openedPlaylist: MusicPlaylist?

    var pad: CGFloat { layout.useRail ? 24 : 20 }
    var isWideLayout: Bool { layout.useRail && layout.width >= 760 }
    var mainContentWidth: CGFloat { max(320, layout.width - railInset) }
    /// Medium/unfolded canvas (e.g. iPhone Duo unfolded 669pt portrait, iPad mini/Split View).
    var isMediumOrWide: Bool { mainContentWidth >= 580 }
    /// Compact-height viewport (e.g. iPhone Duo folded 466×678pt outer display, iPhone SE).
    var isShortViewport: Bool { !isWideLayout && layout.height < 740 }

    var body: some View {
        ZStack(alignment: .top) {
            CodaTheme.canvas(scheme)
                .padding(.leading, -railInset)
                .ignoresSafeArea()

            if let cover = player.currentTrack?.coverURL.nilIfEmpty ?? charts.first?.coverURLs.first {
                MusicHomeAmbientBackdrop(coverURL: cover, isDark: scheme == .dark)
                    .equatable()
                    .padding(.leading, -railInset)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            if isWideLayout {
                iPadUnifiedShell
            } else {
                compactColumnShell
            }

            if let toastText {
                Text(toastText)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(CodaTheme.onPrimaryCTA(scheme))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(CodaTheme.primaryCTA(scheme)))
                    .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
                    .padding(.top, 54)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task {
            syncChartPlatformWithEnabledSources()
            if charts.isEmpty || recommendedPlaylists.isEmpty { await reloadCharts(force: false) }
            if store.hasAnyLoggedInSource && store.cloudPlaylists.isEmpty {
                _ = await store.syncCloudPlaylists()
            }
        }
        .compatOnChange(of: enabledSourcesFingerprint) { _ in
            syncChartPlatformWithEnabledSources()
            let allowSet = Set(catalogSources.map(\.id))
            charts = charts.filter { $0.pluginId.map { allowSet.contains($0) } ?? false }
            recommendedPlaylists = recommendedPlaylists.filter { $0.pluginId.map { allowSet.contains($0) } ?? false }
            dailyTracks = dailyTracks.filter { $0.pluginId.map { allowSet.contains($0) } ?? false }
            fmTracks = fmTracks.filter { $0.pluginId.map { allowSet.contains($0) } ?? false }
            heroIndex = 0
            Task { await reloadCharts(force: true) }
        }
        .compatOnChange(of: store.loginFingerprint) { _ in
            Task {
                await reloadCharts(force: true)
                if store.hasAnyLoggedInSource {
                    _ = await store.syncCloudPlaylists()
                }
            }
        }
        .task(id: yueqianTrack?.id) {
            guard let t = yueqianTrack else { return }
            let lrc = await MusicProviderHub.shared.fetchLyrics(
                for: t,
                lrclibEnabled: store.settings.lrclibEnabled
            )
            if let hook = MusicLyricsParser.pickYueqianHook(from: lrc) {
                yueqianHook = hook
            }
        }
        .compatOnChange(of: chartPluginID) { _ in
            Task { await reloadCharts(force: false) }
        }
        .sheet(item: $openedChart) { chart in
            MusicTrackListSheet(
                title: chart.name,
                subtitle: chart.updatedLabel,
                sourceLabel: chart.displaySourceLabel,
                tracks: chart.tracks,
                canClone: true,
                onClone: {
                    let res = store.cloneChartAsPlaylist(name: chart.name, tracks: chart.tracks)
                    showToast("已克隆到本地歌单：导入 \(res.added) 首\(res.skipped > 0 ? "，跳过 \(res.skipped) 首重复" : "")")
                }
            )
        }
        .sheet(item: $openedPlaylist) { pl in
            MusicTrackListSheet(
                title: pl.name,
                subtitle: pl.subtitle,
                sourceLabel: "本地歌单",
                tracks: pl.tracks,
                canClone: false,
                onClone: nil
            )
        }
        .sheet(item: $presentedYueqian) { payload in
            YueqianSheetView(track: payload.track, coverURL: payload.coverURL, lyricHook: payload.hook)
        }
        .sheet(isPresented: $showAddNASSheet) {
            MusicAddNASSheet { cfg in
                store.saveNAS(cfg)
                showToast("已保存 \(cfg.kind.label) 直连配置")
                Task {
                    let tracks = await MusicProviderHub.shared.fetchNASTracks(config: cfg)
                    store.setNASTracks(tracks, for: cfg.id)
                    if !tracks.isEmpty { showToast("已直连 \(cfg.name)：加载 \(tracks.count) 首曲目") }
                }
            }
        }
        .sheet(isPresented: $showImportMF) {
            MusicImportMFSheet { msg in
                showToast(msg)
                Task { await reloadCharts(force: true) }
            }
        }
        .sheet(item: $editingCookieSource) { src in
            DSSheet("配置 \(src.kind.fullName) Cookie", subtitle: "可选：仅存于本机，用于解锁无损/会员直链，无任何服务端中转") {
                VStack(alignment: .leading, spacing: 14) {
                    TextEditor(text: $cookieDraft)
                        .font(.system(size: 13, design: .monospaced))
                        .frame(height: 120)
                        .padding(8)
                        .background(CodaTheme.fill(scheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    HStack(spacing: 12) {
                        Button("清除") {
                            store.setSourceCookie(src.id, cookie: nil)
                            editingCookieSource = nil
                            showToast("已清除本机 Cookie")
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(CodaTheme.fill(scheme), in: Capsule())
                        Button("保存") {
                            store.setSourceCookie(src.id, cookie: cookieDraft)
                            editingCookieSource = nil
                            showToast("已保存至本机存储")
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(CodaTheme.onPrimaryCTA(scheme))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Capsule().fill(CodaTheme.primaryCTA(scheme)))
                    }
                    Spacer()
                }
                .padding(20)
            }
        }
        .alert("新建本地歌单", isPresented: $showNewPlaylistAlert) {
            TextField("歌单名称", text: $newPlaylistName)
            Button("取消", role: .cancel) { newPlaylistName = "" }
            Button("创建") {
                store.createPlaylist(name: newPlaylistName)
                newPlaylistName = ""
                showToast("已创建本地歌单")
            }
        }
    }

    // MARK: - Responsive Shells (iPad Unified Top Bar + Full-Width Canvas vs. iPhone Compact Column)

    private var iPadUnifiedShell: some View {
        VStack(spacing: 0) {
            // Single sleek Coda × iDuanJu top bar — eliminates double sidebar next to host GlassNavigationRail
            HStack(spacing: 12) {
                if !isRootTab {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(CodaTheme.accent)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(CodaTheme.fill(scheme)))
                    }
                    .buttonStyle(PressScale(scale: 0.92))
                }

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(subTab.rawValue)
                        .font(.system(size: mainContentWidth >= 960 ? 28 : 24, weight: .bold))
                        .foregroundStyle(CodaTheme.fg(scheme))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    if !catalogSources.isEmpty && mainContentWidth >= 980 {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(CodaTheme.accent)
                                .frame(width: 6, height: 6)
                            Text("\(catalogSources.count) 源")
                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(CodaTheme.secondary(scheme))
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(Capsule().fill(CodaTheme.fill(scheme)))
                        .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .layoutPriority(2)

                // Centered Coda segmented capsule (never truncates tab labels on unfolded Duo / Split View)
                HStack(spacing: 4) {
                    ForEach(SubTab.allCases, id: \.self) { tab in
                        let selected = subTab == tab
                        Button {
                            withAnimation(DS.motion(.easeOut(duration: 0.18), reduce: reduceMotion)) {
                                subTab = tab
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: tab.icon)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(selected ? CodaTheme.accent : CodaTheme.secondary(scheme))
                                Text(tab.rawValue)
                                    .font(.system(size: 13.5, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? CodaTheme.fg(scheme) : CodaTheme.secondary(scheme))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            .padding(.horizontal, mainContentWidth >= 960 ? 13 : 10)
                            .frame(height: 32)
                            .background(
                                Capsule()
                                    .fill(selected ? CodaTheme.surface(scheme) : Color.clear)
                                    .shadow(color: selected ? .black.opacity(scheme == .dark ? 0.34 : 0.08) : .clear, radius: 5, y: 2)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(
                    Capsule()
                        .fill(CodaTheme.fill(scheme))
                        .overlay(Capsule().strokeBorder(CodaTheme.divider(scheme), lineWidth: 0.5))
                )
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(2)
                .padding(.leading, 4)

                Spacer(minLength: 6)

                // Compact music-only search field (distinct from host top-left global search orb)
                codaSearchField(compact: true)
                    .frame(minWidth: 112, maxWidth: mainContentWidth >= 1060 ? 280 : 188)
                    .layoutPriority(0)

                // Quick Favorites shortcut
                Button {
                    withAnimation(DS.motion(.easeOut(duration: 0.18), reduce: reduceMotion)) {
                        subTab = .library
                        librarySegment = 0
                    }
                } label: {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(CodaTheme.heart)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(CodaTheme.fill(scheme)))
                }
                .buttonStyle(PressScale(scale: 0.92))
                .accessibilityLabel("我喜欢的音乐")

                if let yTrack = yueqianTrack {
                    Button {
                        presentedYueqian = YueqianPayload(
                            track: yTrack,
                            coverURL: resolvedCover(for: yTrack),
                            hook: yueqianHook
                        )
                    } label: {
                        Image(systemName: "sparkles")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(CodaTheme.accent)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(CodaTheme.fill(scheme)))
                    }
                    .buttonStyle(PressScale(scale: 0.92))
                    .accessibilityLabel("今日乐签")
                }

                Button { Router.push(.musicSettings) } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(CodaTheme.accent)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(CodaTheme.fill(scheme)))
                }
                .buttonStyle(PressScale(scale: 0.92))
                .accessibilityLabel("音乐与音源设置")
            }
            .padding(.horizontal, pad)
            .padding(.top, 10)
            .padding(.bottom, 10)

            activeSubTabContent
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var compactColumnShell: some View {
        activeSubTabContent
            .liquidTopBar {
                compactHeaderBar
            }
    }

    private var compactHeaderBar: some View {
        VStack(spacing: 0) {
            // Clean Coda iPhone Top Bar: Bold Title + Settings button
            HStack(spacing: 10) {
                if !isRootTab {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(CodaTheme.accent)
                            .frame(width: 36, height: 36)
                            .codaGlassSurface(Circle())
                    }
                    .buttonStyle(PressScale(scale: 0.92))
                }

                Text(subTab.rawValue)
                    .font(.system(size: isShortViewport ? 24 : 28, weight: .bold))
                    .foregroundStyle(CodaTheme.fg(scheme))

                Spacer(minLength: 8)

                if let yTrack = yueqianTrack, subTab == .discover {
                    Button {
                        presentedYueqian = YueqianPayload(
                            track: yTrack,
                            coverURL: resolvedCover(for: yTrack),
                            hook: yueqianHook
                        )
                    } label: {
                        Image(systemName: "sparkles")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(CodaTheme.accent)
                            .frame(width: 36, height: 36)
                            .ymControlSurface(Circle(), floating: true)
                    }
                    .buttonStyle(PressScale(scale: 0.92))
                    .accessibilityLabel("今日乐签")
                }

                Button { Router.push(.musicSettings) } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(CodaTheme.accent)
                        .frame(width: 36, height: 36)
                        .ymControlSurface(Circle(), floating: true)
                }
                .buttonStyle(PressScale(scale: 0.92))
                .accessibilityLabel("音乐与音源设置")
            }
            .padding(.horizontal, pad)
            .padding(.top, isShortViewport ? 4 : (isRootTab ? 8 : 6))
            .padding(.bottom, isShortViewport ? 6 : 10)

            // Sleek Coda Liquid Glass pill switcher (stays crisp over scrolled artwork under liquidTopBar)
            HStack(spacing: 6) {
                ForEach(SubTab.allCases, id: \.self) { tab in
                    let selected = subTab == tab
                    Button {
                        withAnimation(DS.motion(.easeOut(duration: 0.18), reduce: reduceMotion)) {
                            subTab = tab
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(selected ? CodaTheme.accent : CodaTheme.fg(scheme).opacity(0.72))
                            Text(tab.rawValue)
                                .font(.system(size: 13.5, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? CodaTheme.fg(scheme) : CodaTheme.fg(scheme).opacity(0.76))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(
                            Capsule()
                                .fill(selected ? CodaTheme.surface(scheme) : Color.clear)
                                .shadow(color: selected ? .black.opacity(scheme == .dark ? 0.30 : 0.10) : .clear, radius: 5, y: 2)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .ymDockSurface(Capsule(style: .continuous))
            .padding(.horizontal, pad)
            .padding(.bottom, 8)
        }
    }

    /// Exact bottom padding for scrollable music tabs.
    /// On compact iPhone, RootTabView.Stack already reserves GlassTabBar.clearance via safeAreaInset,
    /// so adding only the remaining clearance avoids large empty voids when scrolled to the bottom.
    var scrollBottomClearance: CGFloat {
        if isWideLayout {
            return player.shouldShowGlobalMiniBar ? 104 : 32
        }
        return player.shouldShowGlobalMiniBar ? 82 : 20
    }

    private func cleanChartCaption(_ raw: String) -> String {
        let parts = raw
            .components(separatedBy: "·")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if parts.count == 2,
           parts[0].contains("更新"),
           parts[1].contains("更新"),
           !parts[0].contains(where: \.isNumber) {
            return parts[1]
        }
        return raw
    }

    @ViewBuilder
    private var activeSubTabContent: some View {
        switch subTab {
        case .discover: discoverScroll
        case .charts: chartsScroll
        case .archive: archiveStage
        case .library: libraryScroll
        }
    }

    // MARK: - Data Computed Helpers (Unchanged Business Logic)

    struct MusicCatalogEntry: Identifiable, Hashable {
        let id: String
        let name: String
        let version: String
    }

    var installedMusicPlugins: [InstalledPlugin] {
        pluginStore.plugins.filter { $0.enabled && $0.manifest.type == .music }
    }

    var catalogSources: [MusicCatalogEntry] {
        installedMusicPlugins.map { MusicCatalogEntry(id: $0.id, name: $0.manifest.name, version: $0.manifest.version) }
            + mfStore.enabledPlugins().map { MusicCatalogEntry(id: $0.pluginID, name: $0.name, version: $0.version) }
    }

    var enabledSourcesFingerprint: String {
        catalogSources.map { "\($0.id):\($0.version)" }.joined(separator: ",")
    }

    var visibleCharts: [MusicChart] {
        let allow = Set(catalogSources.map(\.id))
        return charts.filter { $0.pluginId.map { allow.contains($0) } ?? false }
    }

    var visibleRecommendedPlaylists: [MusicPlaylist] {
        let allow = Set(catalogSources.map(\.id))
        return recommendedPlaylists.filter { $0.pluginId.map { allow.contains($0) } ?? false }
    }

    var searchPlaceholderText: String {
        var names = catalogSources.map(\.name)
        if !store.nasConfigs.isEmpty { names.append("个人 NAS") }
        if names.isEmpty { return "搜索歌曲、歌手或专辑" }
        return names.count > 1 ? "聚合搜索（\(names.prefix(3).joined(separator: " / "))）" : "搜索 \(names[0]) 歌曲、歌手、专辑"
    }

    var heroTracks: [MusicTrack] {
        let pool = dailyTracks
            + visibleCharts.flatMap(\.tracks)
            + store.recents
        var seen = Set<String>()
        var picked: [MusicTrack] = []
        for t in pool where !t.coverURL.isEmpty && seen.insert(t.id).inserted {
            picked.append(t)
            if picked.count >= 5 { break }
        }
        if picked.isEmpty, let first = pool.first { return [first] }
        return picked
    }

    func syncChartPlatformWithEnabledSources() {
        let ids = catalogSources.map(\.id)
        if ids.isEmpty {
            chartPluginID = nil
        } else if let cur = chartPluginID {
            if !ids.contains(cur) { chartPluginID = ids.count == 1 ? ids.first : nil }
        } else if ids.count == 1 {
            chartPluginID = ids.first
        }
    }

    var yueqianTrack: MusicTrack? {
        store.favorites.first(where: { !$0.coverURL.isEmpty })
            ?? store.recents.first(where: { !$0.coverURL.isEmpty })
            ?? dailyTracks.first(where: { !$0.coverURL.isEmpty })
            ?? visibleCharts.first?.tracks.first
            ?? store.favorites.first
            ?? store.recents.first
    }

    func resolvedCover(for track: MusicTrack) -> String {
        if !track.coverURL.isEmpty { return track.coverURL }
        for c in visibleCharts {
            if let hit = c.tracks.first(where: { ($0.id == track.id || $0.title == track.title) && !$0.coverURL.isEmpty }) {
                return hit.coverURL
            }
        }
        return visibleCharts.first?.coverURLs.first ?? ""
    }

    // MARK: - 1. 推荐 (Coda Home: Featured Flowing Cards + 3-Row Track Matrix + Mood Scenes + Cover Shelves)

    var discoverScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: isShortViewport ? 18 : 26) {
                if !isWideLayout && (!catalogSources.isEmpty || !store.nasConfigs.isEmpty) {
                    codaSearchField(compact: false)
                        .padding(.horizontal, pad)
                        .padding(.top, 4)
                }

                if !searchResults.isEmpty || !searchPlaylists.isEmpty {
                    VStack(alignment: .leading, spacing: 18) {
                        if !searchPlaylists.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                CodaSectionHeader("相关歌单", subtitle: "在线找到 \(searchPlaylists.count) 个歌单", trailing: {
                                    if searchResults.isEmpty {
                                        Button("清空") {
                                            searchResults = []
                                            searchPlaylists = []
                                            searchText = ""
                                        }
                                        .font(.system(size: 13.5, weight: .medium))
                                        .foregroundStyle(CodaTheme.accent)
                                    }
                                })
                                .padding(.horizontal, pad)

                                let cardSide: CGFloat = isWideLayout ? 154 : 136
                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(alignment: .top, spacing: 14) {
                                        ForEach(searchPlaylists) { pl in
                                            codaPlaylistCoverCard(pl, side: cardSide)
                                        }
                                    }
                                    .padding(.horizontal, pad)
                                }
                            }
                        }

                        if !searchResults.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                CodaSectionHeader("聚合搜索结果", subtitle: "共 \(searchResults.count) 首", trailing: {
                                    Button("清空") {
                                        searchResults = []
                                        searchPlaylists = []
                                        searchText = ""
                                    }
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(CodaTheme.accent)
                                })
                                LazyVStack(spacing: 0) {
                                    ForEach(searchResults.prefix(30)) { t in
                                        MusicTrackRow(track: t, isCurrent: player.currentTrack?.id == t.id) {
                                            player.play(track: t, in: searchResults, openFull: false)
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, pad)
                        }
                    }
                } else if catalogSources.isEmpty {
                    codaEmptySourcesView
                        .padding(.horizontal, pad)
                } else {
                    // 1) 专属精选推荐 — Coda Tall Flowing Gradient & Cover-Melt Featured Cards
                    VStack(alignment: .leading, spacing: 14) {
                        CodaSectionHeader("专属精选推荐")
                            .padding(.horizontal, pad)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 14) {
                                let cardW: CGFloat = isWideLayout ? 232 : (isShortViewport ? 184 : 206)
                                let cardH: CGFloat = isWideLayout ? 308 : (isShortViewport ? 216 : 276)
                                let dailyCover = dailyTracks.first?.coverURL ?? heroTracks.first?.coverURL ?? ""
                                let dailyDesc = dailyTracks.prefix(3).map(\.title).joined(separator: "、")

                                // Card 1: 每日推荐
                                CodaFeaturedCard(
                                    badgeText: dailyIsPersonalized ? "私人日推" : "每日推荐",
                                    badgeSymbol: "calendar",
                                    headline: "每日推荐",
                                    caption: dailyIsPersonalized ? "根据你的口味每天更新" : "今日多源精选混排",
                                    detail: dailyDesc.isEmpty ? "30 首为你挑选的今日曲目" : dailyDesc,
                                    style: dailyCover.isEmpty
                                        ? .mix(palette: CodaTheme.limeMixPalette, variant: 0)
                                        : .cover(url: dailyCover, fallbackPalette: CodaTheme.limeMixPalette),
                                    width: cardW,
                                    height: cardH,
                                    onTap: { Router.push(.musicDailyRec(dailyTracks)) },
                                    onPlay: {
                                        if let first = dailyTracks.first {
                                            player.play(track: first, in: dailyTracks, openFull: false)
                                        }
                                    }
                                )

                                // Card 2: 私人漫游 (FM)
                                CodaFeaturedCard(
                                    badgeText: fmIsPersonalized ? "私人漫游" : "电台漫游",
                                    badgeSymbol: "dot.radiowaves.left.and.right",
                                    headline: "私人漫游",
                                    caption: "随心探索 · 无缝切歌",
                                    detail: fmTracks.first.map { "\($0.title) · \($0.primaryArtistName)" } ?? "直连多源探索你的专属电台",
                                    style: .mix(palette: CodaTheme.oceanMixPalette, variant: 1),
                                    width: cardW,
                                    height: cardH,
                                    onTap: { triggerPersonalFM() },
                                    onPlay: { triggerPersonalFM() }
                                )

                                // Card 3: 心动模式 / 我喜欢的音乐
                                CodaFeaturedCard(
                                    badgeText: "音乐库",
                                    badgeSymbol: "heart.fill",
                                    headline: "心动模式",
                                    caption: "只听喜欢的",
                                    detail: store.favorites.isEmpty
                                        ? "红心收藏后开启你的专属循环"
                                        : "已收藏 \(store.favorites.count) 首 · \(store.favorites.prefix(2).map(\.title).joined(separator: "、"))",
                                    style: .mix(palette: CodaTheme.heartMixPalette, variant: 2),
                                    width: cardW,
                                    height: cardH,
                                    onTap: {
                                        if let first = store.favorites.first {
                                            player.play(track: first, in: store.favorites, openFull: false)
                                        } else {
                                            subTab = .library
                                            librarySegment = 0
                                        }
                                    },
                                    onPlay: {
                                        if !store.favorites.isEmpty {
                                            let shuf = store.favorites.shuffled()
                                            player.play(track: shuf[0], in: shuf, openFull: false)
                                        } else if let first = dailyTracks.first ?? visibleCharts.first?.tracks.first {
                                            player.play(track: first, in: dailyTracks.isEmpty ? (visibleCharts.first?.tracks ?? [first]) : dailyTracks, openFull: false)
                                        } else {
                                            subTab = .library
                                            librarySegment = 0
                                        }
                                    }
                                )

                                // Extra platform radar / chart featured cards (or Coda shimmer slots on iPad while loading)
                                if visibleCharts.isEmpty && loadingCharts {
                                    ForEach(0..<2, id: \.self) { _ in
                                        RoundedRectangle(cornerRadius: CodaTheme.Radius.featured, style: .continuous)
                                            .fill(CodaTheme.subtleFill(scheme))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: CodaTheme.Radius.featured, style: .continuous)
                                                    .strokeBorder(CodaTheme.divider(scheme), lineWidth: 0.6)
                                            )
                                            .overlay {
                                                ProgressView().tint(CodaTheme.accent)
                                            }
                                            .frame(width: cardW, height: cardH)
                                    }
                                } else {
                                    ForEach(Array(visibleCharts.prefix(3).enumerated()), id: \.element.id) { idx, chart in
                                        let p = CodaTheme.palette(forName: chart.displaySourceLabel)
                                        let topNames = chart.previewTracks.prefix(3).map(\.title).joined(separator: "、")
                                        CodaFeaturedCard(
                                            badgeText: chart.displaySourceLabel,
                                            badgeSymbol: "chart.line.uptrend.xyaxis",
                                            headline: chart.name,
                                            caption: cleanChartCaption(chart.updatedLabel),
                                            detail: topNames.isEmpty ? "实时热门趋势榜单" : topNames,
                                            style: (chart.coverURLs.first?.isEmpty == false && idx % 2 == 1)
                                                ? .cover(url: chart.coverURLs.first ?? "", fallbackPalette: p)
                                                : .mix(palette: p, variant: idx + 3),
                                            width: cardW,
                                            height: cardH,
                                            onTap: { Router.push(.musicChart(chart)) },
                                            onPlay: chart.tracks.first.map { first in
                                                { player.play(track: first, in: chart.tracks, openFull: false) }
                                            }
                                        )
                                    }
                                }
                            }
                            .padding(.horizontal, pad)
                        }
                        .codaCompatScrollClipDisabled()
                    }

                    // 2) 为你推荐 — Coda 3-Row Horizontal Track Matrix
                    let recSongs = dailyTracks.isEmpty ? visibleCharts.flatMap(\.tracks) : dailyTracks
                    if !recSongs.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            CodaSectionHeader(
                                dailyIsPersonalized ? "根据你喜爱的歌曲推荐" : "为你精选歌曲",
                                showChevron: true,
                                onTapTitle: { Router.push(.musicDailyRec(recSongs)) }
                            )
                            .padding(.horizontal, pad)

                            let colSpacing: CGFloat = isWideLayout ? pad + 8 : 20
                            let colWidth: CGFloat = {
                                let avail = mainContentWidth - pad * 2
                                if isWideLayout {
                                    // Full-width iPad canvas fits 3 crisp columns on >=860pt, 2 on narrower split,
                                    // and spacing > pad keeps column 4 cleanly off-edge (no 2pt bezel sliver after floor()).
                                    let targetCols: CGFloat = avail >= 860 ? 3 : 2
                                    return floor((avail - colSpacing * (targetCols - 1)) / targetCols)
                                }
                                if isMediumOrWide {
                                    // Unfolded Duo portrait (669pt): fit 2 balanced full columns cleanly.
                                    return floor((avail - colSpacing) / 2)
                                }
                                return max(258, min(306, avail - 62))
                            }()
                            let capped = Array(recSongs.prefix(15))
                            let columns = stride(from: 0, to: capped.count, by: 3).map {
                                Array(capped[$0..<min($0 + 3, capped.count)])
                            }

                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: colSpacing) {
                                    ForEach(Array(columns.enumerated()), id: \.offset) { _, group in
                                        VStack(spacing: 0) {
                                            ForEach(group) { track in
                                                MusicTrackRow(
                                                    track: track,
                                                    isCurrent: player.currentTrack?.id == track.id,
                                                    dense: true,
                                                    showDivider: false
                                                ) {
                                                    player.play(track: track, in: recSongs, openFull: false)
                                                }
                                            }
                                        }
                                        .frame(width: colWidth)
                                    }
                                }
                                .padding(.horizontal, pad)
                            }
                        }
                    }

                    // 3) 听歌模式 — Coda Listening Scenes Blurred Panel + Square Mood Tiles
                    VStack(alignment: .leading, spacing: 12) {
                        CodaSectionHeader("听歌模式", subtitle: "按当下氛围一键开启场景电台")
                            .padding(.horizontal, pad)

                        let moods = CodaMoodTileSpec.curated
                        let moodInset: CGFloat = 12
                        let moodOuterRadius = CodaConcentric.outer(inner: CodaTheme.Radius.tile, inset: moodInset) // 28pt == 16 + 12
                        Group {
                            if isWideLayout {
                                // Responsive 7×2 grid fills 100% of the wide mood panel in both iPad Portrait & Landscape
                                LazyVGrid(
                                    columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 7),
                                    spacing: 10
                                ) {
                                    ForEach(moods) { mood in
                                        CodaListeningModeCard(
                                            spec: mood,
                                            side: 104,
                                            flexibleWidth: true,
                                            isCurrent: activeMoodID == mood.id,
                                            isPlaying: player.isPlaying
                                        ) {
                                            triggerMoodScene(mood)
                                        }
                                    }
                                }
                                .padding(moodInset)
                            } else {
                                // Size tiles so 3 full vibrant columns + a clear ~55% peek of column 4 show cleanly
                                // inside the concentric rounded card (R_outer 28 = R_inner 16 + inset 12).
                                let cardW = max(300, mainContentWidth - pad * 2)
                                let visibleCols: CGFloat = isMediumOrWide ? 5.45 : 3.45
                                let tileSide = max(86, min(104, floor((cardW - moodInset - (ceil(visibleCols) - 1) * 10) / visibleCols)))
                                let pairs = stride(from: 0, to: moods.count, by: 2).map {
                                    Array(moods[$0..<min($0 + 2, moods.count)])
                                }
                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(spacing: 10) {
                                        ForEach(Array(pairs.enumerated()), id: \.offset) { _, col in
                                            VStack(spacing: 10) {
                                                ForEach(col) { mood in
                                                    CodaListeningModeCard(
                                                        spec: mood,
                                                        side: tileSide,
                                                        isCurrent: activeMoodID == mood.id,
                                                        isPlaying: player.isPlaying
                                                    ) {
                                                        triggerMoodScene(mood)
                                                    }
                                                }
                                            }
                                        }
                                    }
                                    .padding(.horizontal, moodInset)
                                    .padding(.vertical, moodInset)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: moodOuterRadius, style: .continuous))
                            }
                        }
                        .background {
                            ZStack {
                                if scheme == .dark {
                                    Color(red: 0.11, green: 0.12, blue: 0.15)
                                    if let cover = player.currentTrack?.coverURL.nilIfEmpty ?? heroTracks.first?.coverURL {
                                        CoverBackdrop(url: cover)
                                            .blur(radius: 36)
                                            .opacity(0.48)
                                    }
                                    Color.black.opacity(0.32)
                                } else {
                                    CodaTheme.surface(scheme)
                                    if let cover = player.currentTrack?.coverURL.nilIfEmpty ?? heroTracks.first?.coverURL {
                                        CoverBackdrop(url: cover)
                                            .blur(radius: 40)
                                            .opacity(0.08)
                                    }
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: moodOuterRadius, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: moodOuterRadius, style: .continuous)
                                    .strokeBorder(CodaTheme.divider(scheme), lineWidth: 0.7)
                            )
                            .shadow(color: .black.opacity(scheme == .dark ? 0.22 : 0.05), radius: 12, y: 4)
                        }
                        .codaConcentricContainer(radius: moodOuterRadius)
                        .padding(.horizontal, pad)
                    }

                    // 4) 推荐歌单 — Coda 20pt Rounded Cover Shelf
                    if !visibleRecommendedPlaylists.isEmpty {
                        VStack(alignment: .leading, spacing: 14) {
                            CodaSectionHeader(
                                recPlaylistsPersonalized ? "个性推荐歌单" : "精选歌单",
                                showChevron: true,
                                onTapTitle: { subTab = .charts }
                            ) {
                                Button {
                                    Task { await reloadCharts(force: true) }
                                } label: {
                                    Label("换一批", systemImage: "arrow.clockwise")
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(CodaTheme.secondary(scheme))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, pad)

                            let cardSide: CGFloat = isWideLayout ? 166 : 148
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 14) {
                                    ForEach(visibleRecommendedPlaylists) { pl in
                                        codaPlaylistCoverCard(pl, side: cardSide)
                                    }
                                }
                                .padding(.horizontal, pad)
                            }
                        }
                    }

                    // 5) 排行榜速览
                    if !visibleCharts.isEmpty {
                        VStack(alignment: .leading, spacing: 14) {
                            CodaSectionHeader("排行榜", showChevron: true, onTapTitle: { subTab = .charts })
                                .padding(.horizontal, pad)

                            let gridCols = mainContentWidth >= 1120 ? 3 : (isMediumOrWide ? 2 : 1)
                            LazyVGrid(
                                columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: gridCols),
                                spacing: 14
                            ) {
                                ForEach(visibleCharts.prefix(isMediumOrWide ? 6 : 2)) { c in
                                    chartCard(c)
                                }
                            }
                            .padding(.horizontal, pad)
                        }
                    }

                    // 6) 最近播放
                    let recentPool: [MusicTrack] = {
                        let withCover = store.recents.filter { !$0.coverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                        let withoutCover = store.recents.filter { $0.coverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                        return Array((withCover + withoutCover).prefix(12))
                    }()
                    if !recentPool.isEmpty {
                        VStack(alignment: .leading, spacing: 14) {
                            CodaSectionHeader("最近播放", showChevron: true, onTapTitle: {
                                subTab = .library
                                librarySegment = 3
                            })
                            .padding(.horizontal, pad)

                            let cardSide: CGFloat = isWideLayout ? 148 : 130
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 14) {
                                    ForEach(recentPool) { t in
                                        Button {
                                            player.play(track: t, in: recentPool)
                                        } label: {
                                            VStack(alignment: .leading, spacing: 7) {
                                                YMCoverImage(url: t.coverURL, corner: CodaTheme.Radius.shelfCover)
                                                    .frame(width: cardSide, height: cardSide)
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: CodaTheme.Radius.shelfCover, style: .continuous)
                                                            .strokeBorder(CodaTheme.divider(scheme), lineWidth: 0.5)
                                                    )
                                                Text(t.title)
                                                    .font(.system(size: 13.5, weight: .semibold))
                                                    .foregroundStyle(player.currentTrack?.id == t.id ? CodaTheme.accent : CodaTheme.fg(scheme))
                                                    .lineLimit(1)
                                                Text(t.artist)
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(CodaTheme.secondary(scheme))
                                                    .lineLimit(1)
                                            }
                                            .frame(width: cardSide, alignment: .leading)
                                        }
                                        .buttonStyle(PressScale(scale: 0.97))
                                    }
                                }
                                .padding(.horizontal, pad)
                            }
                        }
                    }
                }
            }
            .padding(.bottom, scrollBottomClearance)
        }
        .scrollIndicators(.hidden)
        .refreshable { await reloadCharts(force: true) }
    }

    func codaSearchField(compact: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: compact ? 13.5 : 15, weight: .medium))
                .foregroundStyle(CodaTheme.secondary(scheme))
            TextField(
                "",
                text: $searchText,
                prompt: Text(compact ? "搜歌曲、歌手、专辑" : searchPlaceholderText).foregroundColor(CodaTheme.tertiary(scheme))
            )
            .font(.system(size: compact ? 13.5 : 14.5))
            .foregroundStyle(CodaTheme.fg(scheme))
            .submitLabel(.search)
            .onSubmit {
                if subTab == .archive || subTab == .library { subTab = .discover }
                Task { await runSearch() }
            }

            if searching {
                ProgressView().scaleEffect(0.75).tint(CodaTheme.accent)
            } else if !searchText.isEmpty {
                Button {
                    searchText = ""
                    searchResults = []
                    searchPlaylists = []
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14.5))
                        .foregroundStyle(CodaTheme.tertiary(scheme))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, compact ? 12 : 14)
        .frame(height: compact ? 36 : 42)
        .background(
            Capsule(style: .continuous)
                .fill(CodaTheme.fill(scheme))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(CodaTheme.divider(scheme), lineWidth: compact ? 0.5 : 0.4)
                )
        )
    }

    func codaPlaylistCoverCard(_ pl: MusicPlaylist, side: CGFloat) -> some View {
        Button {
            Router.push(.musicPlaylist(pl))
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                ZStack {
                    YMCoverImage(url: pl.displayCoverURL, corner: 18)
                        .frame(width: side, height: side)
                }
                .overlay(alignment: .topLeading) {
                    if let src = pl.source {
                        HStack(spacing: 3) {
                            Image(systemName: CodaTheme.sourceSymbol(for: src))
                                .font(.system(size: 9.5, weight: .bold))
                            Text(src.label)
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(Color.black.opacity(0.32)))
                        .padding(8)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if let badge = pl.playCountText, !badge.isEmpty {
                        HStack(spacing: 3) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 7.5, weight: .bold))
                            Text(badge)
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(Color.black.opacity(0.45)))
                        .padding(8)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(CodaTheme.divider(scheme), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(scheme == .dark ? 0.25 : 0.08), radius: 8, y: 4)

                Text(pl.name)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(CodaTheme.fg(scheme))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(width: side, alignment: .leading)
            }
            .frame(width: side, alignment: .topLeading)
        }
        .buttonStyle(PressScale(scale: 0.97))
    }

    private var codaEmptySourcesView: some View {
        let activeLX = lxStore.sources.filter(\.enabled)
        return VStack(spacing: 18) {
            VStack(spacing: 18) {
                ZStack {
                    Circle()
                        .fill(CodaTheme.accentGradient(scheme))
                        .frame(width: 68, height: 68)
                    Image(systemName: activeLX.isEmpty ? "music.note.list" : "waveform.badge.magnifyingglass")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(CodaTheme.onAccent(scheme))
                }

                VStack(spacing: 6) {
                    Text(activeLX.isEmpty ? "暂未安装音乐插件" : "已导入洛雪音源，还需曲库插件")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(CodaTheme.fg(scheme))
                    Text(
                        activeLX.isEmpty
                            ? "App 保持纯净，不内置第三方在线音乐平台。可导入外部音乐插件（.idjplugin）、MusicFree 插件，或连接个人 NAS 与洛雪音源。"
                            : "已启用「\(activeLX.map(\.name).joined(separator: "、"))」。洛雪 .js 仅负责音频直链解析，导入任意曲库插件即可搜歌看榜并自动联动。"
                    )
                    .font(.system(size: 13.5))
                    .foregroundStyle(CodaTheme.secondary(scheme))
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                }

                VStack(spacing: 10) {
                    Button {
                        Router.push(.plugins)
                    } label: {
                        Text("前往插件管理安装音乐插件")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(CodaTheme.onPrimaryCTA(scheme))
                            .frame(maxWidth: isWideLayout ? 260 : .infinity, minHeight: 44)
                            .background(Capsule().fill(CodaTheme.primaryCTA(scheme)))
                    }
                    .buttonStyle(PressScale(scale: 0.96))

                    HStack(spacing: 10) {
                        Button {
                            showImportMF = true
                        } label: {
                            Text("导入 MusicFree")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(CodaTheme.fg(scheme))
                                .frame(maxWidth: isWideLayout ? 140 : .infinity, minHeight: 40)
                                .background(Capsule().fill(CodaTheme.fill(scheme)))
                        }
                        .buttonStyle(PressScale(scale: 0.96))

                        Button {
                            showAddNASSheet = true
                        } label: {
                            Text("连接个人 NAS")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(CodaTheme.fg(scheme))
                                .frame(maxWidth: isWideLayout ? 140 : .infinity, minHeight: 40)
                                .background(Capsule().fill(CodaTheme.fill(scheme)))
                        }
                        .buttonStyle(PressScale(scale: 0.96))
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 26)
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
            .background(
                // Exact bottom concentricity: 40pt capsule CTA (R=20) + 12pt bottom inset == 32pt outer radius.
                RoundedRectangle(cornerRadius: CodaConcentric.outerForCircle(diameter: 40, inset: 12), style: .continuous)
                    .fill(CodaTheme.subtleFill(scheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: CodaConcentric.outerForCircle(diameter: 40, inset: 12), style: .continuous)
                            .strokeBorder(CodaTheme.divider(scheme), lineWidth: 0.6)
                    )
            )
            .codaConcentricContainer(radius: CodaConcentric.outerForCircle(diameter: 40, inset: 12))

            // 2×2 Supported Music Ecosystem Guide (fills lower half purposefully on fresh installs)
            VStack(alignment: .leading, spacing: 12) {
                CodaSectionHeader("支持的音乐生态", subtitle: "自由组合曲库与无损音源")
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 10),
                        GridItem(.flexible(), spacing: 10),
                    ],
                    spacing: 10
                ) {
                    codaGuideTile(
                        symbol: "puzzlepiece.extension.fill",
                        tint: CodaTheme.accent,
                        title: "音乐目录插件",
                        detail: "支持榜单、日推、歌单与账号同步"
                    ) { Router.push(.plugins) }
                    codaGuideTile(
                        symbol: "waveform",
                        tint: CodaTheme.rgb(0x00A8E8),
                        title: "洛雪无损音源",
                        detail: "导入 .js 脚本解锁 FLAC / Hi-Res"
                    ) { Router.push(.musicSettings) }
                    codaGuideTile(
                        symbol: "music.quarternote.3",
                        tint: CodaTheme.heart,
                        title: "MusicFree 插件",
                        detail: "兼容主流社区单文件插件链接"
                    ) { showImportMF = true }
                    codaGuideTile(
                        symbol: "externaldrive.connected.to.line.below",
                        tint: CodaTheme.rgb(0x6D6EFF),
                        title: "个人 NAS 曲库",
                        detail: "直连 Navidrome / Emby / 飞牛音乐"
                    ) { showAddNASSheet = true }
                }
            }

            if !store.nasTracks.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    CodaSectionHeader("个人 NAS 曲库（\(store.nasTracks.count)）", showChevron: true, onTapTitle: {
                        subTab = .library
                        librarySegment = 2
                    })
                    LazyVStack(spacing: 0) {
                        ForEach(Array(store.nasTracks.prefix(6).enumerated()), id: \.element.id) { idx, t in
                            MusicTrackRow(rank: idx + 1, track: t, list: store.nasTracks)
                        }
                    }
                }
            }
        }
    }

    private func codaGuideTile(
        symbol: String,
        tint: Color,
        title: String,
        detail: String,
        action: @escaping () -> Void
    ) -> some View {
        let inset: CGFloat = 12
        let iconRadius: CGFloat = 12
        let outerRadius = CodaConcentric.outer(inner: iconRadius, inset: inset) // 24pt == 12 + 12
        return Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    Color.clear
                        .frame(width: 36, height: 36)
                        .background(tint.opacity(0.15))
                        .codaConcentricClip(fallback: iconRadius)
                    Image(systemName: symbol)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(tint)
                }
                Text(title)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(CodaTheme.fg(scheme))
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(CodaTheme.secondary(scheme))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(inset)
            .background(
                RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                    .fill(CodaTheme.subtleFill(scheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                            .strokeBorder(CodaTheme.divider(scheme), lineWidth: 0.6)
                    )
            )
            .codaConcentricContainer(radius: outerRadius)
        }
        .buttonStyle(PressScale(scale: 0.97))
    }

    // MARK: - Actions (Personal FM & Mood Scenes)

    func triggerPersonalFM() {
        Task {
            if !fmTracks.isEmpty {
                let list = fmTracks
                player.playMode = .loopAll
                player.play(track: list[0], in: list, openFull: false)
                showToast("\(fmSourceLabel) 已开启（共 \(list.count) 首）")
                let fresh = await MusicProviderHub.shared.fetchPersonalFM(cookies: store.cookieMap, enabledSources: store.enabledOnlineSources)
                if !fresh.tracks.isEmpty {
                    fmTracks = fresh.tracks
                    fmIsPersonalized = fresh.isPersonalized
                    fmSourceLabel = fresh.sourceLabel
                }
            } else {
                loadingFM = true
                let res = await MusicProviderHub.shared.fetchPersonalFM(cookies: store.cookieMap, enabledSources: store.enabledOnlineSources)
                loadingFM = false
                let pool = res.tracks.isEmpty ? charts.flatMap(\.tracks).shuffled() : res.tracks
                if let first = pool.first {
                    fmTracks = pool
                    fmIsPersonalized = res.isPersonalized
                    fmSourceLabel = res.sourceLabel
                    player.play(track: first, in: pool, openFull: false)
                    showToast("\(res.sourceLabel) 已开启（共 \(pool.count) 首）")
                }
            }
        }
    }

    func triggerMoodScene(_ mood: CodaMoodTileSpec) {
        activeMoodID = mood.id
        if mood.keyword.isEmpty {
            triggerPersonalFM()
            return
        }
        Task {
            showToast("正在调频「\(mood.title)」场景电台…")
            let hits = await MusicProviderHub.shared.search(
                query: mood.keyword,
                enabledSources: store.enabledOnlineSources,
                nasConfigs: store.nasConfigs
            )
            let pool = hits.isEmpty ? (dailyTracks + visibleCharts.flatMap(\.tracks)).shuffled() : hits
            if let first = pool.first {
                player.play(track: first, in: pool, openFull: false)
                showToast("已切换到「\(mood.title)」模式（\(pool.count) 首）")
            }
        }
    }
}
