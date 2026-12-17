import Foundation

public enum WorkspaceFileKind: String, CaseIterable, Sendable {
    case folder
    case image
    case video
    case audio
    case pdf
    case sheet
    case doc
    case code
    case archive
    case other

    public var displayName: String {
        switch self {
        case .folder: return "文件夹"
        case .image: return "图片"
        case .video: return "视频"
        case .audio: return "音频"
        case .pdf: return "PDF 文档"
        case .sheet: return "表格"
        case .doc: return "文档"
        case .code: return "代码/配置"
        case .archive: return "压缩包"
        case .other: return "文件"
        }
    }
}

public enum WorkspaceEntryStatus: String, Sendable {
    case folder
    case synced
    case pending
    case remoteOnly
    case conflict

    public var label: String {
        switch self {
        case .folder: return "文件夹"
        case .synced: return "已同步"
        case .pending: return "未同步"
        case .remoteOnly: return "仅云端"
        case .conflict: return "冲突"
        }
    }
}

public enum WorkspaceFilterMode: String, CaseIterable, Identifiable, Sendable {
    case all = "全部"
    case unsynced = "未同步"
    case synced = "已同步"
    case remoteOnly = "仅云端"

    public var id: String { rawValue }
}

public enum WorkspaceSortMode: String, CaseIterable, Identifiable, Sendable {
    case nameAsc = "按名称"
    case sizeDesc = "按大小"
    case dateDesc = "按时间"
    case status = "按状态"

    public var id: String { rawValue }
}

public struct BreadcrumbSegment: Equatable, Identifiable, Sendable {
    public var id: String { relPath }
    public let label: String
    public let relPath: String

    public init(label: String, relPath: String) {
        self.label = label
        self.relPath = relPath
    }
}

public struct WorkspaceNode: Equatable, Identifiable, Sendable {
    public var id: String { key }
    public let key: String
    public let isFolder: Bool
    public let name: String
    public let relPath: String
    public let kind: WorkspaceFileKind
    public let syncStatus: WorkspaceEntryStatus
    public let size: Int64
    public let rev: Int
    public let sha256: String
    public let updatedAt: String
    public let fileId: String
    public let conflictId: String
    public let childCount: Int
    public let syncedCount: Int
    public let unsyncedCount: Int
    public let conflictCount: Int
    public let detailNote: String

    public init(
        key: String,
        isFolder: Bool,
        name: String,
        relPath: String,
        kind: WorkspaceFileKind,
        syncStatus: WorkspaceEntryStatus,
        size: Int64 = 0,
        rev: Int = 0,
        sha256: String = "",
        updatedAt: String = "",
        fileId: String = "",
        conflictId: String = "",
        childCount: Int = 0,
        syncedCount: Int = 0,
        unsyncedCount: Int = 0,
        conflictCount: Int = 0,
        detailNote: String = ""
    ) {
        self.key = key
        self.isFolder = isFolder
        self.name = name
        self.relPath = relPath
        self.kind = kind
        self.syncStatus = syncStatus
        self.size = size
        self.rev = rev
        self.sha256 = sha256
        self.updatedAt = updatedAt
        self.fileId = fileId
        self.conflictId = conflictId
        self.childCount = childCount
        self.syncedCount = syncedCount
        self.unsyncedCount = unsyncedCount
        self.conflictCount = conflictCount
        self.detailNote = detailNote
    }
}

public struct FileClipboardPayload: Equatable, Sendable {
    public let relPath: String
    public let name: String
    public let fileId: String
    public let isRemoteOnly: Bool
    public let size: Int64
    public let sha256: String
    public let kind: WorkspaceFileKind

    public init(
        relPath: String,
        name: String,
        fileId: String,
        isRemoteOnly: Bool,
        size: Int64,
        sha256: String
    ) {
        self.relPath = relPath
        self.name = name
        self.fileId = fileId
        self.isRemoteOnly = isRemoteOnly
        self.size = size
        self.sha256 = sha256
        self.kind = WorkspaceBrowser.detectFileKind(name: name)
    }
}

