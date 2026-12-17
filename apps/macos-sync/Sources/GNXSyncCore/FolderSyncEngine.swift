import Foundation

public struct LocalScanResult: Sendable {
    public var files: [LocalFileEntry]
    public var skippedEmpty: [String]

    public init(files: [LocalFileEntry] = [], skippedEmpty: [String] = []) {
        self.files = files
        self.skippedEmpty = skippedEmpty
    }
}

public struct WorkspaceInspection: Equatable, Sendable {
    public var syncedRows: [WorkspaceSyncRow]
    public var unsyncedRows: [WorkspaceSyncRow]
    public var conflictRows: [WorkspaceSyncRow]
    public var remoteOnlyRows: [WorkspaceSyncRow]

    public init(
        syncedRows: [WorkspaceSyncRow] = [],
        unsyncedRows: [WorkspaceSyncRow] = [],
        conflictRows: [WorkspaceSyncRow] = [],
        remoteOnlyRows: [WorkspaceSyncRow] = []
    ) {
        self.syncedRows = syncedRows
        self.unsyncedRows = unsyncedRows
        self.conflictRows = conflictRows
        self.remoteOnlyRows = remoteOnlyRows
    }

    public var totalCount: Int {
        syncedRows.count + unsyncedRows.count + conflictRows.count + remoteOnlyRows.count
    }
}

