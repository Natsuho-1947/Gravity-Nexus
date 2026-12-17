import Foundation

public struct FileMeta: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var size: Int64
    public var mimeType: String
    public var sha256: String
    public var rev: Int
    public var createdAt: String
    public var updatedAt: String

    public init(
        id: String = "",
        name: String = "",
        size: Int64 = 0,
        mimeType: String = "application/octet-stream",
        sha256: String = "",
        rev: Int = 1,
        createdAt: String = "",
        updatedAt: String = ""
    ) {
        self.id = id
        self.name = name
        self.size = size
        self.mimeType = mimeType
        self.sha256 = sha256
        self.rev = rev
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct FileListPayload: Codable, Sendable {
    public var files: [FileMeta]
}

public struct VersionMeta: Codable, Equatable, Sendable, Identifiable {
    public var id: Int { rev }
    public var rev: Int
    public var size: Int64
    public var sha256: String
    public var updatedAt: String

    public init(rev: Int = 0, size: Int64 = 0, sha256: String = "", updatedAt: String = "") {
        self.rev = rev
        self.size = size
        self.sha256 = sha256
        self.updatedAt = updatedAt
    }
}

public struct VersionListPayload: Codable, Sendable {
    public var versions: [VersionMeta]
}

public struct UploadSessionInfo: Codable, Equatable, Sendable {
    public var uploadId: String
    public var chunkSize: Int
    public var totalChunks: Int
    public var uploadedIndices: [Int]

    public init(uploadId: String = "", chunkSize: Int = 512 * 1024, totalChunks: Int = 1, uploadedIndices: [Int] = []) {
        self.uploadId = uploadId
        self.chunkSize = chunkSize
        self.totalChunks = totalChunks
        self.uploadedIndices = uploadedIndices
    }
}

public struct UploadSessionRecord: Codable, Equatable, Sendable {
    public var key: String
    public var uploadId: String

    public init(key: String, uploadId: String) {
        self.key = key
        self.uploadId = uploadId
    }
}

public struct FileSyncBaseline: Codable, Equatable, Sendable {
    public var relPath: String
    public var fileId: String
    public var rev: Int
    public var sha256: String
    public var size: Int64
    public var syncedAt: String

    public init(
        relPath: String,
        fileId: String,
        rev: Int,
        sha256: String,
        size: Int64,
        syncedAt: String
    ) {
        self.relPath = relPath
        self.fileId = fileId
        self.rev = rev
        self.sha256 = sha256.lowercased()
        self.size = size
        self.syncedAt = syncedAt
    }
}

public enum OutboxOpKind: String, Codable, Sendable {
    case upsert
    case delete
}

public struct FileOutboxOp: Codable, Equatable, Sendable, Identifiable {
    public var id: String { opId }
    public var opId: String
    public var relPath: String
    public var kind: OutboxOpKind
    public var fileId: String
    public var baseRev: Int
    public var localSha256: String
    public var size: Int64
    public var createdAt: String
    public var attempts: Int
    public var lastError: String

    public init(
        opId: String = "fop-\(Int(Date().timeIntervalSince1970 * 1000))-\(Int.random(in: 1000...999999))",
        relPath: String,
        kind: OutboxOpKind,
        fileId: String = "",
        baseRev: Int = -1,
        localSha256: String = "",
        size: Int64 = 0,
        createdAt: String = PathSafety.nowIso(),
        attempts: Int = 0,
        lastError: String = ""
    ) {
        self.opId = opId
        self.relPath = relPath
        self.kind = kind
        self.fileId = fileId
        self.baseRev = baseRev
        self.localSha256 = localSha256.lowercased()
        self.size = size
        self.createdAt = createdAt
        self.attempts = attempts
        self.lastError = lastError
    }
}

public enum FileConflictKind: String, Codable, Sendable {
    case dualEdit = "dual_edit"
    case remoteDeleted = "remote_deleted"
    case deleteConflict = "delete_conflict"
}

public enum ConflictResolutionAction: String, Codable, Sendable {
    case keepLocal = "keep_local"
    case takeRemote = "take_remote"
    case saveCopy = "save_copy"
}

public struct FileConflictRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var relPath: String
    public var kind: FileConflictKind
    public var fileId: String
    public var localSha256: String
    public var localSize: Int64
    public var remoteRev: Int
    public var remoteSha256: String
    public var remoteSize: Int64
    public var remoteUpdatedAt: String
    public var detectedAt: String

    public init(
        id: String = "fconf-\(Int(Date().timeIntervalSince1970 * 1000))-\(Int.random(in: 1000...999999))",
        relPath: String,
        kind: FileConflictKind,
        fileId: String,
        localSha256: String,
        localSize: Int64,
        remoteRev: Int,
        remoteSha256: String,
        remoteSize: Int64,
        remoteUpdatedAt: String,
        detectedAt: String = PathSafety.nowIso()
    ) {
        self.id = id
        self.relPath = relPath
        self.kind = kind
        self.fileId = fileId
        self.localSha256 = localSha256.lowercased()
        self.localSize = localSize
        self.remoteRev = remoteRev
        self.remoteSha256 = remoteSha256.lowercased()
        self.remoteSize = remoteSize
        self.remoteUpdatedAt = remoteUpdatedAt
        self.detectedAt = detectedAt
    }
}

