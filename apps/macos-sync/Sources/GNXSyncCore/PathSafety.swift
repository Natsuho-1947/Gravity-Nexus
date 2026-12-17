import CryptoKit
import Foundation

public enum PathSafety {
    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    public static func nowIso() -> String {
        isoFormatter.string(from: Date())
    }

    public static func normalizeServerURL(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed.isEmpty ? SyncFolderConfig.defaultServerURL : trimmed
    }

    /// 规范化工作区相对路径，严格防穿越（拒绝空值、'.'、'..'、'\0' 与超 255 长度）
    public static func normalizeRelPath(_ raw: String) -> String {
        let replaced = raw.replacingOccurrences(of: "\\", with: "/")
        if replaced.contains("\u{0}") {
            return ""
        }
        var clean: [String] = []
        for part in replaced.split(separator: "/", omittingEmptySubsequences: false) {
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                continue
            }
            if trimmed == "." || trimmed == ".." {
                return ""
            }
            clean.append(trimmed)
        }
        if clean.isEmpty {
            return ""
        }
        let joined = clean.joined(separator: "/")
        if joined.count > 255 {
            return ""
        }
        return joined
    }

    /// 双端冲突副本命名规则，与 HarmonyOS 端保持一致：docs/note.md -> docs/note (conflict 20261217-1200).md
    public static func conflictCopyRelPath(_ relPath: String, tag: String) -> String {
        let norm = normalizeRelPath(relPath)
        guard !norm.isEmpty else { return "" }
        let safeTag = tag.replacingOccurrences(
            of: "[^A-Za-z0-9_-]",
            with: "-",
            options: .regularExpression
        )
        let ns = norm as NSString
        let dir = ns.deletingLastPathComponent
        let base = ns.lastPathComponent
        let ext = (base as NSString).pathExtension
        let stem = ext.isEmpty ? base : (base as NSString).deletingPathExtension
        let copyBase: String
        if !ext.isEmpty && !stem.isEmpty {
            copyBase = "\(stem) (conflict \(safeTag)).\(ext)"
        } else {
            copyBase = "\(base) (conflict \(safeTag))"
        }
        return dir.isEmpty ? copyBase : "\(dir)/\(copyBase)"
    }

    public static func conflictTagFromIso(_ iso: String) -> String {
        if iso.count >= 16 {
            let prefix = String(iso.prefix(16))
            return prefix
                .replacingOccurrences(of: "-", with: "")
                .replacingOccurrences(of: ":", with: "")
                .replacingOccurrences(of: "T", with: "-")
        }
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmm"
        return f.string(from: Date())
    }

    public static func sha256Hex(data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// 流式计算大文件 SHA-256，不将整文件载入内存
    public static func sha256Hex(fileURL: URL, chunkSize: Int = 512 * 1024) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty {
                break
            }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func mimeType(forRelPath relPath: String) -> String {
        let ext = (relPath as NSString).pathExtension.lowercased()
        switch ext {
        case "md", "markdown": return "text/markdown; charset=utf-8"
        case "txt", "log", "json", "jsonl": return "text/plain; charset=utf-8"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "pdf": return "application/pdf"
        default: return "application/octet-stream"
        }
    }
}