/// Mac 端指定文件夹四向同步引擎：与 HarmonyOS FolderSyncEngine 遵循同一冲突裁决与幂等语义
public actor FolderSyncEngine {
    public let store: SyncStateStore
    private let transportFactory: @Sendable (SyncFolderConfig) -> StorageTransport
    private var inFlight: Task<FolderSyncSummary, Never>?

    public init(
        store: SyncStateStore,
        transportFactory: (@Sendable (SyncFolderConfig) -> StorageTransport)? = nil
    ) {
        self.store = store
        self.transportFactory = transportFactory ?? { cfg in
            URLSessionStorageTransport(baseURL: cfg.serverURL, token: cfg.serverToken)
        }
    }

    private func makeClient(config: SyncFolderConfig) -> StorageClient {
        StorageClient(transport: transportFactory(config), stateStore: store)
    }

    // MARK: - Local Directory Scanner

    public func scanLocalDirectory(rootDir: String) -> LocalScanResult {
        let trimmed = rootDir.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return LocalScanResult() }
        let rootURL = URL(fileURLWithPath: trimmed, isDirectory: true).standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: rootURL.path, isDirectory: &isDir), isDir.boolValue else {
            return LocalScanResult()
        }

        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants]
        ) else {
            return LocalScanResult()
        }

        var entries: [LocalFileEntry] = []
        var skipped: [String] = []
        let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"

        for case let fileURL as URL in enumerator {
            let name = fileURL.lastPathComponent
            if name == ".DS_Store" || name == ".AppleDouble" || name.hasPrefix("._") || name.hasSuffix(".gnxtmp") || name == ".git" {
                if let vals = try? fileURL.resourceValues(forKeys: [.isDirectoryKey]), vals.isDirectory == true {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard let vals = try? fileURL.resourceValues(forKeys: Set(keys)),
                  vals.isRegularFile == true,
                  vals.isSymbolicLink != true else {
                continue
            }
            let stdPath = fileURL.standardizedFileURL.path
            guard stdPath.hasPrefix(rootPrefix) else { continue }
            let rawRel = String(stdPath.dropFirst(rootPrefix.count))
            let relPath = PathSafety.normalizeRelPath(rawRel)
            guard !relPath.isEmpty else { continue }

            let size = Int64(vals.fileSize ?? 0)
            if size <= 0 {
                skipped.append(relPath)
                continue
            }
            guard let sha = try? PathSafety.sha256Hex(fileURL: fileURL) else {
                continue
            }
            entries.append(LocalFileEntry(
                relPath: relPath,
                size: size,
                sha256: sha,
                modifiedAt: vals.contentModificationDate ?? Date()
            ))
        }

        entries.sort { $0.relPath < $1.relPath }
        return LocalScanResult(files: entries, skippedEmpty: skipped.sorted())
    }

    // MARK: - Outbox Scan & Coalescing

    @discardableResult
    public func scanAndEnqueue() -> (queued: Int, skippedEmpty: Int) {
        let state = store.load()
        let rootDir = state.config.rootDir
        let scan = scanLocalDirectory(rootDir: rootDir)

        var baselineMap: [String: FileSyncBaseline] = [:]
        for b in state.baselines {
            baselineMap[b.relPath] = b
        }
        let conflictPaths = Set(state.conflicts.map(\.relPath))
        var outbox = state.outbox

        var localMap: [String: LocalFileEntry] = [:]
        for e in scan.files {
            localMap[e.relPath] = e
        }

        for entry in scan.files {
            if conflictPaths.contains(entry.relPath) {
                continue
            }
            if let base = baselineMap[entry.relPath] {
                if base.sha256.lowercased() != entry.sha256.lowercased() {
                    let op = FileOutboxOp(
                        relPath: entry.relPath,
                        kind: .upsert,
                        fileId: base.fileId,
                        baseRev: base.rev,
                        localSha256: entry.sha256,
                        size: entry.size
                    )
                    outbox = Self.coalesce(outbox: outbox, incoming: op, hasBaseline: true)
                } else {
                    outbox.removeAll { $0.relPath == entry.relPath }
                }
            } else {
                let op = FileOutboxOp(
                    relPath: entry.relPath,
                    kind: .upsert,
                    fileId: "",
                    baseRev: -1,
                    localSha256: entry.sha256,
                    size: entry.size
                )
                outbox = Self.coalesce(outbox: outbox, incoming: op, hasBaseline: false)
            }
        }

        for base in state.baselines {
            if localMap[base.relPath] != nil || conflictPaths.contains(base.relPath) {
                continue
            }
            let op = FileOutboxOp(
                relPath: base.relPath,
                kind: .delete,
                fileId: base.fileId,
                baseRev: base.rev
            )
            outbox = Self.coalesce(outbox: outbox, incoming: op, hasBaseline: true)
        }

        outbox.removeAll { op in
            op.kind == .upsert && localMap[op.relPath] == nil && baselineMap[op.relPath] == nil
        }

        store.update { next in
            next.outbox = outbox
        }
        return (outbox.count, scan.skippedEmpty.count)
    }

    public static func coalesce(
        outbox: [FileOutboxOp],
        incoming: FileOutboxOp,
        hasBaseline: Bool
    ) -> [FileOutboxOp] {
        var next: [FileOutboxOp] = []
        var replaced = false
        for cur in outbox {
            if cur.relPath != incoming.relPath {
                next.append(cur)
                continue
            }
            if !hasBaseline && cur.kind == .upsert && incoming.kind == .delete {
                replaced = true
                continue
            }
            var merged = FileOutboxOp(
                opId: incoming.opId,
                relPath: incoming.relPath,
                kind: incoming.kind,
                fileId: cur.fileId.isEmpty ? incoming.fileId : cur.fileId,
                baseRev: cur.baseRev > 0 ? cur.baseRev : incoming.baseRev,
                localSha256: incoming.localSha256,
                size: incoming.size,
                createdAt: cur.createdAt.isEmpty ? incoming.createdAt : cur.createdAt,
                attempts: 0,
                lastError: ""
            )
            merged.attempts = 0
            next.append(merged)
            replaced = true
        }
        if !replaced && (hasBaseline || incoming.kind == .upsert) {
            next.append(incoming)
        }
        return next
    }

    // MARK: - Sync Cycle

    public func syncNow() async -> FolderSyncSummary {
        if let active = inFlight {
            return await active.value
        }
        let task = Task { await self.performSync() }
        inFlight = task
        let result = await task.value
        inFlight = nil
        return result
    }

    private func performSync() async -> FolderSyncSummary {
        var summary = FolderSyncSummary()
        let initialState = store.load()
        let cfg = initialState.config
        guard cfg.enabled, !cfg.rootDir.isEmpty else {
            summary.enabled = false
            summary.queued = initialState.outbox.count
            summary.conflicts = initialState.conflicts.count
            return summary
        }
        summary.enabled = true

        let scanRes = scanAndEnqueue()
        summary.skippedEmpty = scanRes.skippedEmpty

        let client = makeClient(config: cfg)
        var remoteList: [FileMeta] = []
        do {
            remoteList = try await client.list()
        } catch {
            let curOutboxCount = store.load().outbox.count
            let curConflictCount = store.load().conflicts.count
            summary.offline = true
            summary.queued = curOutboxCount
            summary.conflicts = curConflictCount
            summary.error = error.localizedDescription
            store.update { state in
                state.config.lastError = "离线（队列保留 \(curOutboxCount) 项）：\(error.localizedDescription)"
            }
            return summary
        }

        var remoteById = Self.indexById(remoteList)
        var remoteByPath = Self.indexByPath(remoteList)
        var baselineMap: [String: FileSyncBaseline] = [:]
        for b in store.load().baselines {
            baselineMap[b.relPath] = b
        }
        var conflicts = store.load().conflicts

        let outbox = store.load().outbox
        var remaining: [FileOutboxOp] = []
        var abortedOffline = false
        var remoteMutated = false

        // 1. 排空待上传/待删除队列
        for var op in outbox {
            if abortedOffline {
                remaining.append(op)
                continue
            }
            let remote = !op.fileId.isEmpty ? remoteById[op.fileId] : remoteByPath[op.relPath]
            let base = baselineMap[op.relPath]

            switch op.kind {
            case .upsert:
                if let remote, remote.sha256.lowercased() == op.localSha256.lowercased() {
                    baselineMap[op.relPath] = FileSyncBaseline(
                        relPath: op.relPath,
                        fileId: remote.id,
                        rev: remote.rev,
                        sha256: remote.sha256,
                        size: remote.size,
                        syncedAt: PathSafety.nowIso()
                    )
                    continue
                }
                if base != nil && remote == nil {
                    Self.upsertConflict(&conflicts, Self.makeConflict(
                        kind: .remoteDeleted,
                        relPath: op.relPath,
                        fileId: op.fileId,
                        localSha256: op.localSha256,
                        localSize: op.size,
                        remote: nil
                    ))
                    summary.conflictsAdded += 1
                    continue
                }
                if base == nil, let remote {
                    Self.upsertConflict(&conflicts, Self.makeConflict(
                        kind: .dualEdit,
                        relPath: op.relPath,
                        fileId: remote.id,
                        localSha256: op.localSha256,
                        localSize: op.size,
                        remote: remote
                    ))
                    summary.conflictsAdded += 1
                    continue
                }
                if let remote, op.baseRev > 0 && remote.rev != op.baseRev {
                    Self.upsertConflict(&conflicts, Self.makeConflict(
                        kind: .dualEdit,
                        relPath: op.relPath,
                        fileId: remote.id,
                        localSha256: op.localSha256,
                        localSize: op.size,
                        remote: remote
                    ))
                    summary.conflictsAdded += 1
                    continue
                }

                let fileURL = localFileURL(rootDir: cfg.rootDir, relPath: op.relPath)
                do {
                    let meta = try await client.uploadFileChunked(
                        fileURL: fileURL,
                        relPath: op.relPath,
                        fileId: op.fileId,
                        baseRev: op.baseRev
                    )
                    baselineMap[op.relPath] = FileSyncBaseline(
                        relPath: op.relPath,
                        fileId: meta.id,
                        rev: meta.rev,
                        sha256: meta.sha256,
                        size: meta.size,
                        syncedAt: PathSafety.nowIso()
                    )
                    remoteById[meta.id] = meta
                    remoteByPath[op.relPath] = meta
                    remoteMutated = true
                    summary.uploaded += 1
                } catch is UploadConflictError {
                    var latest = remote
                    if let fresh = try? await client.list() {
                        remoteById = Self.indexById(fresh)
                        remoteByPath = Self.indexByPath(fresh)
                        latest = !op.fileId.isEmpty ? remoteById[op.fileId] : remoteByPath[op.relPath]
                    }
                    Self.upsertConflict(&conflicts, Self.makeConflict(
                        kind: .dualEdit,
                        relPath: op.relPath,
                        fileId: latest?.id ?? op.fileId,
                        localSha256: op.localSha256,
                        localSize: op.size,
                        remote: latest
                    ))
                    summary.conflictsAdded += 1
                } catch {
                    op.attempts += 1
                    op.lastError = error.localizedDescription
                    remaining.append(op)
                    if Self.isNetworkError(error) {
                        abortedOffline = true
                        summary.offline = true
                    }
                    summary.error = error.localizedDescription
                }

            case .delete:
                guard let remote else {
                    baselineMap.removeValue(forKey: op.relPath)
                    continue
                }
                if op.baseRev > 0 && remote.rev != op.baseRev {
                    Self.upsertConflict(&conflicts, Self.makeConflict(
                        kind: .deleteConflict,
                        relPath: op.relPath,
                        fileId: remote.id,
                        localSha256: "",
                        localSize: 0,
                        remote: remote
                    ))
                    summary.conflictsAdded += 1
                    continue
                }
                do {
                    try await client.remove(id: remote.id)
                    baselineMap.removeValue(forKey: op.relPath)
                    remoteById.removeValue(forKey: remote.id)
                    remoteByPath.removeValue(forKey: op.relPath)
                    remoteMutated = true
                    summary.deletedRemote += 1
                } catch let apiErr as StorageApiError where apiErr.status == 404 {
                    baselineMap.removeValue(forKey: op.relPath)
                } catch {
                    op.attempts += 1
                    op.lastError = error.localizedDescription
                    remaining.append(op)
                    if Self.isNetworkError(error) {
                        abortedOffline = true
                        summary.offline = true
                    }
                    summary.error = error.localizedDescription
                }
            }
        }

        store.update { state in
            state.outbox = remaining
            state.conflicts = conflicts
            state.baselines = Self.sortedBaselines(from: baselineMap)
        }

        if abortedOffline {
            summary.queued = remaining.count
            summary.conflicts = conflicts.count
            store.update { state in
                state.config.lastError = "同步中断（待同步 \(remaining.count) 项）：\(summary.error)"
            }
            return summary
        }

        // 2. 下行同步：拉取远端新增/更新、安全清理远端已删副本
        if remoteMutated, let fresh = try? await client.list() {
            remoteById = Self.indexById(fresh)
            remoteByPath = Self.indexByPath(fresh)
        }

        let scanAfterUp = scanLocalDirectory(rootDir: cfg.rootDir)
        var localMap: [String: LocalFileEntry] = [:]
        for item in scanAfterUp.files {
            localMap[item.relPath] = item
        }
        let blockedPaths = Set(conflicts.map(\.relPath)).union(remaining.map(\.relPath))

        for (relPath, remote) in remoteByPath {
            if blockedPaths.contains(relPath) {
                continue
            }
            let base = baselineMap[relPath]
            let local = localMap[relPath]

            if local != nil && base == nil {
                if local?.sha256.lowercased() == remote.sha256.lowercased() {
                    baselineMap[relPath] = FileSyncBaseline(
                        relPath: relPath,
                        fileId: remote.id,
                        rev: remote.rev,
                        sha256: remote.sha256,
                        size: remote.size,
                        syncedAt: PathSafety.nowIso()
                    )
                } else if let local {
                    Self.upsertConflict(&conflicts, Self.makeConflict(
                        kind: .dualEdit,
                        relPath: relPath,
                        fileId: remote.id,
                        localSha256: local.sha256,
                        localSize: local.size,
                        remote: remote
                    ))
                    summary.conflictsAdded += 1
                }
                continue
            }

            let needDownload = (local == nil && base == nil)
                || (local != nil && base != nil
                    && local?.sha256.lowercased() == base?.sha256.lowercased()
                    && (remote.rev != base?.rev || remote.sha256.lowercased() != base?.sha256.lowercased()))

            if needDownload {
                do {
                    let dl = try await client.download(id: remote.id)
                    try writeBytesAtomic(rootDir: cfg.rootDir, relPath: relPath, data: dl.data)
                    baselineMap[relPath] = FileSyncBaseline(
                        relPath: relPath,
                        fileId: remote.id,
                        rev: remote.rev,
                        sha256: remote.sha256,
                        size: remote.size,
                        syncedAt: PathSafety.nowIso()
                    )
                    summary.downloaded += 1
                } catch {
                    if Self.isNetworkError(error) {
                        summary.offline = true
                    }
                    summary.error = error.localizedDescription
                }
            }
        }

        let baseSnapshot = Array(baselineMap.values)
        for b in baseSnapshot {
            if blockedPaths.contains(b.relPath) {
                continue
            }
            let stillRemote = !b.fileId.isEmpty ? remoteById[b.fileId] : remoteByPath[b.relPath]
            if stillRemote != nil {
                continue
            }
            if let local = localMap[b.relPath] {
                if local.sha256.lowercased() == b.sha256.lowercased() {
                    try? removeLocalFile(rootDir: cfg.rootDir, relPath: b.relPath)
                    baselineMap.removeValue(forKey: b.relPath)
                    summary.deletedLocal += 1
                }
            } else {
                baselineMap.removeValue(forKey: b.relPath)
            }
        }

        summary.queued = remaining.count
        summary.conflicts = conflicts.count

        store.update { state in
            state.baselines = Self.sortedBaselines(from: baselineMap)
            state.conflicts = conflicts
            state.config.lastSyncAt = PathSafety.nowIso()
            state.config.lastError = summary.error
        }
        return summary
    }

    // MARK: - Conflict Resolution

    public func resolveConflict(conflictId: String, action: ConflictResolutionAction) async throws -> FolderSyncSummary {
        let state = store.load()
        guard let target = state.conflicts.first(where: { $0.id == conflictId }) else {
            throw StorageApiError(status: 404, code: "NOT_FOUND", message: "冲突记录不存在或已处理")
        }
        let cfg = state.config
        guard !cfg.rootDir.isEmpty else {
            throw StorageApiError(status: 400, code: "NO_ROOT_DIR", message: "同步目录未配置")
        }

        let client = makeClient(config: cfg)
        var baselineMap: [String: FileSyncBaseline] = [:]
        for b in state.baselines {
            baselineMap[b.relPath] = b
        }
        var summary = FolderSyncSummary()
        summary.enabled = cfg.enabled

        if target.kind == .deleteConflict {
            if action == .keepLocal {
                let remoteList = try await client.list()
                let byId = Self.indexById(remoteList)
                let byPath = Self.indexByPath(remoteList)
                if let latest = !target.fileId.isEmpty ? byId[target.fileId] : byPath[target.relPath] {
                    try await client.remove(id: latest.id)
                    summary.deletedRemote += 1
                }
                baselineMap.removeValue(forKey: target.relPath)
            } else {
                let dl = try await client.download(id: target.fileId)
                try writeBytesAtomic(rootDir: cfg.rootDir, relPath: target.relPath, data: dl.data)
                let meta = await Self.findRemoteMeta(client: client, fileId: target.fileId, relPath: target.relPath, download: dl)
                baselineMap[target.relPath] = FileSyncBaseline(
                    relPath: target.relPath,
                    fileId: meta.id,
                    rev: meta.rev,
                    sha256: meta.sha256,
                    size: meta.size,
                    syncedAt: PathSafety.nowIso()
                )
                summary.downloaded += 1
            }
        } else if action == .saveCopy && target.kind == .dualEdit {
            let localURL = localFileURL(rootDir: cfg.rootDir, relPath: target.relPath)
            let localBytes = try Data(contentsOf: localURL)
            let copyPath = PathSafety.conflictCopyRelPath(target.relPath, tag: PathSafety.conflictTagFromIso(PathSafety.nowIso()))
            try writeBytesAtomic(rootDir: cfg.rootDir, relPath: copyPath, data: localBytes)

            let dl = try await client.download(id: target.fileId)
            try writeBytesAtomic(rootDir: cfg.rootDir, relPath: target.relPath, data: dl.data)
            let meta = await Self.findRemoteMeta(client: client, fileId: target.fileId, relPath: target.relPath, download: dl)
            baselineMap[target.relPath] = FileSyncBaseline(
                relPath: target.relPath,
                fileId: meta.id,
                rev: meta.rev,
                sha256: meta.sha256,
                size: meta.size,
                syncedAt: PathSafety.nowIso()
            )
            summary.downloaded += 1
        } else if action == .keepLocal {
            let remoteList = try await client.list()
            let byId = Self.indexById(remoteList)
            let byPath = Self.indexByPath(remoteList)
            let latest = !target.fileId.isEmpty ? byId[target.fileId] : byPath[target.relPath]
            let fileURL = localFileURL(rootDir: cfg.rootDir, relPath: target.relPath)
            let meta = try await client.uploadFileChunked(
                fileURL: fileURL,
                relPath: target.relPath,
                fileId: latest?.id ?? "",
                baseRev: latest?.rev ?? -1
            )
            baselineMap[target.relPath] = FileSyncBaseline(
                relPath: target.relPath,
                fileId: meta.id,
                rev: meta.rev,
                sha256: meta.sha256,
                size: meta.size,
                syncedAt: PathSafety.nowIso()
            )
            summary.uploaded += 1
        } else {
            if target.kind == .remoteDeleted {
                try? removeLocalFile(rootDir: cfg.rootDir, relPath: target.relPath)
                baselineMap.removeValue(forKey: target.relPath)
                summary.deletedLocal += 1
            } else {
                let dl = try await client.download(id: target.fileId)
                try writeBytesAtomic(rootDir: cfg.rootDir, relPath: target.relPath, data: dl.data)
                let meta = await Self.findRemoteMeta(client: client, fileId: target.fileId, relPath: target.relPath, download: dl)
                baselineMap[target.relPath] = FileSyncBaseline(
                    relPath: target.relPath,
                    fileId: meta.id,
                    rev: meta.rev,
                    sha256: meta.sha256,
                    size: meta.size,
                    syncedAt: PathSafety.nowIso()
                )
                summary.downloaded += 1
            }
        }

        store.update { next in
            next.baselines = Self.sortedBaselines(from: baselineMap)
            next.conflicts.removeAll { $0.id == conflictId }
            next.outbox.removeAll { $0.relPath == target.relPath }
        }
        return summary
    }

    // MARK: - Live Workspace Inspection (已同步 vs 本地未同步展示)

    public func inspectWorkspace(remoteSnapshot: [FileMeta] = []) -> WorkspaceInspection {
        let state = store.load()
        let scan = scanLocalDirectory(rootDir: state.config.rootDir)

        var baselineMap: [String: FileSyncBaseline] = [:]
        for b in state.baselines {
            baselineMap[b.relPath] = b
        }
        var outboxMap: [String: FileOutboxOp] = [:]
        for o in state.outbox {
            outboxMap[o.relPath] = o
        }
        var conflictMap: [String: FileConflictRecord] = [:]
        for c in state.conflicts {
            conflictMap[c.relPath] = c
        }
        let remoteByPath = Self.indexByPath(remoteSnapshot)

        var synced: [WorkspaceSyncRow] = []
        var unsynced: [WorkspaceSyncRow] = []
        var conflictRows: [WorkspaceSyncRow] = []
        var seenPaths: Set<String> = []

        for local in scan.files {
            seenPaths.insert(local.relPath)
            if let conflict = conflictMap[local.relPath] {
                conflictRows.append(WorkspaceSyncRow(
                    relPath: local.relPath,
                    state: .conflict,
                    fileId: conflict.fileId,
                    rev: conflict.remoteRev,
                    size: local.size,
                    sha256: local.sha256,
                    updatedAt: conflict.detectedAt,
                    detailNote: conflict.kind == .remoteDeleted ? "远端已删但本地有修改" : "本地与远端同时修改 (v\(conflict.remoteRev))",
                    conflictId: conflict.id
                ))
                continue
            }

            if let base = baselineMap[local.relPath], base.sha256.lowercased() == local.sha256.lowercased(), outboxMap[local.relPath] == nil {
                synced.append(WorkspaceSyncRow(
                    relPath: local.relPath,
                    state: .synced,
                    fileId: base.fileId,
                    rev: base.rev,
                    size: local.size,
                    sha256: local.sha256,
                    updatedAt: base.syncedAt,
                    detailNote: "已同步 · v\(base.rev)"
                ))
            } else {
                let op = outboxMap[local.relPath]
                let baseRev = baselineMap[local.relPath]?.rev ?? 0
                let note: String
                if let err = op?.lastError, !err.isEmpty {
                    note = "待重传 · \(err)"
                } else if baselineMap[local.relPath] != nil {
                    note = "本地有改动，待上传新版本"
                } else {
                    note = "本地新增文件，尚未同步到服务端"
                }
                unsynced.append(WorkspaceSyncRow(
                    relPath: local.relPath,
                    state: .unsyncedLocal,
                    fileId: baselineMap[local.relPath]?.fileId ?? "",
                    rev: baseRev,
                    size: local.size,
                    sha256: local.sha256,
                    updatedAt: op?.createdAt ?? "",
                    detailNote: note
                ))
            }
        }

        for emptyRel in scan.skippedEmpty {
            seenPaths.insert(emptyRel)
            unsynced.append(WorkspaceSyncRow(
                relPath: emptyRel,
                state: .skippedEmpty,
                detailNote: "0 字节空文件（协议暂跳过同步）"
            ))
        }

        for (relPath, conflict) in conflictMap where !seenPaths.contains(relPath) {
            seenPaths.insert(relPath)
            conflictRows.append(WorkspaceSyncRow(
                relPath: relPath,
                state: .conflict,
                fileId: conflict.fileId,
                rev: conflict.remoteRev,
                size: conflict.remoteSize,
                sha256: conflict.remoteSha256,
                updatedAt: conflict.detectedAt,
                detailNote: "本地已删除，但远端版本已更新 (v\(conflict.remoteRev))",
                conflictId: conflict.id
            ))
        }

        for (relPath, op) in outboxMap where op.kind == .delete && !seenPaths.contains(relPath) {
            seenPaths.insert(relPath)
            unsynced.append(WorkspaceSyncRow(
                relPath: relPath,
                state: .pendingDelete,
                fileId: op.fileId,
                rev: op.baseRev,
                updatedAt: op.createdAt,
                detailNote: "本地已删除，待同步移除远端"
            ))
        }

        var remoteOnly: [WorkspaceSyncRow] = []
        for (relPath, remote) in remoteByPath where !seenPaths.contains(relPath) {
            remoteOnly.append(WorkspaceSyncRow(
                relPath: relPath,
                state: .remoteOnly,
                fileId: remote.id,
                rev: remote.rev,
                size: remote.size,
                sha256: remote.sha256,
                updatedAt: remote.updatedAt,
                detailNote: "仅存在于服务端 · v\(remote.rev)（下次同步拉取）"
            ))
        }

        synced.sort { $0.relPath < $1.relPath }
        unsynced.sort { $0.relPath < $1.relPath }
        conflictRows.sort { $0.relPath < $1.relPath }
        remoteOnly.sort { $0.relPath < $1.relPath }

        return WorkspaceInspection(
            syncedRows: synced,
            unsyncedRows: unsynced,
            conflictRows: conflictRows,
            remoteOnlyRows: remoteOnly
        )
    }

    // MARK: - Helpers

    private func localFileURL(rootDir: String, relPath: String) -> URL {
        let root = URL(fileURLWithPath: rootDir, isDirectory: true)
        return root.appendingPathComponent(relPath)
    }

    private func writeBytesAtomic(rootDir: String, relPath: String, data: Data) throws {
        let target = localFileURL(rootDir: rootDir, relPath: relPath)
        let parent = target.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try data.write(to: target, options: .atomic)
    }

    private func removeLocalFile(rootDir: String, relPath: String) throws {
        let target = localFileURL(rootDir: rootDir, relPath: relPath)
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
    }

    private static func indexByPath(_ list: [FileMeta]) -> [String: FileMeta] {
        var byPath: [String: FileMeta] = [:]
        for item in list {
            let norm = PathSafety.normalizeRelPath(item.name)
            guard !norm.isEmpty else { continue }
            if let prev = byPath[norm] {
                if item.rev > prev.rev || (item.rev == prev.rev && item.updatedAt > prev.updatedAt) {
                    byPath[norm] = item
                }
            } else {
                byPath[norm] = item
            }
        }
        return byPath
    }

    private static func indexById(_ list: [FileMeta]) -> [String: FileMeta] {
        var map: [String: FileMeta] = [:]
        for item in list {
            map[item.id] = item
        }
        return map
    }

    private static func makeConflict(
        kind: FileConflictKind,
        relPath: String,
        fileId: String,
        localSha256: String,
        localSize: Int64,
        remote: FileMeta?
    ) -> FileConflictRecord {
        FileConflictRecord(
            relPath: relPath,
            kind: kind,
            fileId: fileId,
            localSha256: localSha256,
            localSize: localSize,
            remoteRev: remote?.rev ?? 0,
            remoteSha256: remote?.sha256 ?? "",
            remoteSize: remote?.size ?? 0,
            remoteUpdatedAt: remote?.updatedAt ?? ""
        )
    }

    private static func upsertConflict(_ list: inout [FileConflictRecord], _ record: FileConflictRecord) {
        if let idx = list.firstIndex(where: { $0.relPath == record.relPath }) {
            list[idx] = record
        } else {
            list.append(record)
        }
    }

    private static func sortedBaselines(from map: [String: FileSyncBaseline]) -> [FileSyncBaseline] {
        map.values.sorted { $0.relPath < $1.relPath }
    }

    private static func isNetworkError(_ error: Error) -> Bool {
        if error is StorageApiError || error is UploadConflictError {
            return false
        }
        return true
    }

    private static func findRemoteMeta(
        client: StorageClient,
        fileId: String,
        relPath: String,
        download: DownloadResult
    ) async -> FileMeta {
        if let list = try? await client.list(), let found = list.first(where: { $0.id == fileId }) {
            return found
        }
        return FileMeta(
            id: fileId,
            name: relPath,
            size: Int64(download.data.count),
            mimeType: PathSafety.mimeType(forRelPath: relPath),
            sha256: download.sha256,
            rev: download.rev,
            createdAt: "",
            updatedAt: PathSafety.nowIso()
        )
    }
}
