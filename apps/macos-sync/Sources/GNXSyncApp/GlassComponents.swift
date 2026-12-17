import AppKit
import GNXSyncCore
import SwiftUI

public struct VisualEffectBlur: NSViewRepresentable {
    public var material: NSVisualEffectView.Material
    public var blendingMode: NSVisualEffectView.BlendingMode
    public var isDark: Bool

    public init(
        material: NSVisualEffectView.Material = .popover,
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

/// 在「清透」模式下把宿主 NSWindow 设为半透明背景，使桌面壁纸与下层窗口真实透射进来
public struct WindowGlassConfigurator: NSViewRepresentable {
    public let isClear: Bool
    public let isDark: Bool

    public func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            apply(to: view.window)
        }
        return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            apply(to: nsView.window)
        }
    }

    private func apply(to window: NSWindow?) {
        guard let window else { return }
        window.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        if isClear {
            window.isOpaque = false
            window.backgroundColor = .clear
        } else {
            window.isOpaque = true
            window.backgroundColor = .windowBackgroundColor
        }
    }
}

public struct GNXBackdrop: View {
    public let palette: GNXPalette
    public let theme: ThemeConfig

    public var body: some View {
        let isClear = theme.glassStyle == .clear
        let bgAlpha = isClear ? (palette.isDark ? 0.46 : 0.36) : 1.0
        let glowBoost = isClear ? 1.85 : 1.0

        ZStack {
            if isClear {
                VisualEffectBlur(
                    material: .hudWindow,
                    blendingMode: .behindWindow,
                    isDark: palette.isDark
                )
            }
            LinearGradient(
                colors: [Color(gnxHex: palette.bgTopHex), Color(gnxHex: palette.bgBottomHex)],
                startPoint: .top,
                endPoint: .bottom
            )
            .opacity(bgAlpha)

            // 清透模式下适当增强背板光斑对比度，让液态玻璃卡片滚动经过时呈现明显折射与通透感
            Circle()
                .fill(Color(gnxHex: palette.glowAHex))
                .opacity(glowBoost)
                .frame(width: 440, height: 440)
                .blur(radius: isClear ? 56 : 72)
                .offset(x: -170, y: -150)

            Circle()
                .fill(Color(gnxHex: palette.glowBHex))
                .opacity(glowBoost)
                .frame(width: 380, height: 380)
                .blur(radius: isClear ? 54 : 68)
                .offset(x: 230, y: 170)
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
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let cardCore = VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(paddingAmount)
        .frame(maxWidth: .infinity, alignment: .leading)

        styledCard(cardCore, shape: shape)
            .offset(y: (interactive && hovered && !theme.reduceMotion) ? -1.5 : 0)
            .animation(theme.reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
            .onHover { isHovering in
                if interactive {
                    hovered = isHovering
                }
            }
    }

    @ViewBuilder
    private func styledCard<V: View>(_ core: V, shape: RoundedRectangle) -> some View {
        let isClear = theme.glassStyle == .clear
        let op = Double(theme.glassOpacity) / 100.0
        let blurRatio = Double(theme.glassBlur - 4) / 32.0

        if isClear {
            // 清透模式：优先启用 macOS 26 原生 Liquid Glass 折射与边缘高光；低版 macOS 回退超高透 behindWindow 玻璃
            let clearTintAlpha = max(0.02, min(0.24, op * 0.36 + blurRatio * 0.06))
            let clearTint = Color(gnxHex: palette.glassTintRgb).opacity(clearTintAlpha)
            if #available(macOS 26.0, *) {
                core
                    .background(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(palette.isDark ? 0.06 : 0.22),
                                Color.clear
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: shape
                    )
                    .glassEffect(Glass.clear.tint(clearTint).interactive(interactive), in: shape)
                    .shadow(
                        color: Color.black.opacity(interactive && hovered ? (palette.isDark ? 0.30 : 0.10) : (palette.isDark ? 0.18 : 0.04)),
                        radius: interactive && hovered ? 16 : 9,
                        x: 0,
                        y: interactive && hovered ? 6 : 3
                    )
            } else {
                core
                    .background(
                        ZStack {
                            VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow, isDark: palette.isDark)
                            clearTint
                            LinearGradient(
                                colors: [Color.white.opacity(palette.isDark ? 0.10 : 0.32), Color.clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        }
                    )
                    .clipShape(shape)
                    .overlay(
                        shape.stroke(Color.white.opacity(palette.isDark ? 0.24 : 0.78), lineWidth: 1.0)
                    )
            }
        } else {
            // 磨砂模式：厚实均匀亚克力哑光扩散（明显比清透更不透、雾面更重）
            let frostedFillAlpha = min(0.90, 0.42 + op * 0.78)
            let frostedMaterial: NSVisualEffectView.Material = theme.glassBlur >= 20 ? .popover : .menu
            core
                .background(
                    ZStack {
                        VisualEffectBlur(material: frostedMaterial, blendingMode: .withinWindow, isDark: palette.isDark)
                        Color(gnxHex: palette.glassTintRgb).opacity(frostedFillAlpha)
                    }
                )
                .clipShape(shape)
                .overlay(
                    shape.stroke(Color(gnxHex: palette.glassBorderHex), lineWidth: 0.75)
                )
                .shadow(
                    color: Color.black.opacity(interactive && hovered ? (palette.isDark ? 0.38 : 0.12) : (palette.isDark ? 0.24 : 0.06)),
                    radius: interactive && hovered ? 16 : 10,
                    x: 0,
                    y: interactive && hovered ? 6 : 3
                )
        }
    }
}

public struct GNXSidebarContainer<Content: View>: View {
    public let palette: GNXPalette
    public let theme: ThemeConfig
    @ViewBuilder public let content: () -> Content

    public var body: some View {
        let isClear = theme.glassStyle == .clear
        if isClear {
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            if #available(macOS 26.0, *) {
                content()
                    .frame(width: 192)
                    .glassEffect(
                        Glass.clear.tint(Color(gnxHex: palette.sidebarSolidHex).opacity(palette.isDark ? 0.32 : 0.28)),
                        in: shape
                    )
                    .padding(.leading, 10)
                    .padding(.vertical, 10)
            } else {
                content()
                    .frame(width: 192)
                    .background(
                        ZStack {
                            VisualEffectBlur(material: .sidebar, blendingMode: .behindWindow, isDark: palette.isDark)
                            Color(gnxHex: palette.sidebarSolidHex).opacity(0.32)
                        }
                    )
                    .clipShape(shape)
                    .overlay(shape.stroke(Color.white.opacity(palette.isDark ? 0.18 : 0.65), lineWidth: 0.8))
                    .padding(.leading, 10)
                    .padding(.vertical, 10)
            }
        } else {
            content()
                .frame(width: 192)
                .background(Color(gnxHex: palette.sidebarSolidHex).opacity(0.94))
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
