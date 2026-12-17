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
    public let networkStore: BackendNetworkConfigStore
    public let engine: FolderSyncEngine
    public let backendManager = LocalBackendManager()

    @Published public var selectedTab: SyncSettingsTab = .files
    @Published public var config: SyncFolderConfig
    @Published public var theme: ThemeConfig
    @Published public var extensions: SyncExtensionsConfig
    @Published public var networkConfig: BackendNetworkConfig
    @Published public var networkRuntime: NetworkRuntimeStatus?
    @Published public var backendRunning: Bool = false
    @Published public var backendManagedByApp: Bool = false
    @Published public var launchAgentInstalled: Bool = false
    @Published public var publicActionStatus: String = ""
    @Published public var publicActionIsError: Bool = false
    @Published public var publicBusy: Bool = false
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
    private var clipboardSSETask: Task<Void, Never>?
    private var clipboardSSEConnected: Bool = false
    private var clipboardTickCounter: Int = 0
    private var isClipboardSyncing: Bool = false
    private var lastPasteboardChangeCount: Int = NSPasteboard.general.changeCount
    private var dirWatcher: DispatchSourceFileSystemObject?
    private var dirFD: Int32 = -1
    private var appearanceObserver: NSObjectProtocol?
    private var lastRemoteSnapshot: [FileMeta] = []

    public init(
        store: SyncStateStore = SyncStateStore(),
        networkStore: BackendNetworkConfigStore = BackendNetworkConfigStore()
    ) {
        self.store = store
        self.networkStore = networkStore
        self.engine = FolderSyncEngine(store: store)
        let snapshot = store.load()
        self.config = snapshot.config
        self.theme = snapshot.theme
        self.extensions = snapshot.extensions
        self.conflicts = snapshot.conflicts
        self.networkConfig = networkStore.load()
        self.launchAgentInstalled = backendManager.isLaunchAgentInstalled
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
            await self.refreshBackendAndNetworkStatus()
            self.restartBackgroundWatchers()
            self.restartClipboardWatcher()
            if self.config.enabled && !self.config.rootDir.isEmpty {
                await self.syncNow()
            }
            if self.extensions.clipboard.enabled {
                await self.syncClipboardNow(pushCurrent: false)
            }
        }
    }

    deinit {
        timer?.invalidate()
        clipboardTimer?.invalidate()
        clipboardSSETask?.cancel()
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
        Task {
            await refreshLocalScan()
            if config.enabled {
                await syncNow()
            }
        }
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
        restartClipboardWatcher()
        statusIsError = false
        statusMessage = "连接与账号设置已保存"
        Task {
            await clipboardCoordinator.resetTracking()
            if extensions.clipboard.enabled {
                await syncClipboardNow(pushCurrent: false)
            }
        }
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
        restartClipboardWatcher()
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
            applyClipboardOutcome(outcome)
        } catch {
            clipboardIsError = true
            clipboardStatus = "拉取剪贴板失败：\(error.localizedDescription)"
        }
    }

    private func applyClipboardOutcome(_ outcome: ClipboardPullOutcome) {
        applyClipboardSnapshot(
            rev: outcome.snapshot.rev,
            latest: outcome.snapshot.latest,
            history: outcome.snapshot.history
        )
        if let text = outcome.textToApplyLocally {
            writePasteboardText(text)
            clipboardStatus = "已同步远端剪贴板（来自 \(outcome.snapshot.latest?.sourceDevice ?? "其他设备")）"
        } else if clipboardIsError || clipboardSSEConnected {
            clipboardStatus = clipboardSSEConnected
                ? "实时推送已连接（v\(outcome.snapshot.rev)）"
                : "已连接（v\(outcome.snapshot.rev)）"
        }
        clipboardIsError = false
    }

    private func handleStreamClipboardSnapshot(_ snapshot: ClipboardSnapshot) async {
        let outcome = await clipboardCoordinator.applyRemoteSnapshot(
            snapshot,
            config: extensions.clipboard,
            deviceLabel: config.deviceLabel
        )
        applyClipboardOutcome(outcome)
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
        clipboardSSETask?.cancel()
        clipboardSSETask = nil
        clipboardSSEConnected = false

        guard extensions.clipboard.enabled else { return }
        lastPasteboardChangeCount = NSPasteboard.general.changeCount

        let t = Timer(timeInterval: 1.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.pollClipboardTick()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        clipboardTimer = t

        startClipboardSSELoop()
    }

    private func startClipboardSSELoop() {
        clipboardSSETask?.cancel()
        clipboardSSEConnected = false
        guard extensions.clipboard.enabled else { return }

        clipboardSSETask = Task { [weak self] in
            var backoffSec: UInt64 = 2
            while !Task.isCancelled {
                guard let self else { return }
                let enabled = self.extensions.clipboard.enabled
                let baseURL = self.config.serverURL
                let token = self.config.serverToken
                if !enabled || baseURL.isEmpty {
                    return
                }

                do {
                    let stream = StorageClient.streamClipboardEvents(baseURL: baseURL, token: token)
                    for try await snapshot in stream {
                        if Task.isCancelled { break }
                        self.clipboardSSEConnected = true
                        backoffSec = 2
                        await self.handleStreamClipboardSnapshot(snapshot)
                    }
                } catch {
                    if Task.isCancelled { return }
                }

                self.clipboardSSEConnected = false
                try? await Task.sleep(nanoseconds: backoffSec * 1_000_000_000)
                backoffSec = min(30, backoffSec * 2)
            }
        }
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

        // SSE 实时通道在线时不进行周期性 GET /clipboard 空轮询；仅在 SSE 断线重连期间以 30s 兜底对账
        if !clipboardSSEConnected && clipboardTickCounter % 25 == 0 {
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
        let folderTimer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.syncNow()
            }
        }
        RunLoop.main.add(folderTimer, forMode: .common)
        timer = folderTimer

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

    // MARK: - Built-in Lucky & Local Backend Hosting

    public func refreshBackendAndNetworkStatus() async {
        let lanPort = networkConfig.lanPort
        let reachable = await backendManager.isLocalHealthReachable(port: lanPort)
        backendRunning = reachable
        backendManagedByApp = backendManager.isManagedByApp
        launchAgentInstalled = backendManager.isLaunchAgentInstalled

        guard reachable else {
            networkRuntime = nil
            return
        }
        let client = StorageClient(baseURL: config.serverURL, token: config.serverToken)
        if let rt = try? await client.fetchNetworkStatus() {
            networkRuntime = rt
        }
    }

    public func startLocalBackend() async {
        publicActionIsError = false
        publicActionStatus = "正在启动本机后端服务…"
        do {
            try backendManager.start(networkStore: networkStore)
            try? await Task.sleep(nanoseconds: 450_000_000)
            await refreshBackendAndNetworkStatus()
            if backendRunning {
                publicActionStatus = "本机服务已启动（:\(networkConfig.lanPort)）"
                if extensions.clipboard.enabled {
                    restartClipboardWatcher()
                    await syncClipboardNow(pushCurrent: false)
                }
            } else {
                publicActionIsError = true
                publicActionStatus = backendManager.lastLogLine.isEmpty
                    ? "服务未能监听端口，请检查是否已有进程占用"
                    : backendManager.lastLogLine
            }
        } catch {
            publicActionIsError = true
            publicActionStatus = error.localizedDescription
        }
    }

    public func stopLocalBackend() {
        backendManager.stop()
        backendManagedByApp = false
        publicActionIsError = false
        publicActionStatus = "已停止由客户端托管的服务进程"
        Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            await refreshBackendAndNetworkStatus()
        }
    }

    public func setLaunchAgentEnabled(_ enabled: Bool) async {
        publicActionIsError = false
        do {
            if enabled {
                try backendManager.installLaunchAgent(networkStore: networkStore)
                publicActionStatus = "已安装开机后台自启（LaunchAgent）"
            } else {
                try backendManager.uninstallLaunchAgent()
                publicActionStatus = "已移除开机后台自启"
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
            await refreshBackendAndNetworkStatus()
        } catch {
            publicActionIsError = true
            publicActionStatus = "设置开机自启失败：\(error.localizedDescription)"
        }
    }

    public func saveAndApplyNetworkConfig(_ updated: BackendNetworkConfig, applyClientURL: Bool = false) async {
        publicBusy = true
        defer { publicBusy = false }

        var next = updated
        // 保留已保存但界面留空的敏感字段
        let existing = networkStore.load()
        if next.authToken.isEmpty {
            next.authToken = existing.authToken
        }
        if next.publicAccess.dnsToken.isEmpty {
            next.publicAccess.dnsToken = existing.publicAccess.dnsToken
        }
        if next.publicAccess.dnsKeySecret.isEmpty {
            next.publicAccess.dnsKeySecret = existing.publicAccess.dnsKeySecret
        }

        networkStore.save(next)
        networkConfig = next

        if applyClientURL && next.publicAccess.enabled && !next.publicAccess.publicBaseURL.isEmpty {
            saveConnectionAndAccount(
                serverURL: next.publicAccess.publicBaseURL,
                token: config.serverToken,
                accountName: config.accountName,
                deviceLabel: config.deviceLabel,
                intervalSec: config.autoSyncIntervalSec
            )
        }

        await refreshBackendAndNetworkStatus()
        if backendRunning {
            let localClient = StorageClient(baseURL: "http://127.0.0.1:\(next.lanPort)", token: config.serverToken)
            do {
                let rt = try await localClient.pushNetworkConfig(next)
                networkRuntime = rt
                publicActionIsError = false
                if next.publicAccess.enabled {
                    publicActionStatus = rt.httpsActive
                        ? "公网 HTTPS 已监听 :\(rt.httpsPort)\(next.publicAccess.ddns.enabled ? " · 内置 DDNS 已激活" : " · 沿用外部 DDNS")"
                        : (rt.httpsError.isEmpty ? "外网配置已保存" : "配置已保存，HTTPS 待就绪：\(rt.httpsError)")
                } else {
                    publicActionStatus = "已切换为局域网极简同步模式"
                }
            } catch {
                publicActionIsError = true
                publicActionStatus = "配置已存盘，热更新失败：\(error.localizedDescription)"
            }
        } else {
            publicActionIsError = false
            publicActionStatus = "网络配置已保存；启动本机服务后立即生效"
        }
    }

    public func generateStrongTokenAndApply() async {
        publicBusy = true
        defer { publicBusy = false }

        let lanURL = "http://127.0.0.1:\(networkConfig.lanPort)"
        let localClient = StorageClient(baseURL: lanURL, token: config.serverToken)
        var newToken: String = ""

        if await backendManager.isLocalHealthReachable(port: networkConfig.lanPort),
           let remoteToken = try? await localClient.generateStrongServerToken() {
            newToken = remoteToken
        } else {
            var bytes = [UInt8](repeating: 0, count: 24)
            _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
            let b64 = Data(bytes).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
            newToken = "gnx_\(b64)"
        }

        var next = networkConfig
        next.authToken = newToken
        networkStore.save(next)
        networkConfig = next

        saveConnectionAndAccount(
            serverURL: config.serverURL,
            token: newToken,
            accountName: config.accountName,
            deviceLabel: config.deviceLabel,
            intervalSec: config.autoSyncIntervalSec
        )
        publicActionIsError = false
        publicActionStatus = "已生成 32 位强访问令牌并同步到客户端"
        await refreshBackendAndNetworkStatus()
    }

    public func issueAcmeCertificate() async {
        await saveAndApplyNetworkConfig(networkConfig)
        guard backendRunning else {
            publicActionIsError = true
            publicActionStatus = "请先启动本机服务后再签发证书"
            return
        }
        publicBusy = true
        defer { publicBusy = false }
        let localClient = StorageClient(baseURL: "http://127.0.0.1:\(networkConfig.lanPort)", token: config.serverToken)
        do {
            let res = try await localClient.issueAcmeCertNow()
            publicActionIsError = false
            publicActionStatus = res.httpsActive == true
                ? "证书签发成功，HTTPS 已监听 :\(res.httpsPort ?? networkConfig.publicAccess.httpsPort)"
                : "证书签发成功"
            await refreshBackendAndNetworkStatus()
        } catch {
            publicActionIsError = true
            publicActionStatus = error.localizedDescription
        }
    }

    public func runDdnsNow() async {
        await saveAndApplyNetworkConfig(networkConfig)
        guard backendRunning else {
            publicActionIsError = true
            publicActionStatus = "请先启动本机服务后再更新 DDNS"
            return
        }
        publicBusy = true
        defer { publicBusy = false }
        let localClient = StorageClient(baseURL: "http://127.0.0.1:\(networkConfig.lanPort)", token: config.serverToken)
        do {
            let res = try await localClient.triggerDdnsNow()
            publicActionIsError = false
            publicActionStatus = res.status ?? "DDNS 更新完成"
            await refreshBackendAndNetworkStatus()
        } catch {
            publicActionIsError = true
            publicActionStatus = error.localizedDescription
        }
    }

    public func probePublicEndpoint() async {
        guard backendRunning else {
            publicActionIsError = true
            publicActionStatus = "请先启动本机服务"
            return
        }
        publicBusy = true
        defer { publicBusy = false }
        let localClient = StorageClient(baseURL: "http://127.0.0.1:\(networkConfig.lanPort)", token: config.serverToken)
        do {
            let res = try await localClient.probePublicEndpoint(url: "")
            publicActionIsError = !res.ok
            publicActionStatus = res.ok
                ? "✓ 公网 HTTPS 穿透可达：\(res.url)"
                : "✕ 探测未通（\(res.url)）：\(res.error ?? "请检查路由器端口转发")"
        } catch {
            publicActionIsError = true
            publicActionStatus = error.localizedDescription
        }
    }

    public func copyPairingSummaryForPhone() {
        let bestURL: String
        if networkConfig.publicAccess.enabled, !networkConfig.publicAccess.publicBaseURL.isEmpty {
            bestURL = networkConfig.publicAccess.publicBaseURL
        } else if let firstLan = networkRuntime?.lanUrls.first {
            bestURL = firstLan
        } else {
            bestURL = config.serverURL
        }
        let payload = """
        GNX 服务端连接配置
        服务端地址: \(bestURL)
        访问令牌(Token): \(config.serverToken)
        """
        writePasteboardText(payload)
        publicActionIsError = false
        publicActionStatus = "已复制手机端配置（地址：\(bestURL)）"
    }
}
