import AppKit
import Foundation
import GNXSyncCore
import Network
import SwiftUI
import UniformTypeIdentifiers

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
    @Published public var backendLaunchdLoaded: Bool = false
    @Published public var launchAgentInstalled: Bool = false
    @Published public var publicActionStatus: String = ""
    @Published public var publicActionIsError: Bool = false
    @Published public var publicBusy: Bool = false
    @Published public var inspection: WorkspaceInspection = WorkspaceInspection()
    @Published public var localDirectories: [String] = []
    @Published public var currentWorkspaceDir: String = ""
    @Published public var copiedWorkspaceFile: FileClipboardPayload?
    @Published public var versionTarget: WorkspaceNode?
    @Published public var versionItems: [VersionMeta] = []
    @Published public var versionLoading: Bool = false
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
    @Published public var notesList: [GnxNoteRecord] = []
    @Published public var notesStatus: String = ""
    @Published public var notesIsError: Bool = false
    @Published public var isNotesSyncing: Bool = false
    @Published public var notesSSEConnected: Bool = false
    @Published public var filesSSEConnected: Bool = false

    private let clipboardCoordinator = ClipboardSyncCoordinator()
    private let notesCoordinator = NotesSyncCoordinator()
    private var timer: Timer?
    private var filesSSETask: Task<Void, Never>?
    private var remoteDebounceTask: Task<Void, Never>?
    private var pendingLocalResync: Bool = false
    private var pendingRemoteResync: Bool = false
    private var clipboardTimer: Timer?
    private var clipboardSSETask: Task<Void, Never>?
    private var clipboardSSEConnected: Bool = false
    private var notesTimer: Timer?
    private var notesTickCounter: Int = 0
    private var notesSSETask: Task<Void, Never>?
    private var clipboardTickCounter: Int = 0
    private var isClipboardSyncing: Bool = false
    private var lastPasteboardChangeCount: Int = NSPasteboard.general.changeCount
    private var folderWatcher: RecursiveFolderWatcher?
    private var dirDebounceTask: Task<Void, Never>?
    private var appearanceObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var pathMonitor: NWPathMonitor?
    private var lastNetworkSignature: String = ""
    private var networkDdnsDebounceTask: Task<Void, Never>?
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

        self.wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.scheduleAutoDdnsRefresh(delayNs: 2_500_000_000)
            }
        }

        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let sig = path.status == .satisfied
                ? "up:" + path.availableInterfaces.map { "\($0.name)-\($0.type)" }.sorted().joined(separator: ",")
                : "down"
            Task { @MainActor in
                guard let self else { return }
                let prev = self.lastNetworkSignature
                self.lastNetworkSignature = sig
                if !prev.isEmpty && prev != sig && path.status == .satisfied {
                    self.scheduleAutoDdnsRefresh(delayNs: 2_500_000_000)
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.gravity.nexus.netpath"))
        self.pathMonitor = monitor

        Task {
            await self.refreshLocalScan()
            await self.refreshBackendAndNetworkStatus()
            if self.config.autoStartBackend && !self.backendRunning {
                await self.startLocalBackend()
            }
            self.restartBackgroundWatchers()
            self.restartClipboardWatcher()
            self.restartNotesWatcher()
            if self.config.enabled && !self.config.rootDir.isEmpty {
                await self.syncNow()
            }
            if self.extensions.clipboard.enabled {
                await self.syncClipboardNow(pushCurrent: false)
            }
            if self.extensions.notes.enabled {
                await self.syncNotesNow()
            }
            if self.networkConfig.publicAccess.enabled && self.networkConfig.publicAccess.ddns.enabled {
                self.scheduleAutoDdnsRefresh(delayNs: 1_500_000_000)
            }
        }
    }

    deinit {
        timer?.invalidate()
        filesSSETask?.cancel()
        remoteDebounceTask?.cancel()
        clipboardTimer?.invalidate()
        clipboardSSETask?.cancel()
        notesTimer?.invalidate()
        notesSSETask?.cancel()
        networkDdnsDebounceTask?.cancel()
        pathMonitor?.cancel()
        dirDebounceTask?.cancel()
        folderWatcher?.stop()
        if let appearanceObserver {
            DistributedNotificationCenter.default().removeObserver(appearanceObserver)
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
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
        self.localDirectories = WorkspaceBrowser.listLocalDirectories(rootDir: self.config.rootDir)
    }

    public func syncNow() async {
        guard !isSyncing else {
            pendingLocalResync = true
            return
        }
        if config.rootDir.isEmpty {
            statusMessage = "请先在「目录与连接」选择本地同步文件夹"
            statusIsError = true
            return
        }
        isSyncing = true
        statusIsError = false
        statusMessage = "正在同步…"
        var shouldResync = false
        defer {
            isSyncing = false
            if shouldResync {
                Task { @MainActor [weak self] in
                    await self?.syncNow()
                }
            }
        }

        pendingLocalResync = false
        pendingRemoteResync = false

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
        self.localDirectories = WorkspaceBrowser.listLocalDirectories(rootDir: self.config.rootDir)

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

        if pendingLocalResync || pendingRemoteResync {
            pendingLocalResync = false
            pendingRemoteResync = false
            shouldResync = true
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

    // MARK: - Finder Workspace Actions

    public func createWorkspaceFolder(named rawName: String) async {
        guard !config.rootDir.isEmpty else {
            statusIsError = true
            statusMessage = "请先绑定同步目录"
            return
        }
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "")
            .replacingOccurrences(of: "\\", with: "")
        guard !trimmed.isEmpty, trimmed != ".", trimmed != ".." else {
            statusIsError = true
            statusMessage = "请输入合法的文件夹名称"
            return
        }
        let rel = currentWorkspaceDir.isEmpty ? trimmed : "\(currentWorkspaceDir)/\(trimmed)"
        let targetURL = URL(fileURLWithPath: config.rootDir, isDirectory: true).appendingPathComponent(rel, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: targetURL, withIntermediateDirectories: true)
            statusIsError = false
            statusMessage = "已新建文件夹「\(trimmed)」"
            await refreshLocalScan()
        } catch {
            statusIsError = true
            statusMessage = "新建文件夹失败：\(error.localizedDescription)"
        }
    }

    public func importFilesIntoWorkspace(immediatelySync: Bool = false) async {
        guard !config.rootDir.isEmpty else {
            statusIsError = true
            statusMessage = "请先在设置中绑定本地同步文件夹"
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = immediatelySync ? "上传到当前目录" : "导入到当前目录"
        panel.message = "选择要添加到 Gravity Nexus 工作区的文件"
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }

        let baseDirURL = targetDirectoryURL()
        try? FileManager.default.createDirectory(at: baseDirURL, withIntermediateDirectories: true)

        var imported = 0
        for srcURL in panel.urls {
            let uniqueName = uniqueFileName(in: baseDirURL, preferred: srcURL.lastPathComponent)
            let destURL = baseDirURL.appendingPathComponent(uniqueName)
            do {
                try FileManager.default.copyItem(at: srcURL, to: destURL)
                imported += 1
            } catch {
                statusIsError = true
                statusMessage = "导入「\(srcURL.lastPathComponent)」失败：\(error.localizedDescription)"
            }
        }
        guard imported > 0 else { return }
        statusIsError = false
        statusMessage = "已添加 \(imported) 个文件到\(currentWorkspaceDir.isEmpty ? "根目录" : currentWorkspaceDir)"
        await refreshLocalScan()
        if immediatelySync || config.enabled {
            await syncNow()
        }
    }

    public func copyWorkspaceFile(_ node: WorkspaceNode) {
        guard !node.isFolder else { return }
        copiedWorkspaceFile = FileClipboardPayload(
            relPath: node.relPath,
            name: node.name,
            fileId: node.fileId,
            isRemoteOnly: node.syncStatus == .remoteOnly,
            size: node.size,
            sha256: node.sha256
        )
        statusIsError = false
        statusMessage = "已复制「\(node.name)」，切换目录后右键或点「+」即可粘贴"
    }

    public func pasteCopiedWorkspaceFile() async {
        guard let item = copiedWorkspaceFile, !config.rootDir.isEmpty else { return }
        let destDirURL = targetDirectoryURL()
        try? FileManager.default.createDirectory(at: destDirURL, withIntermediateDirectories: true)
        let uniqueName = uniqueFileName(in: destDirURL, preferred: item.name)
        let destURL = destDirURL.appendingPathComponent(uniqueName)

        let rootURL = URL(fileURLWithPath: config.rootDir, isDirectory: true)
        let srcLocalURL = rootURL.appendingPathComponent(item.relPath)
        do {
            if FileManager.default.fileExists(atPath: srcLocalURL.path) {
                try FileManager.default.copyItem(at: srcLocalURL, to: destURL)
            } else if !item.fileId.isEmpty {
                let client = StorageClient(baseURL: config.serverURL, token: config.serverToken, stateStore: store)
                let res = try await client.download(id: item.fileId)
                try res.data.write(to: destURL, options: .atomic)
            } else {
                statusIsError = true
                statusMessage = "源文件已不在本地，无法粘贴"
                return
            }
            statusIsError = false
            statusMessage = "已粘贴为「\(uniqueName)」"
            await refreshLocalScan()
            if config.enabled {
                await syncNow()
            }
        } catch {
            statusIsError = true
            statusMessage = "粘贴失败：\(error.localizedDescription)"
        }
    }

    public func openWorkspaceNode(_ node: WorkspaceNode) async {
        if node.isFolder {
            currentWorkspaceDir = node.relPath
            return
        }
        guard !config.rootDir.isEmpty else { return }
        let rootURL = URL(fileURLWithPath: config.rootDir, isDirectory: true)
        let localURL = rootURL.appendingPathComponent(node.relPath)
        if FileManager.default.fileExists(atPath: localURL.path) {
            NSWorkspace.shared.open(localURL)
            return
        }
        if await downloadWorkspaceNode(node) {
            if FileManager.default.fileExists(atPath: localURL.path) {
                NSWorkspace.shared.open(localURL)
            }
        }
    }

    @discardableResult
    public func downloadWorkspaceNode(_ node: WorkspaceNode) async -> Bool {
        guard !node.isFolder, !node.fileId.isEmpty, !config.rootDir.isEmpty else { return false }
        let client = StorageClient(baseURL: config.serverURL, token: config.serverToken, stateStore: store)
        do {
            let res = try await client.download(id: node.fileId)
            let targetURL = URL(fileURLWithPath: config.rootDir, isDirectory: true).appendingPathComponent(node.relPath)
            try FileManager.default.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try res.data.write(to: targetURL, options: .atomic)
            store.update { state in
                state.baselines.removeAll(where: { $0.relPath == node.relPath })
                state.baselines.append(FileSyncBaseline(
                    relPath: node.relPath,
                    fileId: node.fileId,
                    rev: res.rev,
                    sha256: res.sha256,
                    size: Int64(res.data.count),
                    syncedAt: ISO8601DateFormatter().string(from: Date())
                ))
            }
            statusIsError = false
            statusMessage = "已下载「\(node.name)」到本地"
            await refreshLocalScan()
            return true
        } catch {
            statusIsError = true
            statusMessage = "下载失败：\(error.localizedDescription)"
            return false
        }
    }

    public func deleteWorkspaceNode(_ node: WorkspaceNode) async {
        guard !config.rootDir.isEmpty else { return }
        let rootURL = URL(fileURLWithPath: config.rootDir, isDirectory: true)
        let localURL = rootURL.appendingPathComponent(node.relPath)
        do {
            if node.syncStatus == .remoteOnly, !node.fileId.isEmpty {
                let client = StorageClient(baseURL: config.serverURL, token: config.serverToken, stateStore: store)
                try await client.remove(id: node.fileId)
                lastRemoteSnapshot.removeAll(where: { $0.id == node.fileId })
            }
            if FileManager.default.fileExists(atPath: localURL.path) {
                try FileManager.default.removeItem(at: localURL)
            }
            if currentWorkspaceDir == node.relPath || currentWorkspaceDir.hasPrefix("\(node.relPath)/") {
                currentWorkspaceDir = WorkspaceBrowser.parentDir(of: node.relPath)
            }
            statusIsError = false
            statusMessage = "已删除「\(node.name)」"
            await refreshLocalScan()
            if config.enabled && node.syncStatus != .remoteOnly {
                await syncNow()
            }
        } catch {
            statusIsError = true
            statusMessage = "删除失败：\(error.localizedDescription)"
        }
    }

    public func loadVersions(for node: WorkspaceNode) async {
        guard !node.isFolder, !node.fileId.isEmpty else { return }
        versionTarget = node
        versionItems = []
        versionLoading = true
        defer { versionLoading = false }

        let client = StorageClient(baseURL: config.serverURL, token: config.serverToken, stateStore: store)
        do {
            let list = try await client.listVersions(id: node.fileId)
            versionItems = list.sorted(by: { $0.rev > $1.rev })
        } catch {
            statusIsError = true
            statusMessage = "加载历史版本失败：\(error.localizedDescription)"
        }
    }

    public func downloadHistoricalVersion(node: WorkspaceNode, version: VersionMeta) async {
        guard !node.fileId.isEmpty else { return }
        let client = StorageClient(baseURL: config.serverURL, token: config.serverToken, stateStore: store)
        do {
            let res = try await client.downloadVersion(id: node.fileId, rev: version.rev)
            let panel = NSSavePanel()
            let nsName = node.name as NSString
            let stem = nsName.deletingPathExtension
            let ext = nsName.pathExtension
            panel.nameFieldStringValue = ext.isEmpty ? "\(stem)_v\(version.rev)" : "\(stem)_v\(version.rev).\(ext)"
            if !config.rootDir.isEmpty {
                panel.directoryURL = targetDirectoryURL()
            }
            if panel.runModal() == .OK, let dest = panel.url {
                try res.data.write(to: dest, options: .atomic)
                statusIsError = false
                statusMessage = "已导出历史版本 v\(version.rev) 到「\(dest.lastPathComponent)」"
                await refreshLocalScan()
            }
        } catch {
            statusIsError = true
            statusMessage = "下载历史版本失败：\(error.localizedDescription)"
        }
    }

    private func targetDirectoryURL() -> URL {
        let root = URL(fileURLWithPath: config.rootDir, isDirectory: true)
        let norm = PathSafety.normalizeRelPath(currentWorkspaceDir)
        return norm.isEmpty ? root : root.appendingPathComponent(norm, isDirectory: true)
    }

    private func uniqueFileName(in dirURL: URL, preferred: String) -> String {
        let clean = preferred.replacingOccurrences(of: "/", with: "_")
        let nsName = clean as NSString
        let stem = nsName.deletingPathExtension
        let ext = nsName.pathExtension
        var candidate = clean
        var idx = 1
        while FileManager.default.fileExists(atPath: dirURL.appendingPathComponent(candidate).path) {
            candidate = ext.isEmpty ? "\(stem) (\(idx))" : "\(stem) (\(idx)).\(ext)"
            idx += 1
        }
        return candidate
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
        restartNotesWatcher()
        statusIsError = false
        statusMessage = "连接与账号设置已保存"
        Task {
            await clipboardCoordinator.resetTracking()
            if extensions.clipboard.enabled {
                await syncClipboardNow(pushCurrent: false)
            }
            if extensions.notes.enabled {
                await syncNotesNow()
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
        restartNotesWatcher()
        connectionStatus = ""
        statusIsError = false
        statusMessage = "已重置服务端凭证与断点会话缓存"
    }

    // MARK: - Extensions (Clipboard & Notes)

    public func updateExtensions(_ mutate: (inout SyncExtensionsConfig) -> Void) {
        let wasClipboardEnabled = extensions.clipboard.enabled
        let prevNotes = extensions.notes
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
        if extensions.notes != prevNotes {
            let needRestart = (extensions.notes.enabled != prevNotes.enabled)
            if needRestart {
                restartNotesWatcher()
            }
            if extensions.notes.enabled {
                Task {
                    await self.syncNotesNow()
                }
            } else {
                notesSSEConnected = false
                notesStatus = "笔记同步已关闭"
                notesIsError = false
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
                clipboardStatus = res.deduplicated ? "云端已是最新相同文本" : "已推送到跨端剪贴板"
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
                ? "实时推送已连接"
                : "已连接跨端剪贴板"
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
        t.tolerance = 0.5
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
                    clipboardStatus = res.deduplicated ? "已与云端同步" : "已自动上传本机剪贴板"
                }
            } catch {
                clipboardIsError = true
                clipboardStatus = "自动上传失败：\(error.localizedDescription)"
            }
            isClipboardSyncing = false
            return
        }

        // SSE 实时通道在线时不进行周期性 GET /clipboard 空轮询；仅在 SSE 断线重连期间以 ~30s 兜底对账
        if !clipboardSSEConnected && clipboardTickCounter % 25 == 0 {
            isClipboardSyncing = true
            let client = StorageClient(baseURL: config.serverURL, token: config.serverToken)
            await pullClipboardInternal(client: client)
            isClipboardSyncing = false
        }
    }

    // MARK: - Notes Sync (GNX ↔ Local Markdown ↔ Optional Apple Notes)

    public func restartNotesWatcher() {
        notesTimer?.invalidate()
        notesTimer = nil
        notesTickCounter = 0
        notesSSETask?.cancel()
        notesSSETask = nil
        notesSSEConnected = false

        guard extensions.notes.enabled else { return }

        let t = Timer(timeInterval: 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.notesTickCounter += 1
                // SSE 实时在线时降低定时对账频率（每 4 次 ≈ 2 分钟兜底一次）；离线时每 30s 对账
                if self.notesSSEConnected && self.notesTickCounter % 4 != 0 {
                    return
                }
                await self.syncNotesNow()
            }
        }
        t.tolerance = 6.0
        RunLoop.main.add(t, forMode: .common)
        notesTimer = t

        startNotesSSELoop()
    }

    private func startNotesSSELoop() {
        notesSSETask?.cancel()
        notesSSEConnected = false
        guard extensions.notes.enabled else { return }

        notesSSETask = Task { [weak self] in
            var backoffSec: UInt64 = 2
            while !Task.isCancelled {
                guard let self else { return }
                let enabled = self.extensions.notes.enabled
                let baseURL = self.config.serverURL
                let token = self.config.serverToken
                if !enabled || baseURL.isEmpty {
                    return
                }
                do {
                    let stream = StorageClient.streamNoteEvents(baseURL: baseURL, token: token)
                    for try await event in stream {
                        if Task.isCancelled { break }
                        self.notesSSEConnected = true
                        backoffSec = 2
                        await self.handleNoteStreamEvent(event)
                    }
                } catch {
                    if Task.isCancelled { return }
                }
                self.notesSSEConnected = false
                try? await Task.sleep(nanoseconds: backoffSec * 1_000_000_000)
                backoffSec = min(30, backoffSec * 2)
            }
        }
    }

    private func handleNoteStreamEvent(_ event: NoteStreamEvent) async {
        switch event {
        case .snapshot(let payload):
            self.notesList = payload.notes.filter { !$0.deleted }
        case .upsert(_, let note):
            if let idx = notesList.firstIndex(where: { $0.id == note.id }) {
                notesList[idx] = note
            } else {
                notesList.insert(note, at: 0)
            }
        case .delete(_, let note):
            notesList.removeAll { $0.id == note.id }
        }
        if extensions.notes.enabled && (extensions.notes.syncMacNotes || extensions.notes.syncAppleNotes) {
            await syncNotesNow()
        }
    }

    public func syncNotesNow() async {
        guard extensions.notes.enabled, !isNotesSyncing else { return }
        isNotesSyncing = true
        defer { isNotesSyncing = false }

        let client = StorageClient(baseURL: config.serverURL, token: config.serverToken)
        do {
            let summary = try await notesCoordinator.syncAll(
                config: extensions.notes,
                deviceLabel: config.deviceLabel,
                client: client
            )
            notesList = summary.notes
            if !summary.warning.isEmpty {
                notesIsError = true
                notesStatus = summary.warning
            } else {
                notesIsError = false
                var parts: [String] = ["已同步 \(summary.notes.count) 条笔记"]
                if summary.uploaded > 0 { parts.append("上传 \(summary.uploaded)") }
                if summary.downloaded > 0 { parts.append("拉取 \(summary.downloaded)") }
                if summary.conflictsPreserved > 0 { parts.append("保留冲突 \(summary.conflictsPreserved)") }
                if summary.appleSynced > 0 { parts.append("Apple 备忘录 \(summary.appleSynced)") }
                notesStatus = parts.joined(separator: " · ")
            }
        } catch {
            notesIsError = true
            notesStatus = "笔记同步失败：\(error.localizedDescription)"
        }
    }

    public func pickNotesDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "设为笔记目录"
        panel.message = "请选择 Mac 本地存储 Markdown 笔记（.md）的文件夹"
        if panel.runModal() == .OK, let url = panel.url {
            updateExtensions { $0.notes.notesDirectoryPath = url.path }
        }
    }

    public func openNotesDirectoryInFinder() {
        let dirPath = extensions.notes.effectiveNotesDirectoryPath()
        let url = URL(fileURLWithPath: dirPath, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    public func createQuickNoteFromMac(title: String, content: String) async {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBody = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty || !cleanBody.isEmpty else { return }

        let client = StorageClient(baseURL: config.serverURL, token: config.serverToken)
        do {
            _ = try await client.upsertNote(
                title: cleanTitle.isEmpty ? "Mac 快速笔记" : cleanTitle,
                kind: "markdown",
                content: content,
                sourceApp: "mac_md",
                sourceDevice: config.deviceLabel
            )
            notesIsError = false
            await syncNotesNow()
        } catch {
            notesIsError = true
            notesStatus = "新建笔记失败：\(error.localizedDescription)"
        }
    }

    public func copyNoteToPasteboard(_ note: GnxNoteRecord) {
        let text = note.kind == "board"
            ? NotesFormatHelpers.formatBoardOutlineMarkdown(note: note)
            : NotesFormatHelpers.formatMarkdownFile(title: note.title, content: note.content)
        writePasteboardText(text)
        notesIsError = false
        notesStatus = note.kind == "board"
            ? "已复制画板「\(note.title)」大纲到剪贴板"
            : "已复制「\(note.title)」到剪贴板"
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

    public func selectWallpaper(_ uri: String, isDark: Bool? = nil) {
        store.update { state in
            state.theme.wallpaperUri = uri
            if let isDark {
                state.theme.wallpaperIsDark = isDark
            } else if let preset = GNXTheme.wallpaperPreset(id: uri) {
                state.theme.wallpaperIsDark = preset.isDark
            } else if uri.isEmpty {
                state.theme.wallpaperIsDark = false
            }
        }
        theme = store.load().theme
    }

    public func setWallpaperScrim(_ pct: Int) {
        store.update { state in
            state.theme.wallpaperScrim = max(0, min(80, pct))
        }
        theme = store.load().theme
    }

    public func setWallpaperBlur(_ radius: Int) {
        store.update { state in
            state.theme.wallpaperBlur = max(0, min(28, radius))
        }
        theme = store.load().theme
    }

    public func pickCustomWallpaper() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.prompt = "设为背景壁纸"
        panel.message = "选择一张桌面/照片图片作为 GNX Sync 自定义背景"
        guard panel.runModal() == .OK, let srcURL = panel.url else { return }

        let dir = SyncStateStore.defaultStateDirectory().appendingPathComponent("wallpapers", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let existing = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for item in existing {
                try? FileManager.default.removeItem(at: item)
            }
        }
        let ext = srcURL.pathExtension.isEmpty ? "png" : srcURL.pathExtension
        let destURL = dir.appendingPathComponent("gnx_wallpaper_\(Int(Date().timeIntervalSince1970)).\(ext)")
        do {
            try FileManager.default.copyItem(at: srcURL, to: destURL)
            let isDark = Self.estimateImageIsDark(at: destURL)
            selectWallpaper(destURL.path, isDark: isDark)
            statusIsError = false
            statusMessage = "已应用自定义背景壁纸"
        } catch {
            statusIsError = true
            statusMessage = "导入壁纸失败：\(error.localizedDescription)"
        }
    }

    private static func estimateImageIsDark(at url: URL) -> Bool {
        guard let image = NSImage(contentsOf: url),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return false
        }
        let width = 16
        let height = 16
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return false
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        var lumaSum = 0.0
        var count = 0.0
        for i in stride(from: 0, to: pixels.count - 3, by: 4) {
            if pixels[i + 3] > 16 {
                lumaSum += 0.299 * Double(pixels[i]) + 0.587 * Double(pixels[i + 1]) + 0.114 * Double(pixels[i + 2])
                count += 1
            }
        }
        let avg = count > 0 ? lumaSum / count : 180.0
        return avg < 142.0
    }

    // MARK: - Watchers

    public func restartBackgroundWatchers() {
        timer?.invalidate()
        timer = nil
        filesSSETask?.cancel()
        filesSSETask = nil
        filesSSEConnected = false
        remoteDebounceTask?.cancel()
        remoteDebounceTask = nil
        dirDebounceTask?.cancel()
        dirDebounceTask = nil
        folderWatcher?.stop()
        folderWatcher = nil

        guard config.enabled, !config.rootDir.isEmpty else { return }

        scheduleFolderSafetyTimer(sseConnected: false)

        let watcher = RecursiveFolderWatcher(rootPath: config.rootDir, latencySec: 0.6) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.isSyncing {
                    self.pendingLocalResync = true
                    return
                }
                self.dirDebounceTask?.cancel()
                self.dirDebounceTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    guard !Task.isCancelled, let self else { return }
                    guard self.config.enabled else { return }
                    await self.syncNow()
                }
            }
        }
        if watcher.start() {
            folderWatcher = watcher
        }

        startFilesSSELoop()
    }

    private func scheduleFolderSafetyTimer(sseConnected: Bool) {
        timer?.invalidate()
        timer = nil
        guard config.enabled, !config.rootDir.isEmpty else { return }

        // SSE 实时通道在线时放宽到 5 分钟低功耗兜底对账；断线时恢复用户配置的轮询间隔
        let baseInterval = TimeInterval(max(5, config.autoSyncIntervalSec))
        let interval = sseConnected ? max(300.0, baseInterval) : baseInterval
        let folderTimer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.syncNow()
            }
        }
        folderTimer.tolerance = max(2.0, interval * 0.2)
        RunLoop.main.add(folderTimer, forMode: .common)
        timer = folderTimer
    }

    private func startFilesSSELoop() {
        filesSSETask?.cancel()
        filesSSEConnected = false
        guard config.enabled, !config.rootDir.isEmpty else { return }

        filesSSETask = Task { [weak self] in
            var backoffSec: UInt64 = 2
            while !Task.isCancelled {
                guard let self else { return }
                let enabled = self.config.enabled
                let baseURL = self.config.serverURL
                let token = self.config.serverToken
                if !enabled || self.config.rootDir.isEmpty || baseURL.isEmpty {
                    return
                }

                do {
                    let stream = StorageClient.streamFileEvents(baseURL: baseURL, token: token)
                    for try await event in stream {
                        if Task.isCancelled { break }
                        if !self.filesSSEConnected {
                            self.filesSSEConnected = true
                            self.scheduleFolderSafetyTimer(sseConnected: true)
                        }
                        backoffSec = 2
                        self.handleFileStreamEvent(event)
                    }
                } catch {
                    if Task.isCancelled { return }
                }

                if self.filesSSEConnected {
                    self.filesSSEConnected = false
                    self.scheduleFolderSafetyTimer(sseConnected: false)
                }
                try? await Task.sleep(nanoseconds: backoffSec * 1_000_000_000)
                backoffSec = min(30, backoffSec * 2)
            }
        }
    }

    private func handleFileStreamEvent(_ event: FileStreamEvent) {
        guard config.enabled else { return }
        switch event {
        case .snapshot:
            // 连接建立时启动已执行过一次 syncNow；仅在重连场景下按需温和对账（跳过已有同步）
            return
        case .changed(let ev):
            // 自回环过滤：本端刚上传/更新/删除过且已在 lastRemoteSnapshot 对齐时直接忽略
            if ev.action == "delete" {
                if !lastRemoteSnapshot.contains(where: { $0.id == ev.id }) {
                    return
                }
            } else if let existing = lastRemoteSnapshot.first(where: { $0.id == ev.id }),
                      let rev = ev.rev,
                      existing.rev == rev {
                return
            }

            if isSyncing {
                pendingRemoteResync = true
                return
            }
            remoteDebounceTask?.cancel()
            remoteDebounceTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, let self else { return }
                guard self.config.enabled else { return }
                await self.syncNow()
            }
        }
    }

    // MARK: - Built-in Lucky & Local Backend Hosting

    public var backendStatusSummary: String {
        if !backendRunning {
            return "未启动"
        }
        if backendLaunchdLoaded {
            return "运行中 · 后台常驻"
        }
        if backendManagedByApp {
            return "运行中 · App 托管"
        }
        return "运行中 · 外部进程"
    }

    public var canStopOrRestartBackend: Bool {
        backendManagedByApp || backendLaunchdLoaded
    }

    public func refreshBackendAndNetworkStatus() async {
        let lanPort = networkConfig.lanPort
        let reachable = await backendManager.isLocalHealthReachable(port: lanPort)
        backendRunning = reachable
        backendManagedByApp = backendManager.isManagedByApp
        launchAgentInstalled = backendManager.isLaunchAgentInstalled
        backendLaunchdLoaded = backendManager.isLaunchAgentLoaded

        guard reachable else {
            networkRuntime = nil
            return
        }
        let localClient = StorageClient(baseURL: "http://127.0.0.1:\(lanPort)", token: config.serverToken)
        if let rt = try? await localClient.fetchNetworkStatus() {
            networkRuntime = rt
        }
    }

    public func setAutoStartBackend(_ enabled: Bool) {
        store.update { state in
            state.config.autoStartBackend = enabled
        }
        config = store.load().config
        if enabled && !backendRunning {
            Task { await startLocalBackend() }
        }
    }

    public func startLocalBackend() async {
        publicActionIsError = false
        publicActionStatus = "正在启动本机 server.js 服务…"
        do {
            try backendManager.startPreferred(networkStore: networkStore)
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

    public func restartLocalBackend() async {
        publicActionIsError = false
        publicActionStatus = "正在重启本机 server.js 服务…"
        do {
            try await backendManager.restartPreferred(networkStore: networkStore)
            try? await Task.sleep(nanoseconds: 450_000_000)
            await refreshBackendAndNetworkStatus()
            if backendRunning {
                publicActionStatus = "本机服务已重启（:\(networkConfig.lanPort)）"
                if extensions.clipboard.enabled {
                    restartClipboardWatcher()
                    await syncClipboardNow(pushCurrent: false)
                }
            } else {
                publicActionIsError = true
                publicActionStatus = backendManager.lastLogLine.isEmpty
                    ? "重启后未检测到端口监听，请检查日志"
                    : backendManager.lastLogLine
            }
        } catch {
            publicActionIsError = true
            publicActionStatus = error.localizedDescription
        }
    }

    public func stopLocalBackend() {
        backendManager.stopPreferred()
        backendManagedByApp = false
        backendLaunchdLoaded = false
        publicActionIsError = false
        publicActionStatus = "已停止本机 server.js 服务"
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
        // 保留已保存但界面留空的敏感字段与后台 DDNS 状态字段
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
        if next.publicAccess.ddns.extraDomains == nil {
            next.publicAccess.ddns.extraDomains = existing.publicAccess.ddns.extraDomains
        }
        if next.publicAccess.ddns.customIp4Url == nil {
            next.publicAccess.ddns.customIp4Url = existing.publicAccess.ddns.customIp4Url
        }
        if next.publicAccess.ddns.customIp6Url == nil {
            next.publicAccess.ddns.customIp6Url = existing.publicAccess.ddns.customIp6Url
        }
        if next.publicAccess.ddns.lastSyncedTarget == nil {
            next.publicAccess.ddns.lastSyncedTarget = existing.publicAccess.ddns.lastSyncedTarget
        }
        if next.publicAccess.ddns.lastDnsSyncAt == nil {
            next.publicAccess.ddns.lastDnsSyncAt = existing.publicAccess.ddns.lastDnsSyncAt
        }
        if next.publicAccess.ddns.lastPublicIpv4.isEmpty {
            next.publicAccess.ddns.lastPublicIpv4 = existing.publicAccess.ddns.lastPublicIpv4
        }
        if next.publicAccess.ddns.lastPublicIpv6.isEmpty {
            next.publicAccess.ddns.lastPublicIpv6 = existing.publicAccess.ddns.lastPublicIpv6
        }
        if next.publicAccess.ddns.lastUpdatedAt.isEmpty {
            next.publicAccess.ddns.lastUpdatedAt = existing.publicAccess.ddns.lastUpdatedAt
        }
        if next.publicAccess.ddns.lastStatus.isEmpty {
            next.publicAccess.ddns.lastStatus = existing.publicAccess.ddns.lastStatus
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

    private func scheduleAutoDdnsRefresh(delayNs: UInt64) {
        networkDdnsDebounceTask?.cancel()
        networkDdnsDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled, let self else { return }
            await self.refreshBackendAndNetworkStatus()
            guard self.backendRunning,
                  self.networkConfig.publicAccess.enabled,
                  self.networkConfig.publicAccess.ddns.enabled else { return }
            let localClient = StorageClient(baseURL: "http://127.0.0.1:\(self.networkConfig.lanPort)", token: self.config.serverToken)
            _ = try? await localClient.triggerDdnsNow(force: false)
            await self.refreshBackendAndNetworkStatus()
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

    public func copyLanPairingSummary() {
        let lanURL: String
        if let firstLan = networkRuntime?.lanUrls.first {
            lanURL = firstLan
        } else if !config.serverURL.hasPrefix("https://") {
            lanURL = config.serverURL
        } else {
            lanURL = "http://127.0.0.1:\(networkConfig.lanPort)"
        }
        let payload = """
        GNX 局域网服务端连接配置
        服务端地址: \(lanURL)
        访问令牌(Token): \(config.serverToken)
        """
        writePasteboardText(payload)
        publicActionIsError = false
        publicActionStatus = "已复制局域网配置（地址：\(lanURL)）"
        connectionStatus = "✓ 已复制局域网配置"
    }

    public func copyPublicPairingSummary() {
        let baseURL = networkConfig.publicAccess.publicBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseURL.isEmpty else {
            publicActionIsError = true
            publicActionStatus = "请先填写公网域名后再复制公网配置"
            return
        }
        let payload = """
        GNX 公网服务端连接配置
        服务端地址: \(baseURL)
        访问令牌(Token): \(config.serverToken)
        """
        writePasteboardText(payload)
        publicActionIsError = false
        publicActionStatus = "已复制公网配置（地址：\(baseURL)）"
    }

    public func copyPairingSummaryForPhone() {
        copyLanPairingSummary()
    }
}
