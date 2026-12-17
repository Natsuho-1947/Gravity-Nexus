import AppKit
import GNXSyncCore
import SwiftUI

public struct VisualEffectBlur: NSViewRepresentable {
    public var material: NSVisualEffectView.Material
    public var blendingMode: NSVisualEffectView.BlendingMode
    public var isDark: Bool

    public init(
        material: NSVisualEffectView.Material = .hudWindow,
        blendingMode: NSVisualEffectView.BlendingMode = .withinWindow,
        isDark: Bool
    ) {
        self.material = material
        self.blendingMode = blendingMode
        self.isDark = isDark
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
    }
}

public struct GNXBackdrop: View {
    public let palette: GNXPalette

    public var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(gnxHex: palette.bgTopHex), Color(gnxHex: palette.bgBottomHex)],
                startPoint: .top,
                endPoint: .bottom
            )
            Circle()
                .fill(Color(gnxHex: palette.glowAHex))
                .frame(width: 420, height: 420)
                .blur(radius: 72)
                .offset(x: -180, y: -160)
            Circle()
                .fill(Color(gnxHex: palette.glowBHex))
                .frame(width: 360, height: 360)
                .blur(radius: 68)
                .offset(x: 240, y: 180)
        }
        .ignoresSafeArea()
    }
}

public struct GNXGlassCard<Content: View>: View {
    public let palette: GNXPalette
    public let theme: ThemeConfig
    public var paddingAmount: CGFloat
    public var interactive: Bool
    @ViewBuilder public let content: () -> Content

    @State private var hovered = false

    public init(
        palette: GNXPalette,
        theme: ThemeConfig,
        paddingAmount: CGFloat = 16,
        interactive: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.palette = palette
        self.theme = theme
        self.paddingAmount = paddingAmount
        self.interactive = interactive
        self.content = content
    }

    public var body: some View {
        let isClear = theme.glassStyle == .clear
        let fillAlpha = Double(theme.glassOpacity) / 100.0 * (isClear ? (palette.isDark ? 0.36 : 0.45) : (palette.isDark ? 0.85 : 1.0))

        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(paddingAmount)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                VisualEffectBlur(
                    material: isClear ? .underWindowBackground : .hudWindow,
                    blendingMode: .withinWindow,
                    isDark: palette.isDark
                )
                Color(gnxHex: palette.glassTintRgb).opacity(fillAlpha)
                if isClear {
                    LinearGradient(
                        colors: [
                            Color.white.opacity(palette.isDark ? 0.08 : 0.42),
                            Color.clear
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(
                    isClear
                        ? Color.white.opacity(palette.isDark ? 0.18 : 0.72)
                        : Color(gnxHex: palette.glassBorderHex),
                    lineWidth: isClear ? 0.9 : 0.7
                )
        )
        .shadow(
            color: Color.black.opacity(interactive && hovered ? (palette.isDark ? 0.38 : 0.12) : (palette.isDark ? 0.25 : 0.06)),
            radius: interactive && hovered ? 16 : 10,
            x: 0,
            y: interactive && hovered ? 6 : 3
        )
        .offset(y: (interactive && hovered && !theme.reduceMotion) ? -1.5 : 0)
        .animation(theme.reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
        .onHover { isHovering in
            if interactive {
                hovered = isHovering
            }
        }
    }
}

public struct MacFloatRow<Content: View>: View {
    public let radius: CGFloat
    public let reduceMotion: Bool
    @ViewBuilder public let content: () -> Content
    @State private var hovered = false

    public init(radius: CGFloat = 10, reduceMotion: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.radius = radius
        self.reduceMotion = reduceMotion
        self.content = content
    }

    public var body: some View {
        content()
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .offset(y: (hovered && !reduceMotion) ? -1 : 0)
            .shadow(color: Color.black.opacity(hovered ? 0.09 : 0), radius: hovered ? 6 : 0, x: 0, y: 2)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
            .onHover { hovered = $0 }
    }
}