public enum WorkspaceBrowser {
    public static func detectFileKind(name: String, mimeType: String = "") -> WorkspaceFileKind {
        let lower = name.lowercased()
        let ext = (lower as NSString).pathExtension
        let mime = mimeType.lowercased()

        if ["png", "jpg", "jpeg", "gif", "webp", "bmp", "heic", "svg"].contains(ext) || mime.hasPrefix("image/") {
            return .image
        }
        if ["mp4", "mov", "mkv", "avi", "webm", "m4v"].contains(ext) || mime.hasPrefix("video/") {
            return .video
        }
        if ["mp3", "wav", "flac", "aac", "m4a", "ogg"].contains(ext) || mime.hasPrefix("audio/") {
            return .audio
        }
        if ext == "pdf" || mime == "application/pdf" {
            return .pdf
        }
        if ["xls", "xlsx", "csv", "tsv", "numbers"].contains(ext) {
            return .sheet
        }
        if ["txt", "md", "doc", "docx", "rtf", "pages"].contains(ext) {
            return .doc
        }
        if ["ts", "ets", "js", "json", "json5", "swift", "py", "java", "c", "cpp", "h", "html", "css", "sh", "yml", "yaml", "xml"].contains(ext) {
            return .code
        }
        if ["zip", "rar", "7z", "tar", "gz", "har", "hap", "dmg"].contains(ext) {
            return .archive
        }
        return .other
    }

    public static func breadcrumbs(for currentDir: String) -> [BreadcrumbSegment] {
        var out = [BreadcrumbSegment(label: "文件库", relPath: "")]
        let norm = PathSafety.normalizeRelPath(currentDir)
        guard !norm.isEmpty else { return out }
        var acc = ""
        for part in norm.split(separator: "/").map(String.init) {
            acc = acc.isEmpty ? part : "\(acc)/\(part)"
            out.append(BreadcrumbSegment(label: part, relPath: acc))
        }
        return out
    }

    public static func parentDir(of relDir: String) -> String {
        let norm = PathSafety.normalizeRelPath(relDir)
        guard let slash = norm.lastIndex(of: "/") else { return "" }
        return String(norm[..<slash])
    }

