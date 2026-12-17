import Foundation
import SwiftUI

public enum GlassStyle: String, Codable, CaseIterable, Sendable {
    case frosted
    case clear

    public var displayName: String {
        switch self {
        case .frosted: return "磨砂"
        case .clear: return "清透"
        }
    }

    public var subtitle: String {
        switch self {
        case .frosted: return "均匀哑光扩散"
        case .clear: return "高通透水光边缘"
        }
    }
}

public struct GNXPalette: Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let subtitle: String
    public let isDark: Bool
    public let bgTopHex: String
    public let bgBottomHex: String
    public let glowAHex: String
    public let glowBHex: String
    public let sidebarSolidHex: String
    public let accentHex: String
    public let navActiveBgHex: String
    public let glassTintRgb: String
    public let glassBorderHex: String
    public let cardSurfaceHex: String

    public init(
        id: String,
        name: String,
        subtitle: String,
        isDark: Bool,
        bgTopHex: String,
        bgBottomHex: String,
        glowAHex: String,
        glowBHex: String,
        sidebarSolidHex: String,
        accentHex: String,
        navActiveBgHex: String,
        glassTintRgb: String,
        glassBorderHex: String,
        cardSurfaceHex: String
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.isDark = isDark
        self.bgTopHex = bgTopHex
        self.bgBottomHex = bgBottomHex
        self.glowAHex = glowAHex
        self.glowBHex = glowBHex
        self.sidebarSolidHex = sidebarSolidHex
        self.accentHex = accentHex
        self.navActiveBgHex = navActiveBgHex
        self.glassTintRgb = glassTintRgb
        self.glassBorderHex = glassBorderHex
        self.cardSurfaceHex = cardSurfaceHex
    }

    public var onAccentHex: String {
        id == "titanium_silver" ? "#111215" : "#FFFFFF"
    }
}

public struct ThemeConfig: Codable, Equatable, Sendable {
    public var themeId: String
    public var followSystem: Bool
    public var lastLightThemeId: String
    public var lastDarkThemeId: String
    public var glassStyle: GlassStyle
    public var glassBlur: Int
    public var glassOpacity: Int
    public var reduceMotion: Bool
    public var wallpaperUri: String
    public var wallpaperScrim: Int
    public var wallpaperBlur: Int
    public var wallpaperIsDark: Bool

    public init(
        themeId: String = "warm_gold",
        followSystem: Bool = true,
        lastLightThemeId: String = "warm_gold",
        lastDarkThemeId: String = "obsidian_violet",
        glassStyle: GlassStyle = .frosted,
        glassBlur: Int = 22,
        glassOpacity: Int = 24,
        reduceMotion: Bool = false,
        wallpaperUri: String = "",
        wallpaperScrim: Int = 22,
        wallpaperBlur: Int = 4,
        wallpaperIsDark: Bool = false
    ) {
        self.themeId = themeId
        self.followSystem = followSystem
        self.lastLightThemeId = lastLightThemeId
        self.lastDarkThemeId = lastDarkThemeId
        self.glassStyle = glassStyle
        self.glassBlur = max(4, min(36, glassBlur))
        self.glassOpacity = max(8, min(55, glassOpacity))
        self.reduceMotion = reduceMotion
        self.wallpaperUri = wallpaperUri
        self.wallpaperScrim = max(0, min(80, wallpaperScrim))
        self.wallpaperBlur = max(0, min(28, wallpaperBlur))
        self.wallpaperIsDark = wallpaperIsDark
    }

    enum CodingKeys: String, CodingKey {
        case themeId
        case followSystem
        case lastLightThemeId
        case lastDarkThemeId
        case glassStyle
        case glassBlur
        case glassOpacity
        case reduceMotion
        case wallpaperUri
        case wallpaperScrim
        case wallpaperBlur
        case wallpaperIsDark
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            themeId: try c.decodeIfPresent(String.self, forKey: .themeId) ?? "warm_gold",
            followSystem: try c.decodeIfPresent(Bool.self, forKey: .followSystem) ?? true,
            lastLightThemeId: try c.decodeIfPresent(String.self, forKey: .lastLightThemeId) ?? "warm_gold",
            lastDarkThemeId: try c.decodeIfPresent(String.self, forKey: .lastDarkThemeId) ?? "obsidian_violet",
            glassStyle: try c.decodeIfPresent(GlassStyle.self, forKey: .glassStyle) ?? .frosted,
            glassBlur: try c.decodeIfPresent(Int.self, forKey: .glassBlur) ?? 22,
            glassOpacity: try c.decodeIfPresent(Int.self, forKey: .glassOpacity) ?? 24,
            reduceMotion: try c.decodeIfPresent(Bool.self, forKey: .reduceMotion) ?? false,
            wallpaperUri: try c.decodeIfPresent(String.self, forKey: .wallpaperUri) ?? "",
            wallpaperScrim: try c.decodeIfPresent(Int.self, forKey: .wallpaperScrim) ?? 22,
            wallpaperBlur: try c.decodeIfPresent(Int.self, forKey: .wallpaperBlur) ?? 4,
            wallpaperIsDark: try c.decodeIfPresent(Bool.self, forKey: .wallpaperIsDark) ?? false
        )
    }
}

