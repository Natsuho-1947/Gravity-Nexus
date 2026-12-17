import Foundation

public struct PersistedSyncState: Codable, Equatable, Sendable {
    public var config: SyncFolderConfig
    public var baselines: [FileSyncBaseline]
    public var outbox: [FileOutboxOp]
    public var conflicts: [FileConflictRecord]
    public var uploadSessions: [UploadSessionRecord]
    public var theme: ThemeConfig
    public var extensions: SyncExtensionsConfig

    public init(
        config: SyncFolderConfig = SyncFolderConfig(),
        baselines: [FileSyncBaseline] = [],
        outbox: [FileOutboxOp] = [],
        conflicts: [FileConflictRecord] = [],
        uploadSessions: [UploadSessionRecord] = [],
        theme: ThemeConfig = ThemeConfig(),
        extensions: SyncExtensionsConfig = SyncExtensionsConfig()
    ) {
        self.config = config
        self.baselines = baselines
        self.outbox = outbox
        self.conflicts = conflicts
        self.uploadSessions = uploadSessions
        self.theme = theme
        self.extensions = extensions
    }
}

/// 原子写穿透持久化仓库（对标 HarmonyOS 端 ReliableStore：写 tmp 文件后原子 rename）
public final class SyncStateStore: @unchecked Sendable {
    public let stateFileURL: URL
    private let lock = NSLock()
    private var cached: PersistedSyncState

    public static func defaultStateDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return appSupport.appendingPathComponent("GravityNexusSync", isDirectory: true)
    }

    public init(directoryURL: URL = SyncStateStore.defaultStateDirectory(), fileName: String = "gnx_mac_sync_state.json") {
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        self.stateFileURL = directoryURL.appendingPathComponent(fileName)
        self.cached = Self.readFromDisk(url: self.stateFileURL)
    }

    private static func readFromDisk(url: URL) -> PersistedSyncState {
        guard let data = try? Data(contentsOf: url) else {
            return PersistedSyncState()
        }
        if let decoded = try? JSONDecoder().decode(PersistedSyncState.self, from: data) {
            return decoded
        }
        return PersistedSyncState()
    }

    public func load() -> PersistedSyncState {
        lock.lock()
        defer { lock.unlock() }
        return cached
    }

    public func update(_ mutate: (inout PersistedSyncState) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        var next = cached
        mutate(&next)
        cached = next
        writeAtomic(next)
    }

    public func replace(_ next: PersistedSyncState) {
        lock.lock()
        defer { lock.unlock() }
        cached = next
        writeAtomic(next)
    }

    private func writeAtomic(_ state: PersistedSyncState) {
        let dir = stateFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(state) else { return }
        let tmp = dir.appendingPathComponent(stateFileURL.lastPathComponent + ".tmp")
        do {
            try data.write(to: tmp, options: .atomic)
            if FileManager.default.fileExists(atPath: stateFileURL.path) {
                _ = try FileManager.default.replaceItemAt(stateFileURL, withItemAt: tmp)
            } else {
                try FileManager.default.moveItem(at: tmp, to: stateFileURL)
            }
        } catch {
            try? FileManager.default.removeItem(at: tmp)
        }
    }
}
