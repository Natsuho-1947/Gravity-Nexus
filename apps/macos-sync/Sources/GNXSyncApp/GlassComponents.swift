import AppKit
import GNXSyncCore
import SwiftUI

/// 背景装饰型毛玻璃视图：不拦截任何鼠标点击/悬停事件，避免挡住上层 SwiftUI 控件
private final class NonInteractiveVisualEffectView: NSVisualEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

/// 窗口配置宿主视图：不拦截任何点击事件
private final class NonInteractiveHostView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

public struct VisualEffectBlur: NSViewRepresentable {
    public var material: NSVisualEffectView.Material
    public var blendingMode: NSVisualEffectView.BlendingMode
    public var isDark: Bool

    public final class Coordinator {
        var lastMaterial: NSVisualEffectView.Material?
        var lastBlendingMode: NSVisualEffectView.BlendingMode?
        var lastIsDark: Bool?
    }

    public init(
        material: NSVisualEffectView.Material = .popover,
        blendingMode: NSVisualEffectView.BlendingMode = .withinWindow,
        isDark: Bool
    ) {
        self.material = material
        self.blendingMode = blendingMode
        self.isDark = isDark
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NonInteractiveVisualEffectView()
        view.state = .active
        apply(to: view, coordinator: context.coordinator)
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        apply(to: nsView, coordinator: context.coordinator)
    }

    private func apply(to nsView: NSVisualEffectView, coordinator: Coordinator) {
        if coordinator.lastMaterial != material {
            nsView.material = material
            coordinator.lastMaterial = material
        }
        if coordinator.lastBlendingMode != blendingMode {
            nsView.blendingMode = blendingMode
            coordinator.lastBlendingMode = blendingMode
        }
        if coordinator.lastIsDark != isDark {
            nsView.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            coordinator.lastIsDark = isDark
        }
    }
}

/// 在「清透」模式下把宿主 NSWindow 设为半透明背景，使桌面壁纸与下层窗口真实透射进来
public struct WindowGlassConfigurator: NSViewRepresentable {
    public let isClear: Bool
    public let isDark: Bool

    public final class Coordinator {
        var lastWindowId: ObjectIdentifier?
        var lastIsClear: Bool?
        var lastIsDark: Bool?
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func makeNSView(context: Context) -> NSView {
        let view = NonInteractiveHostView(frame: .zero)
        let coordinator = context.coordinator
        Task { @MainActor [weak view, weak coordinator] in
            guard let view, let coordinator else { return }
            apply(to: view.window, coordinator: coordinator)
        }
        return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        if let window = nsView.window {
            apply(to: window, coordinator: context.coordinator)
        } else {
            let coordinator = context.coordinator
            Task { @MainActor [weak nsView, weak coordinator] in
                guard let nsView, let coordinator else { return }
                apply(to: nsView.window, coordinator: coordinator)
            }
        }
    }

    @MainActor
    private func apply(to window: NSWindow?, coordinator: Coordinator) {
        guard let window else { return }
        let windowId = ObjectIdentifier(window)
        guard coordinator.lastWindowId != windowId
            || coordinator.lastIsClear != isClear
            || coordinator.lastIsDark != isDark else {
            return
        }

        if coordinator.lastWindowId != windowId {
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = false
        }
        if coordinator.lastWindowId != windowId || coordinator.lastIsDark != isDark {
            window.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        }
        if coordinator.lastWindowId != windowId || coordinator.lastIsClear != isClear {
            if isClear {
                window.isOpaque = false
                window.backgroundColor = .clear
            } else {
                window.isOpaque = true
                window.backgroundColor = .windowBackgroundColor
            }
        }

        coordinator.lastWindowId = windowId
        coordinator.lastIsClear = isClear
        coordinator.lastIsDark = isDark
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

/// 固定热区的可点击样式：保证整块区域（含透明/Spacer 部分）首击必中，悬停不位移热区
public struct GNXCardButtonStyle: ButtonStyle {
    public let radius: CGFloat
    public let reduceMotion: Bool
    public var hoverTint: Color

    public init(
        radius: CGFloat = 10,
        reduceMotion: Bool = false,
        hoverTint: Color = Color.primary.opacity(0.05)
    ) {
        self.radius = radius
        self.reduceMotion = reduceMotion
        self.hoverTint = hoverTint
    }

    public func makeBody(configuration: Configuration) -> some View {
        BodyView(
            configuration: configuration,
            radius: radius,
            reduceMotion: reduceMotion,
            hoverTint: hoverTint
        )
    }

    private struct BodyView: View {
        let configuration: Configuration
        let radius: CGFloat
        let reduceMotion: Bool
        let hoverTint: Color
        @State private var hovered = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            configuration.label
                .background(
                    shape
                        .fill(hovered && !configuration.isPressed ? hoverTint : Color.clear)
                        .allowsHitTesting(false)
                )
                .contentShape(shape)
                .scaleEffect((configuration.isPressed && !reduceMotion) ? 0.985 : 1.0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: configuration.isPressed)
                .onHover { hovered = $0 }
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
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content()
            .clipShape(shape)
            .contentShape(shape)
            .shadow(color: Color.black.opacity(hovered ? 0.08 : 0), radius: hovered ? 6 : 0, x: 0, y: 2)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
            .onHover { hovered = $0 }
    }
}