public struct WallpaperPreset: Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let subtitle: String
    public let isDark: Bool
    public let bgTopHex: String
    public let bgMidHex: String
    public let bgBottomHex: String
    public let glowAHex: String
    public let glowBHex: String

    public init(
        id: String,
        name: String,
        subtitle: String,
        isDark: Bool,
        bgTopHex: String,
        bgMidHex: String,
        bgBottomHex: String,
        glowAHex: String,
        glowBHex: String
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.isDark = isDark
        self.bgTopHex = bgTopHex
        self.bgMidHex = bgMidHex
        self.bgBottomHex = bgBottomHex
        self.glowAHex = glowAHex
        self.glowBHex = glowBHex
    }
}

public enum GNXTheme {
    /// 与 HarmonyOS 端 ThemeStore.THEME_PALETTES 1:1 对齐的 6 套克制科技风配色
    public static let palettes: [GNXPalette] = [
        GNXPalette(
            id: "warm_gold",
            name: "暖金 · 引枢",
            subtitle: "象牙纸感与克制琥珀金",
            isDark: false,
            bgTopHex: "#FDFDFE",
            bgBottomHex: "#F0F0F3",
            glowAHex: "#1FB8860B",
            glowBHex: "#14D4AF37",
            sidebarSolidHex: "#F4F4F6",
            accentHex: "#B8860B",
            navActiveBgHex: "#14B8860B",
            glassTintRgb: "FFFFFF",
            glassBorderHex: "#1E000000",
            cardSurfaceHex: "#D8FFFFFF"
        ),
        GNXPalette(
            id: "minimal_aluminum",
            name: "白灰 · 极简铝",
            subtitle: "阳极氧化银灰与石墨锚点",
            isDark: false,
            bgTopHex: "#FAFAFC",
            bgBottomHex: "#E8EAEF",
            glowAHex: "#16475569",
            glowBHex: "#1264748B",
            sidebarSolidHex: "#F1F2F5",
            accentHex: "#475569",
            navActiveBgHex: "#14475569",
            glassTintRgb: "FFFFFF",
            glassBorderHex: "#22000000",
            cardSurfaceHex: "#E0FFFFFF"
        ),
        GNXPalette(
            id: "glacier_blue",
            name: "冰川 · 精密蓝",
            subtitle: "冷调雾白与精确工程蓝",
            isDark: false,
            bgTopHex: "#F7FAFF",
            bgBottomHex: "#EAF1FA",
            glowAHex: "#1A2563EB",
            glowBHex: "#140EA5E9",
            sidebarSolidHex: "#F0F4FA",
            accentHex: "#2563EB",
            navActiveBgHex: "#142563EB",
            glassTintRgb: "FFFFFF",
            glassBorderHex: "#1F1E3A8A",
            cardSurfaceHex: "#E0FFFFFF"
        ),
        GNXPalette(
            id: "obsidian_violet",
            name: "黑紫 · 曜石星云",
            subtitle: "深邃曜石底与静谧星云紫",
            isDark: true,
            bgTopHex: "#161520",
            bgBottomHex: "#0C0B12",
            glowAHex: "#2B8B6CF6",
            glowBHex: "#1E6366F1",
            sidebarSolidHex: "#14131D",
            accentHex: "#A78BFA",
            navActiveBgHex: "#268B6CF6",
            glassTintRgb: "1E1C2B",
            glassBorderHex: "#2AFFFFFF",
            cardSurfaceHex: "#1E1C2B"
        ),
        GNXPalette(
            id: "pine_terminal",
            name: "墨绿 · 松烟终端",
            subtitle: "冷杉暗夜与低饱和翡翠光",
            isDark: true,
            bgTopHex: "#111917",
            bgBottomHex: "#0A100F",
            glowAHex: "#2434D399",
            glowBHex: "#1A10B981",
            sidebarSolidHex: "#101715",
            accentHex: "#34D399",
            navActiveBgHex: "#2234D399",
            glassTintRgb: "172420",
            glassBorderHex: "#26FFFFFF",
            cardSurfaceHex: "#1A2824"
        ),
        GNXPalette(
            id: "titanium_silver",
            name: "深空 · 钛银",
            subtitle: "深空灰黑与拉丝原色钛银",
            isDark: true,
            bgTopHex: "#1C1D21",
            bgBottomHex: "#101114",
            glowAHex: "#1E9CA3AF",
            glowBHex: "#14E5E7EB",
            sidebarSolidHex: "#16171A",
            accentHex: "#D1D5DB",
            navActiveBgHex: "#1FFFFFFF",
            glassTintRgb: "25272C",
            glassBorderHex: "#2CFFFFFF",
            cardSurfaceHex: "#25272C"
        )
    ]

