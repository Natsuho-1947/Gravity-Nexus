import Foundation

/// 后续扩展同步模块配置（与文件同步解耦独立持久化的设置开关）：
/// - 剪贴板同步（Mac ↔ Fold S）
/// - 笔记三端互通（GNX 笔记 ↔ 鸿蒙笔记 ↔ Mac 备忘录）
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
    public var conflictStrategy: String // "ask" | "preserve_both"

    public init(
        enabled: Bool = false,
        syncGnxNotes: Bool = true,
        syncHarmonyNotes: Bool = true,
        syncMacNotes: Bool = true,
        conflictStrategy: String = "preserve_both"
    ) {
        self.enabled = enabled
        self.syncGnxNotes = syncGnxNotes
        self.syncHarmonyNotes = syncHarmonyNotes
        self.syncMacNotes = syncMacNotes
        self.conflictStrategy = (conflictStrategy == "ask") ? "ask" : "preserve_both"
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
