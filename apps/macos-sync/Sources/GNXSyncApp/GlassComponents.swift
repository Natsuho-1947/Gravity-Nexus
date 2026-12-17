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

private struct WallpaperFileLayer: View {
    let uriOrPath: String
    let blurRadius: CGFloat
    @State private var loadedImage: NSImage?

    private var filePath: String {
        if uriOrPath.hasPrefix("file://"), let url = URL(string: uriOrPath) {
            return url.path
        }
        return uriOrPath
    }

    var body: some View {
        GeometryReader { geo in
            if let loadedImage {
                Image(nsImage: loadedImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .blur(radius: blurRadius)
            }
        }
        .task(id: filePath) {
            loadedImage = NSImage(contentsOfFile: filePath)
        }
    }
}

public struct GNXBackdrop: View {
    public let palette: GNXPalette
    public let theme: ThemeConfig

    public var body: some View {
        let isClear = theme.glassStyle == .clear
        let darkSurface = GNXTheme.resolvedSurfaceIsDark(palette: palette, theme: theme)
        let bgAlpha = isClear ? (darkSurface ? 0.46 : 0.36) : 1.0
        let glowBoost = isClear ? 1.85 : 1.0
        let scrimAlpha = Double(theme.wallpaperScrim) / 100.0
        let blurRadius = CGFloat(theme.wallpaperBlur)

        ZStack {
            if isClear {
                VisualEffectBlur(
                    material: .hudWindow,
                    blendingMode: .behindWindow,
                    isDark: darkSurface
                )
            }

            if let preset = GNXTheme.wallpaperPreset(id: theme.wallpaperUri) {
                LinearGradient(
                    colors: [
                        Color(gnxHex: preset.bgTopHex),
                        Color(gnxHex: preset.bgMidHex),
                        Color(gnxHex: preset.bgBottomHex)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .opacity(isClear ? 0.88 : 1.0)

                Circle()
                    .fill(Color(gnxHex: preset.glowAHex))
                    .opacity(glowBoost)
                    .frame(width: 440, height: 440)
                    .blur(radius: max(blurRadius, isClear ? 56 : 72))
                    .offset(x: -170, y: -150)

                Circle()
                    .fill(Color(gnxHex: preset.glowBHex))
                    .opacity(glowBoost)
                    .frame(width: 380, height: 380)
                    .blur(radius: max(blurRadius, isClear ? 54 : 68))
                    .offset(x: 230, y: 170)

                (preset.isDark ? Color.black : Color.white)
                    .opacity(scrimAlpha * 0.45)
            } else if !theme.wallpaperUri.isEmpty {
                WallpaperFileLayer(uriOrPath: theme.wallpaperUri, blurRadius: blurRadius)
                    .opacity(isClear ? 0.88 : 1.0)

                Color.black
                    .opacity(scrimAlpha)
            } else {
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
        let darkSurface = GNXTheme.resolvedSurfaceIsDark(palette: palette, theme: theme)
        let tintRgb = (darkSurface == palette.isDark)
            ? palette.glassTintRgb
            : (darkSurface ? "1B1D24" : "FFFFFF")
        let op = Double(theme.glassOpacity) / 100.0
        let blurRatio = Double(theme.glassBlur - 4) / 32.0

        if isClear {
            // 清透模式：优先启用 macOS 26 原生 Liquid Glass；低版采用纯 SwiftUI 材质，避免 AppKit 视图穿透 ScrollView 裁剪区
            let clearTintAlpha = max(0.02, min(0.24, op * 0.36 + blurRatio * 0.06))
            let clearTint = Color(gnxHex: tintRgb).opacity(clearTintAlpha)
            if #available(macOS 26.0, *) {
                core
                    .background(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(darkSurface ? 0.06 : 0.22),
                                Color.clear
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: shape
                    )
                    .glassEffect(Glass.clear.tint(clearTint).interactive(interactive), in: shape)
                    .shadow(
                        color: Color.black.opacity(interactive && hovered ? (darkSurface ? 0.30 : 0.10) : (darkSurface ? 0.18 : 0.04)),
                        radius: interactive && hovered ? 16 : 9,
                        x: 0,
                        y: interactive && hovered ? 6 : 3
                    )
            } else {
                core
                    .background(
                        ZStack {
                            Rectangle().fill(.ultraThinMaterial)
                            clearTint
                            LinearGradient(
                                colors: [Color.white.opacity(darkSurface ? 0.10 : 0.32), Color.clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        }
                    )
                    .clipShape(shape)
                    .overlay(
                        shape.stroke(Color.white.opacity(darkSurface ? 0.24 : 0.78), lineWidth: 1.0)
                    )
                    .shadow(
                        color: Color.black.opacity(interactive && hovered ? (darkSurface ? 0.30 : 0.10) : (darkSurface ? 0.18 : 0.04)),
                        radius: interactive && hovered ? 16 : 9,
                        x: 0,
                        y: interactive && hovered ? 6 : 3
                    )
            }
        } else {
            // 磨砂模式：纯 SwiftUI regularMaterial 亚克力扩散，完整服从 ScrollView .clipped() 不遮挡标题
            let frostedFillAlpha = min(0.88, 0.36 + op * 0.72)
            core
                .background(
                    ZStack {
                        Rectangle().fill(.regularMaterial)
                        Color(gnxHex: tintRgb).opacity(frostedFillAlpha)
                    }
                )
                .clipShape(shape)
                .overlay(
                    shape.stroke(
                        darkSurface ? Color.white.opacity(0.16) : Color(gnxHex: palette.glassBorderHex),
                        lineWidth: 0.75
                    )
                )
                .shadow(
                    color: Color.black.opacity(interactive && hovered ? (darkSurface ? 0.38 : 0.12) : (darkSurface ? 0.24 : 0.06)),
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
        let darkSurface = GNXTheme.resolvedSurfaceIsDark(palette: palette, theme: theme)
        let sidebarFill = Color(gnxHex: darkSurface == palette.isDark
            ? palette.sidebarSolidHex
            : (darkSurface ? "#14161D" : "#F4F4F6"))

        if isClear {
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            if #available(macOS 26.0, *) {
                content()
                    .frame(width: 192)
                    .glassEffect(
                        Glass.clear.tint(sidebarFill.opacity(darkSurface ? 0.32 : 0.28)),
                        in: shape
                    )
                    .padding(.leading, 10)
                    .padding(.vertical, 10)
            } else {
                content()
                    .frame(width: 192)
                    .background(
                        ZStack {
                            Rectangle().fill(.ultraThinMaterial)
                            sidebarFill.opacity(0.32)
                        }
                    )
                    .clipShape(shape)
                    .overlay(shape.stroke(Color.white.opacity(darkSurface ? 0.18 : 0.65), lineWidth: 0.8))
                    .padding(.leading, 10)
                    .padding(.vertical, 10)
            }
        } else {
            content()
                .frame(width: 192)
                .background(sidebarFill.opacity(theme.wallpaperUri.isEmpty ? 0.94 : 0.82))
        }
    }
}

/// 固定热区的可点击样式：保证整块区域（含透明/Spacer 部分）首击必中，悬停仅做位移与阴影，不插值背景色
public struct GNXCardButtonStyle: ButtonStyle {
    public let radius: CGFloat
    public let reduceMotion: Bool
    public var hoverTint: Color
    public var lift: CGFloat

    public init(
        radius: CGFloat = 10,
        reduceMotion: Bool = false,
        hoverTint: Color = Color.primary.opacity(0.05),
        lift: CGFloat = -1.0
    ) {
        self.radius = radius
        self.reduceMotion = reduceMotion
        self.hoverTint = hoverTint
        self.lift = lift
    }

    public func makeBody(configuration: Configuration) -> some View {
        BodyView(
            configuration: configuration,
            radius: radius,
            reduceMotion: reduceMotion,
            hoverTint: hoverTint,
            lift: lift
        )
    }

    private struct BodyView: View {
        let configuration: Configuration
        let radius: CGFloat
        let reduceMotion: Bool
        let hoverTint: Color
        let lift: CGFloat
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovered = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            let activeHover = isEnabled && hovered && !configuration.isPressed
            configuration.label
                .background(
                    shape
                        .fill(activeHover ? hoverTint : Color.clear)
                        .allowsHitTesting(false)
                        .transaction { $0.animation = nil }
                )
                .contentShape(shape)
                .opacity(isEnabled ? 1.0 : 0.45)
                .offset(y: (!reduceMotion && isEnabled) ? (configuration.isPressed ? 0.5 : (hovered ? lift : 0)) : 0)
                .shadow(
                    color: Color.black.opacity(activeHover && !reduceMotion ? 0.12 : 0),
                    radius: 7,
                    x: 0,
                    y: 2
                )
                .scaleEffect((configuration.isPressed && isEnabled && !reduceMotion) ? 0.98 : 1.0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: configuration.isPressed)
                .onHover { hovered = $0 }
        }
    }
}

public struct GNXQuickPillButtonStyle: ButtonStyle {
    public let fillColor: Color
    public let foregroundColor: Color
    public let borderColor: Color
    public let horizontalPadding: CGFloat
    public let verticalPadding: CGFloat
    public let radius: CGFloat
    public let font: Font?
    public let reduceMotion: Bool

    public init(
        fillColor: Color = Color.primary.opacity(0.08),
        foregroundColor: Color = .primary,
        borderColor: Color = .clear,
        horizontalPadding: CGFloat = 9,
        verticalPadding: CGFloat = 4,
        radius: CGFloat = 7,
        font: Font? = nil,
        reduceMotion: Bool = false
    ) {
        self.fillColor = fillColor
        self.foregroundColor = foregroundColor
        self.borderColor = borderColor
        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
        self.radius = radius
        self.font = font
        self.reduceMotion = reduceMotion
    }

    public static func primary(
        accent: Color,
        onAccent: Color = .white,
        reduceMotion: Bool = false,
        compact: Bool = false
    ) -> GNXQuickPillButtonStyle {
        GNXQuickPillButtonStyle(
            fillColor: accent,
            foregroundColor: onAccent,
            borderColor: Color.white.opacity(0.18),
            horizontalPadding: compact ? 9 : 12,
            verticalPadding: compact ? 4 : 5.5,
            radius: compact ? 7 : 8,
            font: .system(size: compact ? 11.5 : 12.5, weight: .medium),
            reduceMotion: reduceMotion
        )
    }

    public static func secondary(
        palette: GNXPalette,
        reduceMotion: Bool = false,
        compact: Bool = false,
        tint: Color? = nil
    ) -> GNXQuickPillButtonStyle {
        let darkSurface = palette.isDark
        let fill = tint?.opacity(darkSurface ? 0.18 : 0.11)
            ?? Color.primary.opacity(darkSurface ? 0.12 : 0.065)
        let border = tint?.opacity(0.35) ?? Color(gnxHex: palette.glassBorderHex)
        return GNXQuickPillButtonStyle(
            fillColor: fill,
            foregroundColor: tint ?? .primary,
            borderColor: border,
            horizontalPadding: compact ? 9 : 11,
            verticalPadding: compact ? 4 : 5.5,
            radius: compact ? 7 : 8,
            font: .system(size: compact ? 11.5 : 12.5, weight: .medium),
            reduceMotion: reduceMotion
        )
    }

    public static func icon(
        palette: GNXPalette,
        active: Bool = false,
        accent: Color = .accentColor,
        reduceMotion: Bool = false
    ) -> GNXQuickPillButtonStyle {
        GNXQuickPillButtonStyle(
            fillColor: active
                ? Color(gnxHex: palette.navActiveBgHex)
                : Color.primary.opacity(palette.isDark ? 0.11 : 0.06),
            foregroundColor: active ? accent : .secondary,
            borderColor: active
                ? accent.opacity(0.4)
                : Color(gnxHex: palette.glassBorderHex),
            horizontalPadding: 6,
            verticalPadding: 5,
            radius: 7,
            font: nil,
            reduceMotion: reduceMotion
        )
    }

    public func makeBody(configuration: Configuration) -> some View {
        QuickBody(
            configuration: configuration,
            fillColor: fillColor,
            foregroundColor: foregroundColor,
            borderColor: borderColor,
            horizontalPadding: horizontalPadding,
            verticalPadding: verticalPadding,
            radius: radius,
            font: font,
            reduceMotion: reduceMotion
        )
    }

    private struct QuickBody: View {
        let configuration: Configuration
        let fillColor: Color
        let foregroundColor: Color
        let borderColor: Color
        let horizontalPadding: CGFloat
        let verticalPadding: CGFloat
        let radius: CGFloat
        let font: Font?
        let reduceMotion: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovered = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            let activeHover = isEnabled && hovered && !configuration.isPressed
            Group {
                if let font {
                    configuration.label.font(font)
                } else {
                    configuration.label
                }
            }
                .foregroundColor(foregroundColor)
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, verticalPadding)
                .background(fillColor, in: shape)
                .overlay(shape.strokeBorder(borderColor, lineWidth: 0.75))
                .contentShape(shape)
                .opacity(isEnabled ? 1.0 : 0.45)
                .offset(y: (!reduceMotion && isEnabled) ? (configuration.isPressed ? 0.5 : (hovered ? -1 : 0)) : 0)
                .shadow(
                    color: Color.black.opacity(activeHover && !reduceMotion ? 0.14 : 0),
                    radius: 6,
                    x: 0,
                    y: 2
                )
                .scaleEffect((configuration.isPressed && isEnabled && !reduceMotion) ? 0.97 : 1.0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: configuration.isPressed)
                .onHover { hovered = $0 }
        }
    }
}

public struct MacFloatRow<Content: View>: View {
    public let radius: CGFloat
    public let reduceMotion: Bool
    public let lift: CGFloat
    @ViewBuilder public let content: () -> Content
    @State private var hovered = false

    public init(
        radius: CGFloat = 10,
        reduceMotion: Bool = false,
        lift: CGFloat = -1.0,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.radius = radius
        self.reduceMotion = reduceMotion
        self.lift = lift
        self.content = content
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content()
            .clipShape(shape)
            .contentShape(shape)
            .offset(y: (hovered && !reduceMotion) ? lift : 0)
            .shadow(color: Color.black.opacity(hovered && !reduceMotion ? 0.12 : 0), radius: hovered ? 8 : 0, x: 0, y: 2)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
            .onHover { hovered = $0 }
    }
}

public struct GNXSegmentedOption<Value: Hashable>: Identifiable {
    public let value: Value
    public let label: String
    public var id: Value { value }

    public init(_ value: Value, _ label: String) {
        self.value = value
        self.label = label
    }
}

/// 分段选择器：每个选项独立悬停浮起与高亮，明确提示鼠标当前将点击哪一项
public struct GNXSegmentedPicker<Value: Hashable>: View {
    public let title: String?
    @Binding public var selection: Value
    public let options: [GNXSegmentedOption<Value>]
    public let palette: GNXPalette
    public let accent: Color
    public let reduceMotion: Bool
    @Environment(\.isEnabled) private var isEnabled

    public init(
        _ title: String? = nil,
        selection: Binding<Value>,
        options: [GNXSegmentedOption<Value>],
        palette: GNXPalette,
        accent: Color,
        reduceMotion: Bool = false
    ) {
        self.title = title
        self._selection = selection
        self.options = options
        self.palette = palette
        self.accent = accent
        self.reduceMotion = reduceMotion
    }

    public var body: some View {
        HStack(spacing: 12) {
            if let title, !title.isEmpty {
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundColor(.primary)
            }
            Spacer(minLength: 6)
            HStack(spacing: 4) {
                ForEach(options) { opt in
                    let selected = selection == opt.value
                    let pillShape = RoundedRectangle(cornerRadius: 7, style: .continuous)
                    Button {
                        selection = opt.value
                    } label: {
                        Text(opt.label)
                            .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                            .foregroundColor(selected ? Color(gnxHex: palette.onAccentHex) : .primary)
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(selected ? accent : Color.clear, in: pillShape)
                            .overlay(
                                pillShape.strokeBorder(
                                    selected ? Color.white.opacity(0.18) : Color.clear,
                                    lineWidth: 0.75
                                )
                            )
                            .contentShape(pillShape)
                    }
                    .buttonStyle(
                        GNXCardButtonStyle(
                            radius: 7,
                            reduceMotion: reduceMotion,
                            hoverTint: selected
                                ? .clear
                                : Color.primary.opacity(palette.isDark ? 0.11 : 0.07),
                            lift: -1.0
                        )
                    )
                }
            }
            .padding(3)
            .background(
                Color(gnxHex: palette.navActiveBgHex).opacity(0.6),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color(gnxHex: palette.glassBorderHex), lineWidth: 0.75)
            )
        }
        .opacity(isEnabled ? 1.0 : 0.45)
    }
}

/// 下拉选择器：玻璃药丸外观 + 悬停浮起与投影提示
public struct GNXMenuPicker<Value: Hashable>: View {
    public let title: String?
    @Binding public var selection: Value
    public let options: [GNXSegmentedOption<Value>]
    public let palette: GNXPalette
    public let reduceMotion: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false

    public init(
        _ title: String? = nil,
        selection: Binding<Value>,
        options: [GNXSegmentedOption<Value>],
        palette: GNXPalette,
        reduceMotion: Bool = false
    ) {
        self.title = title
        self._selection = selection
        self.options = options
        self.palette = palette
        self.reduceMotion = reduceMotion
    }

    public var body: some View {
        let currentLabel = options.first(where: { $0.value == selection })?.label ?? ""
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)

        HStack(spacing: 8) {
            if let title, !title.isEmpty {
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundColor(.primary)
                Spacer(minLength: 8)
            }
            Menu {
                ForEach(options) { opt in
                    Button {
                        selection = opt.value
                    } label: {
                        if opt.value == selection {
                            Label(opt.label, systemImage: "checkmark")
                        } else {
                            Text(opt.label)
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(currentLabel)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(
                    Color.primary.opacity(
                        hovered && isEnabled
                            ? (palette.isDark ? 0.16 : 0.10)
                            : (palette.isDark ? 0.11 : 0.06)
                    ),
                    in: shape
                )
                .overlay(shape.strokeBorder(Color(gnxHex: palette.glassBorderHex), lineWidth: 0.75))
                .transaction { $0.animation = nil }
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .contentShape(shape)
            .offset(y: (hovered && isEnabled && !reduceMotion) ? -1.0 : 0)
            .shadow(
                color: Color.black.opacity(hovered && isEnabled && !reduceMotion ? 0.13 : 0),
                radius: 6,
                x: 0,
                y: 2
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
            .onHover { hovered = $0 }
        }
        .opacity(isEnabled ? 1.0 : 0.45)
    }
}

/// GNX 开关样式：鼠标悬停呈现离散底色框 + 轻浮投影，明确反馈可点击命中区域
public struct GNXSwitchToggleStyle: ToggleStyle {
    public let accent: Color
    public let palette: GNXPalette
    public let reduceMotion: Bool
    public let showsLabel: Bool

    public init(
        accent: Color,
        palette: GNXPalette,
        reduceMotion: Bool = false,
        showsLabel: Bool = true
    ) {
        self.accent = accent
        self.palette = palette
        self.reduceMotion = reduceMotion
        self.showsLabel = showsLabel
    }

    public func makeBody(configuration: Configuration) -> some View {
        SwitchRow(
            configuration: configuration,
            accent: accent,
            palette: palette,
            reduceMotion: reduceMotion,
            showsLabel: showsLabel
        )
    }

    private struct SwitchRow: View {
        let configuration: Configuration
        let accent: Color
        let palette: GNXPalette
        let reduceMotion: Bool
        let showsLabel: Bool
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            Button {
                configuration.isOn.toggle()
            } label: {
                HStack(spacing: showsLabel ? 7 : 0) {
                    ZStack {
                        Capsule(style: .continuous)
                            .fill(
                                configuration.isOn
                                    ? accent
                                    : Color.primary.opacity(palette.isDark ? 0.22 : 0.16)
                            )
                            .frame(width: 30, height: 17)
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(
                                        configuration.isOn
                                            ? Color.white.opacity(0.20)
                                            : Color(gnxHex: palette.glassBorderHex),
                                        lineWidth: 0.65
                                    )
                            )
                        Circle()
                            .fill(Color.white)
                            .shadow(color: Color.black.opacity(0.18), radius: 1.5, x: 0, y: 1)
                            .frame(width: 13, height: 13)
                            .offset(x: configuration.isOn ? 6.5 : -6.5)
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isOn)
                    }
                    if showsLabel {
                        configuration.label
                            .font(.system(size: 12))
                    }
                }
                .padding(.horizontal, showsLabel ? 6 : 2)
                .padding(.vertical, 3)
            }
            .buttonStyle(
                GNXCardButtonStyle(
                    radius: 8,
                    reduceMotion: reduceMotion,
                    hoverTint: Color.primary.opacity(palette.isDark ? 0.09 : 0.055),
                    lift: -1.0
                )
            )
            .disabled(!isEnabled)
        }
    }
}

/// 滑块等横向控件行：悬停时显示离散焦点底框，拖动时不改变 Y 轴位置
public struct GNXHoverRow<Content: View>: View {
    public let palette: GNXPalette
    public let radius: CGFloat
    @ViewBuilder public let content: () -> Content
    @State private var hovered = false

    public init(palette: GNXPalette, radius: CGFloat = 8, @ViewBuilder content: @escaping () -> Content) {
        self.palette = palette
        self.radius = radius
        self.content = content
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content()
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
                shape
                    .fill(hovered ? Color.primary.opacity(palette.isDark ? 0.08 : 0.045) : Color.clear)
                    .allowsHitTesting(false)
                    .transaction { $0.animation = nil }
            )
            .contentShape(shape)
            .onHover { hovered = $0 }
    }
}