    public static let wallpaperPresets: [WallpaperPreset] = [
        WallpaperPreset(
            id: "preset:horizon",
            name: "深海微澜",
            subtitle: "Mac 夜间深蓝柔和渐变",
            isDark: true,
            bgTopHex: "#0F172A",
            bgMidHex: "#1E293B",
            bgBottomHex: "#334155",
            glowAHex: "#4838BDF8",
            glowBHex: "#36818CF8"
        ),
        WallpaperPreset(
            id: "preset:aurora",
            name: "静谧极光",
            subtitle: "曜石深空与紫青极光",
            isDark: true,
            bgTopHex: "#0B1020",
            bgMidHex: "#1B1738",
            bgBottomHex: "#111827",
            glowAHex: "#52A78BFA",
            glowBHex: "#3B2DD4BF"
        ),
        WallpaperPreset(
            id: "preset:linen",
            name: "极简铝箔",
            subtitle: "Mac 银灰漫反射光面",
            isDark: false,
            bgTopHex: "#F8FAFC",
            bgMidHex: "#E2E8F0",
            bgBottomHex: "#CBD5E1",
            glowAHex: "#38FFFFFF",
            glowBHex: "#2E64748B"
        )
    ]

    public static func wallpaperPreset(id: String) -> WallpaperPreset? {
        wallpaperPresets.first(where: { $0.id == id })
    }

    public static func resolvedSurfaceIsDark(palette: GNXPalette, theme: ThemeConfig) -> Bool {
        if let preset = wallpaperPreset(id: theme.wallpaperUri) {
            return preset.isDark
        }
        if !theme.wallpaperUri.isEmpty {
            return theme.wallpaperIsDark
        }
        return palette.isDark
    }

    public static func palette(id: String) -> GNXPalette {
        palettes.first(where: { $0.id == id }) ?? palettes[0]
    }

    public static func resolvePalette(config: ThemeConfig, systemIsDark: Bool) -> GNXPalette {
        if config.followSystem {
            let targetId = systemIsDark ? config.lastDarkThemeId : config.lastLightThemeId
            let resolved = palette(id: targetId)
            if resolved.isDark == systemIsDark {
                return resolved
            }
            return systemIsDark ? palette(id: "obsidian_violet") : palette(id: "warm_gold")
        }
        return palette(id: config.themeId)
    }
}

public extension Color {
    /// 支持 `#RRGGBB` 与 `#AARRGGBB` 格式十六进制色值解析
    init(gnxHex: String) {
        var clean = gnxHex.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("#") {
            clean.removeFirst()
        }
        var value: UInt64 = 0
        Scanner(string: clean).scanHexInt64(&value)
        if clean.count == 8 {
            let a = Double((value >> 24) & 0xFF) / 255.0
            let r = Double((value >> 16) & 0xFF) / 255.0
            let g = Double((value >> 8) & 0xFF) / 255.0
            let b = Double(value & 0xFF) / 255.0
            self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
        } else {
            let r = Double((value >> 16) & 0xFF) / 255.0
            let g = Double((value >> 8) & 0xFF) / 255.0
            let b = Double(value & 0xFF) / 255.0
            self.init(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
        }
    }
}
