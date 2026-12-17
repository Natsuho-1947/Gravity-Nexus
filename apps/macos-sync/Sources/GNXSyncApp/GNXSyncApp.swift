import AppKit
import GNXSyncCore
import SwiftUI

public final class GNXSyncAppDelegate: NSObject, NSApplicationDelegate {
    public var reopenHandler: (() -> Void)?

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            reopenHandler?()
        }
        return true
    }
}

@main
public struct GNXSyncApp: App {
    @NSApplicationDelegateAdaptor(GNXSyncAppDelegate.self) private var appDelegate
    @StateObject private var model = SyncAppModel()
    @Environment(\.openWindow) private var openWindow

    public init() {
        NSApplication.shared.setActivationPolicy(.regular)
    }

    public var body: some Scene {
        Window("引枢同步 · GNX Sync", id: "main") {
            MainSyncWindowView(model: model)
                .frame(minWidth: 820, minHeight: 540)
                .preferredColorScheme(model.theme.followSystem ? nil : (model.resolvedPalette.isDark ? .dark : .light))
                .onAppear {
                    appDelegate.reopenHandler = {
                        NSApp.activate(ignoringOtherApps: true)
                        openWindow(id: "main")
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 960, height: 640)

        MenuBarExtra("GNX Sync", systemImage: model.menuBarSymbol) {
            MenuBarQuickView(model: model, openMainWindow: {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            })
            .onAppear {
                appDelegate.reopenHandler = {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                }
            }
        }
        .menuBarExtraStyle(.window)
    }
}

public struct MainSyncWindowView: View {
    @ObservedObject public var model: SyncAppModel

    public var body: some View {
        let palette = model.resolvedPalette
        let accent = Color(gnxHex: palette.accentHex)

        ZStack {
            WindowGlassConfigurator(isClear: model.theme.glassStyle == .clear, isDark: palette.isDark)
                .frame(width: 0, height: 0)
            GNXBackdrop(palette: palette, theme: model.theme)

            mainSplitLayout(palette: palette, accent: accent)
        }
    }

    @ViewBuilder
    private func mainSplitLayout(palette: GNXPalette, accent: Color) -> some View {
        if #available(macOS 26.0, *), model.theme.glassStyle == .clear {
            GlassEffectContainer(spacing: 12) {
                splitContent(palette: palette, accent: accent, showDivider: false)
            }
        } else {
            splitContent(palette: palette, accent: accent, showDivider: true)
        }
    }

    @ViewBuilder
    private func splitContent(palette: GNXPalette, accent: Color, showDivider: Bool) -> some View {
        HStack(spacing: 0) {
            // 左侧 192pt 导航栏（与 GNX 鸿蒙端侧栏比例一致；清透模式下呈悬浮液态玻璃侧栏）
            GNXSidebarContainer(palette: palette, theme: model.theme) {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 7)
                                .fill(accent)
                                .frame(width: 24, height: 24)
                                .overlay(
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundColor(Color(gnxHex: palette.onAccentHex))
                                )
                            Text("引枢同步")
                                .font(.system(size: 15, weight: .bold))
                        }
                        Text("Mac ↔ Fold S Sync")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                    .padding(.top, 18)
                    .padding(.horizontal, 14)

                    VStack(spacing: 4) {
                        ForEach(SyncSettingsTab.allCases) { tab in
                            let active = model.selectedTab == tab
                            MacFloatRow(radius: 9, reduceMotion: model.theme.reduceMotion) {
                                Button {
                                    model.selectedTab = tab
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: tab.icon)
                                            .font(.system(size: 13))
                                            .foregroundColor(active ? accent : .secondary)
                                            .frame(width: 18)
                                        Text(tab.rawValue)
                                            .font(.system(size: 13, weight: active ? .semibold : .regular))
                                        Spacer()
                                        if tab == .files && (!model.inspection.unsyncedRows.isEmpty || !model.conflicts.isEmpty) {
                                            Text("\(model.inspection.unsyncedRows.count + model.conflicts.count)")
                                                .font(.system(size: 10, weight: .semibold))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1)
                                                .background(model.conflicts.isEmpty ? accent : Color.orange)
                                                .foregroundColor(Color(gnxHex: palette.onAccentHex))
                                                .clipShape(Capsule())
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(active ? Color(gnxHex: palette.navActiveBgHex) : Color.clear)
                                    .clipShape(RoundedRectangle(cornerRadius: 9))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.horizontal, 10)

                    Spacer()

                    // 左下角用户/设备胶囊（点击直达账号与外观设置）
                    MacFloatRow(radius: 10, reduceMotion: model.theme.reduceMotion) {
                        Button {
                            model.selectedTab = .appearance
                        } label: {
                            HStack(spacing: 9) {
                                Circle()
                                    .fill(accent)
                                    .frame(width: 28, height: 28)
                                    .overlay(
                                        Text(String(model.config.accountName.prefix(1)).uppercased())
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundColor(Color(gnxHex: palette.onAccentHex))
                                    )
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(model.config.accountName)
                                        .font(.system(size: 12, weight: .semibold))
                                        .lineLimit(1)
                                    Text(model.config.deviceLabel)
                                        .font(.system(size: 10))
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "gearshape")
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                            }
                            .padding(8)
                            .background(Color(gnxHex: palette.navActiveBgHex).opacity(0.65))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(12)
                }
            }

            if showDivider {
                Divider()
            }

            // 右侧独立滚动内容区
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(model.selectedTab.rawValue)
                        .font(.system(size: 22, weight: .bold))
                        .padding(.top, 8)

                    switch model.selectedTab {
                    case .files:
                        FilesStatusSectionView(model: model)
                    case .directory:
                        DirectoryConnectionSectionView(model: model)
                    case .extensions:
                        ExtensionsSyncSectionView(model: model)
                    case .appearance:
                        AccountAppearanceSectionView(model: model)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }
}

public struct MenuBarQuickView: View {
    @ObservedObject public var model: SyncAppModel
    public var openMainWindow: () -> Void

    public var body: some View {
        let palette = model.resolvedPalette
        let accent = Color(gnxHex: palette.accentHex)

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("GNX Sync · 引枢同步")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(model.isSyncing ? "同步中" : "就绪")
                    .font(.system(size: 11))
                    .foregroundColor(accent)
            }

            HStack(spacing: 12) {
                statPill(title: "已同步", count: model.inspection.syncedRows.count, color: .green)
                statPill(title: "本地未同步", count: model.inspection.unsyncedRows.count, color: accent)
                statPill(title: "冲突", count: model.conflicts.count, color: .orange)
            }

            Divider()

            Toggle("文件夹自动同步", isOn: Binding(
                get: { model.config.enabled },
                set: { model.setFolderSyncEnabled($0) }
            ))
            Toggle("剪贴板同步（预留）", isOn: Binding(
                get: { model.extensions.clipboard.enabled },
                set: { v in model.updateExtensions { $0.clipboard.enabled = v } }
            ))
            Toggle("笔记同步（预留）", isOn: Binding(
                get: { model.extensions.notes.enabled },
                set: { v in model.updateExtensions { $0.notes.enabled = v } }
            ))

            Divider()

            HStack {
                Button("立即同步") {
                    Task { await model.syncNow() }
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .disabled(model.isSyncing)

                Spacer()

                Button("打开设置窗口") {
                    openMainWindow()
                }
                .buttonStyle(.bordered)

                Button("退出") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.borderless)
                .foregroundColor(.secondary)
            }
        }
        .padding(14)
        .frame(width: 290)
    }

    private func statPill(title: String, count: Int, color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(count)")
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(color)
            Text(title)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(color.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
