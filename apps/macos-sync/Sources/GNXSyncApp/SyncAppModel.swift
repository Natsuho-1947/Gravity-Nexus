import AppKit
import Foundation
import GNXSyncCore
import SwiftUI

public enum SyncSettingsTab: String, CaseIterable, Identifiable {
    case files = "文件同步"
    case directory = "目录与连接"
    case extensions = "剪贴板与笔记"
    case appearance = "账号与外观"

    /// 顶部主功能导航（账号与外观收纳在左下角账号卡中，避免与独立设置页混淆）
    public static let primaryTabs: [SyncSettingsTab] = [.files, .directory, .extensions]

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .files: return "folder.badge.gearshape"
        case .directory: return "externaldrive.connected.to.line.below"
        case .extensions: return "doc.on.clipboard"
        case .appearance: return "paintbrush"
        }
    }
}

@MainActor
public final class SyncAppModel: ObservableObject {
    public let store: SyncStateStore
    public let engine: FolderSyncEngine

    @Published public var selectedTab: SyncSettingsTab = .files
    @Published public var config: SyncFolderConfig
    @Published public var theme: ThemeConfig
    @Published public var extensions: SyncExtensionsConfig
    @Published public var inspection: WorkspaceInspection = WorkspaceInspection()
    @Published public var conflicts: [FileConflictRecord] = []
    @Published public var isSyncing: Bool = false
    @Published public var statusMessage: String = ""
    @Published public var statusIsError: Bool = false
    @Published public var connectionStatus: String = ""
    @Published public var systemIsDark: Bool

    private var timer: Timer?
    private var dirWatcher: DispatchSourceFileSystemObject?
    private var dirFD: Int32 = -1
    private var appearanceObserver: NSObjectProtocol?
    private var lastRemoteSnapshot: [FileMeta] = []

