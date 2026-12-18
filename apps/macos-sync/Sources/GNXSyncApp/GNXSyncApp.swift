import AppKit
import GNXSyncCore
import SwiftUI

public final class GNXSyncAppDelegate: NSObject, NSApplicationDelegate {
    public var reopenHandler: (() -> Void)?
    public var terminateHandler: (() -> Void)?

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            reopenHandler?()
        }
        return true
    }

    public func applicationWillTerminate(_ notification: Notification) {
        terminateHandler?()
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
                    appDelegate.terminateHandler = { [weak model] in
                        model?.backendManager.stop()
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
                appDelegate.terminateHandler = { [weak model] in
                    model?.backendManager.stop()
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
        let surfaceIsDark = GNXTheme.resolvedSurfaceIsDark(palette: palette, theme: model.theme)
        let accent = Color(gnxHex: palette.accentHex)

        ZStack {
            WindowGlassConfigurator(isClear: model.theme.glassStyle == .clear, isDark: surfaceIsDark)
                .frame(width: 0, height: 0)
            GNXBackdrop(palette: palette, theme: model.theme)

            mainSplitLayout(palette: palette, accent: accent)
        }
        .tint(accent)
        .preferredColorScheme(surfaceIsDark ? .dark : .light)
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
                let appearanceActive = model.selectedTab == .appearance

                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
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
                    .padding(.top, model.theme.glassStyle == .clear ? 26 : 36)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 4)

                    VStack(spacing: 4) {
                        ForEach(SyncSettingsTab.primaryTabs) { tab in
                            let active = model.selectedTab == tab
                            let rowShape = RoundedRectangle(cornerRadius: 9, style: .continuous)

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
                                    Spacer(minLength: 4)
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
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(active ? Color(gnxHex: palette.navActiveBgHex) : Color.clear, in: rowShape)
                                .contentShape(rowShape)
                            }
                            .buttonStyle(
                                GNXCardButtonStyle(
                                    radius: 9,
                                    reduceMotion: model.theme.reduceMotion,
                                    hoverTint: active ? .clear : Color.primary.opacity(palette.isDark ? 0.08 : 0.05)
                                )
                            )
                        }
                    }
                    .padding(.horizontal, 10)

                    Spacer()

                    // 左下角用户胶囊（点击进入账号与外观；保留设备名与齿轮图标）
                    let profileShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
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
                            Spacer(minLength: 4)
                            Image(systemName: "gearshape")
                                .font(.system(size: 11))
                                .foregroundColor(appearanceActive ? accent : .secondary)
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            Color(gnxHex: palette.navActiveBgHex).opacity(appearanceActive ? 1.0 : 0.45),
                            in: profileShape
                        )
                        .overlay(
                            profileShape.stroke(
                                appearanceActive ? accent.opacity(0.45) : Color.clear,
                                lineWidth: 1.0
                            )
                        )
                        .contentShape(profileShape)
                    }
                    .buttonStyle(
                        GNXCardButtonStyle(
                            radius: 10,
                            reduceMotion: model.theme.reduceMotion,
                            hoverTint: appearanceActive ? .clear : Color.primary.opacity(palette.isDark ? 0.08 : 0.05)
                        )
                    )
                    .padding(12)
                }
            }

            if showDivider {
                Divider()
            }

            // 顶部留白为窗口交通灯/拖拽热区；页面标题跟随 ScrollView 一同滚动，不与卡片互相遮挡
            VStack(alignment: .leading, spacing: 0) {
                Color.clear
                    .frame(height: 22)

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(model.selectedTab.rawValue)
                                .font(.system(size: 22, weight: .bold))
                            Spacer()
                            Text("\(palette.name) · \(model.theme.glassStyle.displayName)")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        .padding(.top, 4)
                        .padding(.bottom, 2)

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
                    .padding(.horizontal, 20)
                    .padding(.bottom, 22)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .clipped()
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

            VStack(alignment: .leading, spacing: 4) {
                Toggle("文件夹自动同步", isOn: Binding(
                    get: { model.config.enabled },
                    set: { model.setFolderSyncEnabled($0) }
                ))
                Toggle("剪贴板同步", isOn: Binding(
                    get: { model.extensions.clipboard.enabled },
                    set: { v in model.updateExtensions { $0.clipboard.enabled = v } }
                ))
                Toggle("笔记同步（\(model.notesList.count) 条）", isOn: Binding(
                    get: { model.extensions.notes.enabled },
                    set: { v in model.updateExtensions { $0.notes.enabled = v } }
                ))
            }
            .toggleStyle(
                GNXSwitchToggleStyle(
                    accent: accent,
                    palette: palette,
                    reduceMotion: model.theme.reduceMotion
                )
            )

            if model.extensions.clipboard.enabled {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(model.clipboardLatest?.text ?? "云端剪贴板暂无内容")
                            .font(.system(size: 11))
                            .foregroundColor(model.clipboardLatest == nil ? .secondary : .primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 4)
                        Button("推本机") {
                            Task { await model.pushCurrentPasteboardNow() }
                        }
                        .font(.system(size: 11, weight: .medium))
                        .buttonStyle(GNXQuickPillButtonStyle(
                            fillColor: Color(gnxHex: palette.navActiveBgHex),
                            foregroundColor: accent,
                            reduceMotion: model.theme.reduceMotion
                        ))
                        if let latest = model.clipboardLatest {
                            Button("复制") {
                                model.copyHistoryItemToPasteboard(latest)
                            }
                            .font(.system(size: 11, weight: .medium))
                            .buttonStyle(GNXQuickPillButtonStyle(
                                fillColor: Color.primary.opacity(palette.isDark ? 0.12 : 0.07),
                                foregroundColor: .primary,
                                reduceMotion: model.theme.reduceMotion
                            ))
                        }
                    }
                    if !model.clipboardStatus.isEmpty {
                        Text(model.clipboardStatus)
                            .font(.system(size: 10))
                            .foregroundColor(model.clipboardIsError ? .red : .secondary)
                            .lineLimit(2)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color(gnxHex: palette.navActiveBgHex).opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            }

            Divider()

            HStack(spacing: 6) {
                Circle()
                    .fill(model.backendRunning ? Color.green : Color.secondary.opacity(0.6))
                    .frame(width: 6, height: 6)
                Text("server.js · \(model.backendStatusSummary)")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if !model.backendRunning {
                    Button("启动") {
                        Task { await model.startLocalBackend() }
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .buttonStyle(GNXQuickPillButtonStyle(
                        fillColor: accent,
                        foregroundColor: Color(gnxHex: palette.onAccentHex),
                        radius: 6,
                        reduceMotion: model.theme.reduceMotion
                    ))
                } else if model.canStopOrRestartBackend {
                    Button("重启") {
                        Task { await model.restartLocalBackend() }
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .buttonStyle(GNXQuickPillButtonStyle(
                        fillColor: Color.primary.opacity(palette.isDark ? 0.12 : 0.07),
                        foregroundColor: .primary,
                        radius: 6,
                        reduceMotion: model.theme.reduceMotion
                    ))
                    Button("停止") {
                        model.stopLocalBackend()
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .buttonStyle(GNXQuickPillButtonStyle(
                        fillColor: Color.primary.opacity(palette.isDark ? 0.10 : 0.05),
                        foregroundColor: .secondary,
                        radius: 6,
                        reduceMotion: model.theme.reduceMotion
                    ))
                }
            }

            Divider()

            HStack(spacing: 8) {
                Button(model.isSyncing ? "同步中…" : "立即同步") {
                    Task { await model.syncNow() }
                }
                .font(.system(size: 12, weight: .medium))
                .buttonStyle(GNXQuickPillButtonStyle(
                    fillColor: accent,
                    foregroundColor: Color(gnxHex: palette.onAccentHex),
                    radius: 8,
                    reduceMotion: model.theme.reduceMotion
                ))
                .disabled(model.isSyncing)

                Spacer()

                Button("打开主窗口") {
                    openMainWindow()
                }
                .font(.system(size: 11.5, weight: .medium))
                .buttonStyle(GNXQuickPillButtonStyle(
                    fillColor: Color.primary.opacity(palette.isDark ? 0.12 : 0.07),
                    foregroundColor: .primary,
                    borderColor: Color(gnxHex: palette.glassBorderHex),
                    radius: 8,
                    reduceMotion: model.theme.reduceMotion
                ))

                Button("退出") {
                    NSApplication.shared.terminate(nil)
                }
                .font(.system(size: 11.5))
                .buttonStyle(GNXQuickPillButtonStyle(
                    fillColor: Color.clear,
                    foregroundColor: .secondary,
                    radius: 8,
                    reduceMotion: model.theme.reduceMotion
                ))
            }
        }
        .padding(14)
        .frame(width: 290)
        .tint(accent)
        .preferredColorScheme(GNXTheme.resolvedSurfaceIsDark(palette: palette, theme: model.theme) ? .dark : .light)
    }

    private func statPill(title: String, count: Int, color: Color) -> some View {
        MacFloatRow(radius: 8, reduceMotion: model.theme.reduceMotion) {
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
        }
    }
}
