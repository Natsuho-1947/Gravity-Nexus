import Foundation

/// 后续扩展同步模块配置（与文件同步解耦独立持久化的设置开关）：
/// - 剪贴板同步（Mac ↔ Fold S）
/// - 笔记同步（GNX 笔记 ↔ Mac `.md` / 可选 Apple Notes）
public struct ClipboardSyncConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var syncTextOnly: Bool
    public var autoWriteToPasteboard: Bool
    public var retentionMinutes: Int

    public init(
        enabled: Bool = false,
        syncTextOnly: Bool = true,
        autoWriteToPasteboard: Bool = true,
        retentionMinutes: Int = 60
    ) {
        self.enabled = enabled
        self.syncTextOnly = syncTextOnly
        self.autoWriteToPasteboard = autoWriteToPasteboard
        self.retentionMinutes = max(5, min(1440, retentionMinutes))
    }
}

public struct NotesSyncConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var syncGnxNotes: Bool
    public var syncHarmonyNotes: Bool
    public var syncMacNotes: Bool
    public var syncAppleNotes: Bool
    public var notesDirectoryPath: String
    public var conflictStrategy: String // "ask" | "preserve_both"

    private enum CodingKeys: String, CodingKey {
        case enabled
        case syncGnxNotes
        case syncHarmonyNotes
        case syncMacNotes
        case syncAppleNotes
        case notesDirectoryPath
        case conflictStrategy
    }

    public init(
        enabled: Bool = false,
        syncGnxNotes: Bool = true,
        syncHarmonyNotes: Bool = true,
        syncMacNotes: Bool = true,
        syncAppleNotes: Bool = false,
        notesDirectoryPath: String = "",
        conflictStrategy: String = "preserve_both"
    ) {
        self.enabled = enabled
        self.syncGnxNotes = syncGnxNotes
        self.syncHarmonyNotes = syncHarmonyNotes
        self.syncMacNotes = syncMacNotes
        self.syncAppleNotes = syncAppleNotes
        self.notesDirectoryPath = notesDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        self.conflictStrategy = (conflictStrategy == "ask") ? "ask" : "preserve_both"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        self.syncGnxNotes = try c.decodeIfPresent(Bool.self, forKey: .syncGnxNotes) ?? true
        self.syncHarmonyNotes = try c.decodeIfPresent(Bool.self, forKey: .syncHarmonyNotes) ?? true
        self.syncMacNotes = try c.decodeIfPresent(Bool.self, forKey: .syncMacNotes) ?? true
        self.syncAppleNotes = try c.decodeIfPresent(Bool.self, forKey: .syncAppleNotes) ?? false
        self.notesDirectoryPath = (try c.decodeIfPresent(String.self, forKey: .notesDirectoryPath) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let strat = try c.decodeIfPresent(String.self, forKey: .conflictStrategy) ?? "preserve_both"
        self.conflictStrategy = (strat == "ask") ? "ask" : "preserve_both"
    }

    public static func defaultNotesDirectoryPath() -> String {
        URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Documents/GNX Notes", isDirectory: true)
            .path
    }

    public func effectiveNotesDirectoryPath() -> String {
        let clean = notesDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? Self.defaultNotesDirectoryPath() : clean
    }
}

public struct SyncExtensionsConfig: Codable, Equatable, Sendable {
    public var clipboard: ClipboardSyncConfig
    public var notes: NotesSyncConfig

    public init(
        clipboard: ClipboardSyncConfig = ClipboardSyncConfig(),
        notes: NotesSyncConfig = NotesSyncConfig()
    ) {
        self.clipboard = clipboard
        self.notes = notes
    }
}