    public init(store: SyncStateStore = SyncStateStore()) {
        self.store = store
        self.engine = FolderSyncEngine(store: store)
        let snapshot = store.load()
        self.config = snapshot.config
        self.theme = snapshot.theme
        self.extensions = snapshot.extensions
        self.conflicts = snapshot.conflicts
        self.systemIsDark = Self.detectSystemDark()

        self.appearanceObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.systemIsDark = Self.detectSystemDark()
            }
        }

        Task {
            await self.refreshLocalScan()
            self.restartBackgroundWatchers()
        }
    }

    deinit {
        timer?.invalidate()
        dirWatcher?.cancel()
        if let appearanceObserver {
            DistributedNotificationCenter.default().removeObserver(appearanceObserver)
        }
    }

    public static func detectSystemDark() -> Bool {
        let best = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
        if let best {
            return best == .darkAqua
        }
        let style = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") ?? ""
        return style.lowercased().contains("dark")
    }

    public var resolvedPalette: GNXPalette {
        GNXTheme.resolvePalette(config: theme, systemIsDark: systemIsDark)
    }

    public var menuBarSymbol: String {
        if !conflicts.isEmpty {
            return "exclamationmark.icloud"
        }
        if isSyncing {
            return "arrow.triangle.2.circlepath.icloud"
        }
        if !inspection.unsyncedRows.isEmpty {
            return "icloud.and.arrow.up"
        }
        return "checkmark.icloud"
    }

    // MARK: - Sync Actions

    public func refreshLocalScan() async {
        _ = await engine.scanAndEnqueue()
        let next = await engine.inspectWorkspace(remoteSnapshot: lastRemoteSnapshot)
        self.inspection = next
        self.conflicts = store.load().conflicts
        self.config = store.load().config
    }

    public func syncNow() async {
        guard !isSyncing else { return }
        if config.rootDir.isEmpty {
            statusMessage = "请先在「目录与连接」选择本地同步文件夹"
            statusIsError = true
            return
        }
        isSyncing = true
        statusIsError = false
        statusMessage = "正在同步…"
        defer { isSyncing = false }

        let client = StorageClient(baseURL: config.serverURL, token: config.serverToken, stateStore: store)
        let summary = await engine.syncNow()
        if let remote = try? await client.list() {
            lastRemoteSnapshot = remote
        }
        let next = await engine.inspectWorkspace(remoteSnapshot: lastRemoteSnapshot)
        self.inspection = next
        let latestState = store.load()
        self.conflicts = latestState.conflicts
        self.config = latestState.config

        if summary.offline {
            statusIsError = true
            statusMessage = "离线状态：本地变更已入队（待同步 \(summary.queued) 项）"
        } else if !summary.error.isEmpty {
            statusIsError = true
            statusMessage = "同步告警：\(summary.error)"
        } else {
            statusIsError = false
            statusMessage = "同步完成：上传 \(summary.uploaded) · 下载 \(summary.downloaded) · 冲突 \(summary.conflicts)"
        }
    }

    public func resolveConflict(id: String, action: ConflictResolutionAction) async {
        do {
            _ = try await engine.resolveConflict(conflictId: id, action: action)
            statusIsError = false
            statusMessage = "已处理同步冲突"
            await syncNow()
        } catch {
            statusIsError = true
            statusMessage = "处理冲突失败：\(error.localizedDescription)"
        }
    }

    // MARK: - Config & Directory

    public func pickSyncDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "设为同步目录"
        panel.message = "请选择 Mac 本地与 Gravity Nexus 双向同步的文件夹"
        if panel.runModal() == .OK, let url = panel.url {
            updateRootDirectory(url.path)
        }
    }

    public func updateRootDirectory(_ path: String) {
        store.update { state in
            state.config.rootDir = path
            state.config.lastError = ""
        }
        config = store.load().config
        statusIsError = false
        statusMessage = "已绑定同步目录：\(path)"
        restartBackgroundWatchers()
        Task { await refreshLocalScan() }
    }

    public func openFolderInFinder(relPath: String = "") {
        guard !config.rootDir.isEmpty else { return }
        let rootURL = URL(fileURLWithPath: config.rootDir, isDirectory: true)
        if relPath.isEmpty {
            NSWorkspace.shared.open(rootURL)
        } else {
            let fileURL = rootURL.appendingPathComponent(relPath)
            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
        }
    }

    public func saveConnectionAndAccount(
        serverURL: String,
        token: String,
        accountName: String,
        deviceLabel: String,
        intervalSec: Int
    ) {
        let cleanURL = PathSafety.normalizeServerURL(serverURL)
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        store.update { state in
            state.config.serverURL = cleanURL
            state.config.serverToken = cleanToken.isEmpty ? SyncFolderConfig.defaultServerToken : cleanToken
            state.config.accountName = accountName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Natsuho" : accountName.trimmingCharacters(in: .whitespacesAndNewlines)
            state.config.deviceLabel = deviceLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Mac" : deviceLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            state.config.autoSyncIntervalSec = max(5, min(3600, intervalSec))
        }
        config = store.load().config
        restartBackgroundWatchers()
        statusIsError = false
        statusMessage = "连接与账号设置已保存"
    }

    public func setFolderSyncEnabled(_ enabled: Bool) {
        store.update { state in
            state.config.enabled = enabled
        }
        config = store.load().config
        restartBackgroundWatchers()
        if enabled {
            Task { await syncNow() }
        }
    }

    public func testServerConnection(url: String, token: String) async {
        let cleanURL = PathSafety.normalizeServerURL(url)
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        connectionStatus = "正在检测…"
        let client = StorageClient(baseURL: cleanURL, token: cleanToken)
        do {
            let ok = try await client.healthAndAuthCheck()
            connectionStatus = "✓ \(ok)（\(cleanURL)）"
        } catch {
            connectionStatus = "✕ 连接失败：\(error.localizedDescription)"
        }
    }

    public func resetCredentialsAndSessions() {
        store.update { state in
            state.config.serverURL = SyncFolderConfig.defaultServerURL
            state.config.serverToken = SyncFolderConfig.defaultServerToken
            state.uploadSessions = []
        }
        config = store.load().config
        connectionStatus = ""
        statusIsError = false
        statusMessage = "已重置服务端凭证与断点会话缓存"
    }

    // MARK: - Extensions (Clipboard & Notes)

    public func updateExtensions(_ mutate: (inout SyncExtensionsConfig) -> Void) {
        store.update { state in
            mutate(&state.extensions)
        }
        extensions = store.load().extensions
    }

    // MARK: - Theme

    public func selectPalette(_ id: String) {
        let pal = GNXTheme.palette(id: id)
        store.update { state in
            state.theme.followSystem = false
            state.theme.themeId = pal.id
            if pal.isDark {
                state.theme.lastDarkThemeId = pal.id
            } else {
                state.theme.lastLightThemeId = pal.id
            }
        }
        theme = store.load().theme
    }

    public func setFollowSystem(_ enabled: Bool) {
        store.update { state in
            state.theme.followSystem = enabled
            if enabled {
                let target = GNXTheme.resolvePalette(config: state.theme, systemIsDark: systemIsDark)
                state.theme.themeId = target.id
            }
        }
        theme = store.load().theme
    }

    public func setGlassStyle(_ style: GlassStyle) {
        store.update { state in
            state.theme.glassStyle = style
        }
        theme = store.load().theme
    }

    public func setGlassBlur(_ blur: Int) {
        store.update { state in
            state.theme.glassBlur = max(4, min(36, blur))
        }
        theme = store.load().theme
    }

    public func setGlassOpacity(_ opacity: Int) {
        store.update { state in
            state.theme.glassOpacity = max(8, min(55, opacity))
        }
        theme = store.load().theme
    }

    public func setReduceMotion(_ reduce: Bool) {
        store.update { state in
            state.theme.reduceMotion = reduce
        }
        theme = store.load().theme
    }

    // MARK: - Watchers

    public func restartBackgroundWatchers() {
        timer?.invalidate()
        timer = nil
        dirWatcher?.cancel()
        dirWatcher = nil
        if dirFD >= 0 {
            close(dirFD)
            dirFD = -1
        }

        guard config.enabled, !config.rootDir.isEmpty else { return }

        let interval = TimeInterval(max(5, config.autoSyncIntervalSec))
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.syncNow()
            }
        }

        let fd = open(config.rootDir, O_EVTONLY)
        if fd >= 0 {
            dirFD = fd
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .delete, .rename, .extend],
                queue: .main
            )
            source.setEventHandler { [weak self] in
                Task { @MainActor in
                    await self?.refreshLocalScan()
                }
            }
            source.resume()
            dirWatcher = source
        }
    }
}