public struct LocalFileEntry: Equatable, Sendable {
    public var relPath: String
    public var size: Int64
    public var sha256: String
    public var modifiedAt: Date

    public init(relPath: String, size: Int64, sha256: String, modifiedAt: Date = Date()) {
        self.relPath = relPath
        self.size = size
        self.sha256 = sha256.lowercased()
        self.modifiedAt = modifiedAt
    }
}

public enum WorkspaceSyncState: String, Codable, Sendable {
    case synced
    case unsyncedLocal
    case pendingDelete
    case conflict
    case remoteOnly
    case skippedEmpty
}

public struct WorkspaceSyncRow: Equatable, Identifiable, Sendable {
    public var id: String { relPath }
    public var relPath: String
    public var fileName: String
    public var state: WorkspaceSyncState
    public var fileId: String
    public var rev: Int
    public var size: Int64
    public var sha256: String
    public var updatedAt: String
    public var detailNote: String
    public var conflictId: String

    public init(
        relPath: String,
        state: WorkspaceSyncState,
        fileId: String = "",
        rev: Int = 0,
        size: Int64 = 0,
        sha256: String = "",
        updatedAt: String = "",
        detailNote: String = "",
        conflictId: String = ""
    ) {
        self.relPath = relPath
        self.fileName = (relPath as NSString).lastPathComponent
        self.state = state
        self.fileId = fileId
        self.rev = rev
        self.size = size
        self.sha256 = sha256
        self.updatedAt = updatedAt
        self.detailNote = detailNote
        self.conflictId = conflictId
    }
}

public struct FolderSyncSummary: Equatable, Sendable {
    public var enabled: Bool = false
    public var offline: Bool = false
    public var uploaded: Int = 0
    public var downloaded: Int = 0
    public var deletedRemote: Int = 0
    public var deletedLocal: Int = 0
    public var conflictsAdded: Int = 0
    public var queued: Int = 0
    public var conflicts: Int = 0
    public var skippedEmpty: Int = 0
    public var error: String = ""

    public init() {}
}

public struct SyncFolderConfig: Codable, Equatable, Sendable {
    public static let defaultServerURL = "http://127.0.0.1:8765"
    public static let defaultServerToken = "gnx-dev-token"

    public var enabled: Bool
    public var rootDir: String
    public var autoSyncIntervalSec: Int
    public var serverURL: String
    public var serverToken: String
    public var accountName: String
    public var deviceLabel: String
    public var lastSyncAt: String
    public var lastError: String
    public var autoStartBackend: Bool

    public init(
        enabled: Bool = true,
        rootDir: String = "",
        autoSyncIntervalSec: Int = 30,
        serverURL: String = SyncFolderConfig.defaultServerURL,
        serverToken: String = SyncFolderConfig.defaultServerToken,
        accountName: String = "Natsuho",
        deviceLabel: String = Host.current().localizedName ?? "Mac",
        lastSyncAt: String = "",
        lastError: String = "",
        autoStartBackend: Bool = false
    ) {
        self.enabled = enabled
        self.rootDir = rootDir
        self.autoSyncIntervalSec = max(5, min(3600, autoSyncIntervalSec))
        self.serverURL = PathSafety.normalizeServerURL(serverURL)
        self.serverToken = serverToken.trimmingCharacters(in: .whitespacesAndNewlines)
        self.accountName = accountName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Natsuho" : accountName
        self.deviceLabel = deviceLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Mac" : deviceLabel
        self.lastSyncAt = lastSyncAt
        self.lastError = lastError
        self.autoStartBackend = autoStartBackend
    }

    enum CodingKeys: String, CodingKey {
        case enabled
        case rootDir
        case autoSyncIntervalSec
        case serverURL
        case serverToken
        case accountName
        case deviceLabel
        case lastSyncAt
        case lastError
        case autoStartBackend
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            enabled: try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true,
            rootDir: try c.decodeIfPresent(String.self, forKey: .rootDir) ?? "",
            autoSyncIntervalSec: try c.decodeIfPresent(Int.self, forKey: .autoSyncIntervalSec) ?? 30,
            serverURL: try c.decodeIfPresent(String.self, forKey: .serverURL) ?? SyncFolderConfig.defaultServerURL,
            serverToken: try c.decodeIfPresent(String.self, forKey: .serverToken) ?? SyncFolderConfig.defaultServerToken,
            accountName: try c.decodeIfPresent(String.self, forKey: .accountName) ?? "Natsuho",
            deviceLabel: try c.decodeIfPresent(String.self, forKey: .deviceLabel) ?? (Host.current().localizedName ?? "Mac"),
            lastSyncAt: try c.decodeIfPresent(String.self, forKey: .lastSyncAt) ?? "",
            lastError: try c.decodeIfPresent(String.self, forKey: .lastError) ?? "",
            autoStartBackend: try c.decodeIfPresent(Bool.self, forKey: .autoStartBackend) ?? false
        )
    }
}