    /// 扫描同步目录下所有非隐藏文件夹（含空目录），供 Finder 文件树直接进入与创建子目录
    public static func listLocalDirectories(rootDir: String) -> [String] {
        guard !rootDir.isEmpty else { return [] }
        let rootURL = URL(fileURLWithPath: rootDir, isDirectory: true).standardizedFileURL
        guard FileManager.default.fileExists(atPath: rootURL.path) else { return [] }

        var dirs: [String] = []
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsPackageDescendants]
        ) else {
            return []
        }

        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            if name.hasPrefix(".") || name == "GNX_Sync_Staging" {
                enumerator.skipDescendants()
                continue
            }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if values?.isDirectory == true {
                let rel = relativePath(rootURL: rootURL, targetURL: url)
                let norm = PathSafety.normalizeRelPath(rel)
                if !norm.isEmpty {
                    dirs.append(norm)
                }
            }
        }
        return Array(Set(dirs)).sorted()
    }

    public static func buildNodes(
        currentDir: String,
        inspection: WorkspaceInspection,
        localDirs: [String],
        filter: WorkspaceFilterMode = .all,
        searchQuery: String = "",
        sortMode: WorkspaceSortMode = .nameAsc
    ) -> [WorkspaceNode] {
        let cur = PathSafety.normalizeRelPath(currentDir)
        let prefix = cur.isEmpty ? "" : "\(cur)/"
        let needle = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let allRows = inspection.conflictRows
            + inspection.unsyncedRows
            + inspection.remoteOnlyRows
            + inspection.syncedRows

        var folderStats: [String: (child: Int, synced: Int, unsynced: Int, remoteOnly: Int, conflict: Int)] = [:]

        // 注册空本地文件夹
        for dir in localDirs {
            let normDir = PathSafety.normalizeRelPath(dir)
            guard !normDir.isEmpty else { continue }
            guard prefix.isEmpty || normDir.hasPrefix(prefix) else { continue }
            let rest = String(normDir.dropFirst(prefix.count))
            guard let firstSeg = rest.split(separator: "/", maxSplits: 1).first.map(String.init), !firstSeg.isEmpty else {
                continue
            }
            let folderRel = cur.isEmpty ? firstSeg : "\(cur)/\(firstSeg)"
            if folderStats[folderRel] == nil {
                folderStats[folderRel] = (0, 0, 0, 0, 0)
            }
        }

        var directFiles: [WorkspaceNode] = []

        for row in allRows {
            let norm = PathSafety.normalizeRelPath(row.relPath)
            guard !norm.isEmpty else { continue }
            let rowStatus = mapRowStatus(row.state)

            if !needle.isEmpty {
                let hay = norm.lowercased()
                guard hay.contains(needle) else { continue }
            }

            if !prefix.isEmpty && !norm.hasPrefix(prefix) {
                continue
            }
            let rest = String(norm.dropFirst(prefix.count))
            let parts = rest.split(separator: "/", maxSplits: 1).map(String.init)

            if parts.count == 1 {
                guard matches(status: rowStatus, filter: filter) else { continue }
                let fileName = parts[0]
                directFiles.append(WorkspaceNode(
                    key: "f:\(norm)",
                    isFolder: false,
                    name: fileName,
                    relPath: norm,
                    kind: detectFileKind(name: fileName),
                    syncStatus: rowStatus,
                    size: row.size,
                    rev: row.rev,
                    sha256: row.sha256,
                    updatedAt: row.updatedAt,
                    fileId: row.fileId,
                    conflictId: row.conflictId,
                    detailNote: row.detailNote
                ))
            } else if parts.count > 1 {
                let folderName = parts[0]
                let folderRel = cur.isEmpty ? folderName : "\(cur)/\(folderName)"
                var curStats = folderStats[folderRel] ?? (0, 0, 0, 0, 0)
                curStats.child += 1
                switch rowStatus {
                case .synced:
                    curStats.synced += 1
                case .pending:
                    curStats.unsynced += 1
                case .remoteOnly:
                    curStats.unsynced += 1
                    curStats.remoteOnly += 1
                case .conflict:
                    curStats.conflict += 1
                case .folder:
                    break
                }
                folderStats[folderRel] = curStats
            }
        }

        var folders: [WorkspaceNode] = []
        for (folderRel, stats) in folderStats {
            let name = (folderRel as NSString).lastPathComponent
            if !needle.isEmpty && !name.lowercased().contains(needle) && stats.child == 0 {
                continue
            }
            if filter != .all && stats.child == 0 {
                continue
            }
            if filter == .synced && stats.synced == 0 { continue }
            if filter == .unsynced && (stats.unsynced - stats.remoteOnly) == 0 && stats.conflict == 0 { continue }
            if filter == .remoteOnly && stats.remoteOnly == 0 { continue }

            folders.append(WorkspaceNode(
                key: "d:\(folderRel)",
                isFolder: true,
                name: name,
                relPath: folderRel,
                kind: .folder,
                syncStatus: .folder,
                childCount: stats.child,
                syncedCount: stats.synced,
                unsyncedCount: stats.unsynced,
                conflictCount: stats.conflict,
                detailNote: stats.child == 0 ? "空文件夹" : "\(stats.child) 项"
            ))
        }

        folders.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        directFiles.sort { compareFiles($0, $1, mode: sortMode) }
        return folders + directFiles
    }

    public static func mapRowStatus(_ state: WorkspaceSyncState) -> WorkspaceEntryStatus {
        switch state {
        case .synced: return .synced
        case .unsyncedLocal, .pendingDelete, .skippedEmpty: return .pending
        case .remoteOnly: return .remoteOnly
        case .conflict: return .conflict
        }
    }

    private static func matches(status: WorkspaceEntryStatus, filter: WorkspaceFilterMode) -> Bool {
        switch filter {
        case .all: return true
        case .synced: return status == .synced
        case .unsynced: return status == .pending || status == .conflict
        case .remoteOnly: return status == .remoteOnly
        }
    }

    private static func compareFiles(_ a: WorkspaceNode, _ b: WorkspaceNode, mode: WorkspaceSortMode) -> Bool {
        switch mode {
        case .nameAsc:
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        case .sizeDesc:
            if a.size != b.size { return a.size > b.size }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        case .dateDesc:
            if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        case .status:
            let rank: (WorkspaceEntryStatus) -> Int = { s in
                switch s {
                case .conflict: return 0
                case .pending: return 1
                case .remoteOnly: return 2
                case .synced: return 3
                case .folder: return 4
                }
            }
            let ra = rank(a.syncStatus), rb = rank(b.syncStatus)
            if ra != rb { return ra < rb }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    private static func relativePath(rootURL: URL, targetURL: URL) -> String {
        let rootPath = rootURL.path.hasSuffix("/") ? rootURL.path : "\(rootURL.path)/"
        let full = targetURL.standardizedFileURL.path
        if full.hasPrefix(rootPath) {
            return String(full.dropFirst(rootPath.count))
        }
        return targetURL.lastPathComponent
    }
}
