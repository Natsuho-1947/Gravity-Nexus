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
    @Published public var clipboardLatest: ClipboardEntry?
    @Published public var clipboardHistory: [ClipboardEntry] = []
    @Published public var clipboardRev: Int = 0
    @Published public var clipboardStatus: String = ""
    @Published public var clipboardIsError: Bool = false

    private let clipboardCoordinator = ClipboardSyncCoordinator()
    private var timer: Timer?
    private var clipboardTimer: Timer?
    private var clipboardTickCounter: Int = 0
    private var isClipboardSyncing: Bool = false
    private var lastPasteboardChangeCount: Int = NSPasteboard.general.changeCount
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
            self.restartClipboardWatcher()
            if self.extensions.clipboard.enabled {
                await self.syncClipboardNow(pushCurrent: false)
            }
        }
    }

    deinit {
        timer?.invalidate()
        clipboardTimer?.invalidate()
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
        let wasClipboardEnabled = extensions.clipboard.enabled
        store.update { state in
            mutate(&state.extensions)
        }
        extensions = store.load().extensions
        if extensions.clipboard.enabled != wasClipboardEnabled {
            restartClipboardWatcher()
            if extensions.clipboard.enabled {
                Task {
                    await self.clipboardCoordinator.resetTracking()
                    await self.syncClipboardNow(pushCurrent: false)
                }
            } else {
                clipboardStatus = "剪贴板同步已关闭"
                clipboardIsError = false
            }
        }
    }

    public func syncClipboardNow(pushCurrent: Bool = true) async {
        guard !isClipboardSyncing else { return }
        isClipboardSyncing = true
        defer { isClipboardSyncing = false }

        let client = StorageClient(baseURL: config.serverURL, token: config.serverToken)
        if pushCurrent, let localText = readSafePasteboardText() {
            do {
                if let pushed = try await clipboardCoordinator.pushIfChanged(
                    text: localText,
                    config: extensions.clipboard,
                    deviceLabel: config.deviceLabel,
                    client: client,
                    force: false
                ) {
                    applyClipboardSnapshot(rev: pushed.rev, latest: pushed.latest, history: pushed.history)
                }
            } catch {
                clipboardIsError = true
                clipboardStatus = "上传剪贴板失败：\(error.localizedDescription)"
                return
            }
        }

        await pullClipboardInternal(client: client)
    }

    public func pushCurrentPasteboardNow() async {
        guard let localText = readSafePasteboardText() else {
            clipboardIsError = true
            clipboardStatus = extensions.clipboard.syncTextOnly
                ? "当前剪贴板无纯文本或属受保护/文件项（已跳过）"
                : "当前剪贴板为空或超出 48KB 上限"
            return
        }
        guard !isClipboardSyncing else { return }
        isClipboardSyncing = true
        defer { isClipboardSyncing = false }

        let client = StorageClient(baseURL: config.serverURL, token: config.serverToken)
        do {
            if let res = try await clipboardCoordinator.pushIfChanged(
                text: localText,
                config: extensions.clipboard,
                deviceLabel: config.deviceLabel,
                client: client,
                force: true
            ) {
                applyClipboardSnapshot(rev: res.rev, latest: res.latest, history: res.history)
                clipboardIsError = false
                clipboardStatus = res.deduplicated ? "云端已是最新相同文本" : "已推送到跨端剪贴板（v\(res.rev)）"
            }
        } catch {
            clipboardIsError = true
            clipboardStatus = "推送剪贴板失败：\(error.localizedDescription)"
        }
    }

    public func copyHistoryItemToPasteboard(_ entry: ClipboardEntry) {
        writePasteboardText(entry.text)
        Task {
            await clipboardCoordinator.markAppliedLocally(text: entry.text)
        }
        clipboardIsError = false
        clipboardStatus = "已复制到 Mac 剪贴板"
    }

    public func clearRemoteClipboard() async {
        let client = StorageClient(baseURL: config.serverURL, token: config.serverToken)
        do {
            let snap = try await client.clearClipboard()
            await clipboardCoordinator.resetTracking()
            applyClipboardSnapshot(rev: snap.rev, latest: snap.latest, history: snap.history)
            clipboardIsError = false
            clipboardStatus = "已清空云端剪贴板与历史"
        } catch {
            clipboardIsError = true
            clipboardStatus = "清空失败：\(error.localizedDescription)"
        }
    }

    private func pullClipboardInternal(client: StorageClient) async {
        do {
            let outcome = try await clipboardCoordinator.pullRemote(
                config: extensions.clipboard,
                deviceLabel: config.deviceLabel,
                client: client
            )
            applyClipboardSnapshot(
                rev: outcome.snapshot.rev,
                latest: outcome.snapshot.latest,
                history: outcome.snapshot.history
            )
            if let text = outcome.textToApplyLocally {
                writePasteboardText(text)
                clipboardStatus = "已同步远端剪贴板（来自 \(outcome.snapshot.latest?.sourceDevice ?? "其他设备")）"
            } else if clipboardIsError {
                clipboardStatus = "已连接（v\(outcome.snapshot.rev)）"
            }
            clipboardIsError = false
        } catch {
            clipboardIsError = true
            clipboardStatus = "拉取剪贴板失败：\(error.localizedDescription)"
        }
    }

    private func applyClipboardSnapshot(rev: Int, latest: ClipboardEntry?, history: [ClipboardEntry]) {
        if clipboardRev != rev {
            clipboardRev = rev
        }
        if clipboardLatest != latest {
            clipboardLatest = latest
        }
        if clipboardHistory != history {
            clipboardHistory = history
        }
    }

    private func readSafePasteboardText() -> String? {
        let pb = NSPasteboard.general
        let typeIds = pb.types?.map(\.rawValue) ?? []
        let text = pb.string(forType: .string)
            ?? (pb.readObjects(forClasses: [NSString.self])?.first as? String)
        guard PasteboardFiltering.isSafeTextToSync(
            text: text,
            typeIdentifiers: typeIds,
            syncTextOnly: extensions.clipboard.syncTextOnly
        ) else {
            return nil
        }
        return text
    }

    private func writePasteboardText(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        lastPasteboardChangeCount = pb.changeCount
    }

    public func restartClipboardWatcher() {
        clipboardTimer?.invalidate()
        clipboardTimer = nil
        clipboardTickCounter = 0

        guard extensions.clipboard.enabled else { return }
        lastPasteboardChangeCount = NSPasteboard.general.changeCount

        let t = Timer(timeInterval: 1.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.pollClipboardTick()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        clipboardTimer = t
    }

    private func pollClipboardTick() async {
        guard extensions.clipboard.enabled, !isClipboardSyncing else { return }
        clipboardTickCounter += 1

        let pb = NSPasteboard.general
        let currentCount = pb.changeCount
        let localChanged = (currentCount != lastPasteboardChangeCount)
        if localChanged {
            lastPasteboardChangeCount = currentCount
        }

        if localChanged, let localText = readSafePasteboardText() {
            isClipboardSyncing = true
            let client = StorageClient(baseURL: config.serverURL, token: config.serverToken)
            do {
                if let res = try await clipboardCoordinator.pushIfChanged(
                    text: localText,
                    config: extensions.clipboard,
                    deviceLabel: config.deviceLabel,
                    client: client,
                    force: false
                ) {
                    applyClipboardSnapshot(rev: res.rev, latest: res.latest, history: res.history)
                    clipboardIsError = false
                    clipboardStatus = res.deduplicated ? "已与云端同步" : "已自动上传本机剪贴板（v\(res.rev)）"
                }
            } catch {
                clipboardIsError = true
                clipboardStatus = "自动上传失败：\(error.localizedDescription)"
            }
            isClipboardSyncing = false
            return
        }

        if clipboardTickCounter % 2 == 0 {
            isClipboardSyncing = true
            let client = StorageClient(baseURL: config.serverURL, token: config.serverToken)
            await pullClipboardInternal(client: client)
            isClipboardSyncing = false
        }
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
