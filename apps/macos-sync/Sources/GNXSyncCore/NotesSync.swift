import Foundation

// MARK: - Generic Lossless JSON Value (for canvasData on board/sketch notes)

public enum GNXJSONValue: Codable, Equatable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: GNXJSONValue])
    case array([GNXJSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? container.decode(Double.self) {
            self = .number(n)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let arr = try? container.decode([GNXJSONValue].self) {
            self = .array(arr)
        } else if let dict = try? container.decode([String: GNXJSONValue].self) {
            self = .object(dict)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let s): try container.encode(s)
        case .number(let n): try container.encode(n)
        case .bool(let b): try container.encode(b)
        case .object(let dict): try container.encode(dict)
        case .array(let arr): try container.encode(arr)
        case .null: try container.encodeNil()
        }
    }

    public var objectValue: [String: GNXJSONValue]? {
        if case .object(let dict) = self { return dict }
        return nil
    }

    public var arrayValue: [GNXJSONValue]? {
        if case .array(let arr) = self { return arr }
        return nil
    }

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }
}

// MARK: - Notes Wire Models

public struct GnxNoteRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let kind: String
    public let content: String
    public let canvasData: GNXJSONValue?
    public let tags: [String]
    public let color: String
    public let pinned: Bool
    public let sourceApp: String
    public let sourceDevice: String
    public let externalId: String
    public let rev: Int
    public let deleted: Bool
    public let createdAt: String
    public let updatedAt: String
    public let sha256: String

    public init(
        id: String,
        title: String,
        kind: String = "markdown",
        content: String,
        canvasData: GNXJSONValue? = nil,
        tags: [String] = [],
        color: String = "",
        pinned: Bool = false,
        sourceApp: String = "gnx",
        sourceDevice: String = "",
        externalId: String = "",
        rev: Int = 0,
        deleted: Bool = false,
        createdAt: String = "",
        updatedAt: String = "",
        sha256: String = ""
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.content = content
        self.canvasData = canvasData
        self.tags = tags
        self.color = color
        self.pinned = pinned
        self.sourceApp = sourceApp
        self.sourceDevice = sourceDevice
        self.externalId = externalId
        self.rev = rev
        self.deleted = deleted
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.sha256 = sha256
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, kind, content, canvasData, tags, color, pinned, sourceApp, sourceDevice, externalId, rev, deleted, createdAt, updatedAt, sha256
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "markdown"
        content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
        canvasData = try c.decodeIfPresent(GNXJSONValue.self, forKey: .canvasData)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? ""
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        sourceApp = try c.decodeIfPresent(String.self, forKey: .sourceApp) ?? "gnx"
        sourceDevice = try c.decodeIfPresent(String.self, forKey: .sourceDevice) ?? ""
        externalId = try c.decodeIfPresent(String.self, forKey: .externalId) ?? ""
        rev = try c.decodeIfPresent(Int.self, forKey: .rev) ?? 0
        deleted = try c.decodeIfPresent(Bool.self, forKey: .deleted) ?? false
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
        sha256 = try c.decodeIfPresent(String.self, forKey: .sha256) ?? ""
    }
}

public struct NotesListPayload: Codable, Equatable, Sendable {
    public let registryRev: Int
    public let notes: [GnxNoteRecord]

    public init(registryRev: Int = 0, notes: [GnxNoteRecord] = []) {
        self.registryRev = registryRev
        self.notes = notes
    }
}

public struct NoteMutationResponse: Codable, Equatable, Sendable {
    public let ok: Bool
    public let created: Bool
    public let deduplicated: Bool
    public let registryRev: Int
    public let note: GnxNoteRecord

    public init(
        ok: Bool = true,
        created: Bool = false,
        deduplicated: Bool = false,
        registryRev: Int = 0,
        note: GnxNoteRecord
    ) {
        self.ok = ok
        self.created = created
        self.deduplicated = deduplicated
        self.registryRev = registryRev
        self.note = note
    }
}

public struct NoteConflictError: Error, LocalizedError, Sendable {
    public let currentRecord: GnxNoteRecord?

    public init(currentRecord: GnxNoteRecord?) {
        self.currentRecord = currentRecord
    }

    public var errorDescription: String? {
        "服务端笔记版本已更新，已保留冲突副本"
    }
}

public enum NoteStreamEvent: Sendable {
    case snapshot(NotesListPayload)
    case upsert(registryRev: Int, note: GnxNoteRecord)
    case delete(registryRev: Int, note: GnxNoteRecord)
}

private struct NoteStreamEnvelope: Decodable {
    let registryRev: Int?
    let note: GnxNoteRecord?
}

private struct NoteConflictBody: Decodable {
    struct Inner: Decodable {
        let currentRecord: GnxNoteRecord?
    }
    let error: Inner?
}

// MARK: - StorageClient Notes API

extension StorageClient {
    private struct NoteUpsertWire: Encodable {
        let id: String?
        let title: String
        let kind: String
        let content: String
        let tags: [String]
        let color: String
        let pinned: Bool
        let baseRev: Int?
        let sourceApp: String
        let sourceDevice: String
        let externalId: String
    }

    public func fetchNotes(sinceRev: Int = 0, includeDeleted: Bool = true) async throws -> NotesListPayload {
        var qs = "?includeDeleted=\(includeDeleted ? "1" : "0")"
        if sinceRev > 0 {
            qs += "&sinceRev=\(sinceRev)"
        }
        let resp = try await sendRaw(method: "GET", path: "/notes" + qs, headers: [:], body: nil)
        guard resp.status == 200 else {
            throw makeError(resp, fallback: "读取云端笔记失败")
        }
        return try JSONDecoder().decode(NotesListPayload.self, from: resp.body)
    }

    public func upsertNote(
        id: String? = nil,
        title: String,
        kind: String = "markdown",
        content: String,
        tags: [String] = [],
        color: String = "",
        pinned: Bool = false,
        baseRev: Int? = nil,
        sourceApp: String = "gnx",
        sourceDevice: String = "",
        externalId: String = ""
    ) async throws -> NoteMutationResponse {
        let wire = NoteUpsertWire(
            id: (id?.isEmpty == false) ? id : nil,
            title: title,
            kind: kind,
            content: content,
            tags: tags,
            color: color,
            pinned: pinned,
            baseRev: (baseRev != nil && baseRev! > 0) ? baseRev : nil,
            sourceApp: sourceApp,
            sourceDevice: sourceDevice,
            externalId: externalId
        )
        let body = try JSONEncoder().encode(wire)
        let resp = try await sendRaw(
            method: "POST",
            path: "/notes",
            headers: ["Content-Type": "application/json"],
            body: body
        )
        if resp.status == 409 {
            let parsed = try? JSONDecoder().decode(NoteConflictBody.self, from: resp.body)
            throw NoteConflictError(currentRecord: parsed?.error?.currentRecord)
        }
        guard resp.status == 200 || resp.status == 201 else {
            throw makeError(resp, fallback: "保存云端笔记失败")
        }
        return try JSONDecoder().decode(NoteMutationResponse.self, from: resp.body)
    }

    public func deleteNote(id: String, baseRev: Int? = nil) async throws -> NoteMutationResponse {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let qs = (baseRev != nil && baseRev! > 0) ? "?baseRev=\(baseRev!)" : ""
        let resp = try await sendRaw(method: "DELETE", path: "/notes/\(encoded)\(qs)", headers: [:], body: nil)
        if resp.status == 409 {
            let parsed = try? JSONDecoder().decode(NoteConflictBody.self, from: resp.body)
            throw NoteConflictError(currentRecord: parsed?.error?.currentRecord)
        }
        guard resp.status == 200 else {
            throw makeError(resp, fallback: "删除云端笔记失败")
        }
        return try JSONDecoder().decode(NoteMutationResponse.self, from: resp.body)
    }

    public static func streamNoteEvents(
        baseURL: String,
        token: String,
        pingTimeoutSec: TimeInterval = 120
    ) -> AsyncThrowingStream<NoteStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let normalized = PathSafety.normalizeServerURL(baseURL)
            guard let url = URL(string: normalized + "/notes/events") else {
                continuation.finish(throwing: StorageApiError(status: 0, code: "BAD_URL", message: "服务端地址无效：\(baseURL)"))
                return
            }

            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = pingTimeoutSec
            config.timeoutIntervalForResource = 7 * 24 * 60 * 60
            let session = URLSession(configuration: config)

            let task = Task {
                defer { session.invalidateAndCancel() }
                do {
                    var req = URLRequest(url: url)
                    req.httpMethod = "GET"
                    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
                    if !token.isEmpty {
                        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                    }

                    let (bytes, response) = try await session.bytes(for: req)
                    guard let http = response as? HTTPURLResponse else {
                        throw StorageApiError(status: 0, code: "INVALID_RESPONSE", message: "笔记事件流响应无效")
                    }
                    guard http.statusCode == 200 else {
                        throw StorageApiError(status: http.statusCode, code: "SSE_HTTP_\(http.statusCode)", message: "笔记实时流连接失败（HTTP \(http.statusCode)）")
                    }

                    var parser = SSEFrameParser()
                    var chunk: [UInt8] = []
                    chunk.reserveCapacity(1024)
                    for try await b in bytes {
                        if Task.isCancelled { break }
                        chunk.append(b)
                        if b == 0x0A || chunk.count >= 512 {
                            let frames = parser.feed(chunk)
                            chunk.removeAll(keepingCapacity: true)
                            for frame in frames {
                                if let ev = Self.decodeNoteStreamFrame(frame) {
                                    continuation.yield(ev)
                                }
                            }
                        }
                    }
                    if !chunk.isEmpty {
                        for frame in parser.feed(chunk) {
                            if let ev = Self.decodeNoteStreamFrame(frame) {
                                continuation.yield(ev)
                            }
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    public static func decodeNoteStreamFrame(_ frame: SSEFrame) -> NoteStreamEvent? {
        guard let data = frame.data.data(using: .utf8) else { return nil }
        if frame.event == "snapshot" {
            guard let snap = try? JSONDecoder().decode(NotesListPayload.self, from: data) else { return nil }
            return .snapshot(snap)
        }
        guard let env = try? JSONDecoder().decode(NoteStreamEnvelope.self, from: data),
              let note = env.note else { return nil }
        let rev = env.registryRev ?? note.rev
        if frame.event == "note.delete" || note.deleted {
            return .delete(registryRev: rev, note: note)
        }
        return .upsert(registryRev: rev, note: note)
    }
}

// MARK: - Markdown / Conflict / Apple Notes HTML Helpers

public enum NotesFormatHelpers {
    public static func sanitizedMarkdownFilename(title: String, existingNames: Set<String> = []) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var stem = trimmed.isEmpty ? "无标题笔记" : trimmed
        let invalidChars = CharacterSet(charactersIn: "/\\:*?\"<>|\r\n\t")
        stem = stem.components(separatedBy: invalidChars).joined(separator: "_")
        if stem.hasPrefix(".") {
            stem = "_" + stem.dropFirst()
        }
        if stem.count > 80 {
            stem = String(stem.prefix(80)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if stem.isEmpty {
            stem = "无标题笔记"
        }
        let candidate = "\(stem).md"
        if !existingNames.contains(candidate) {
            return candidate
        }
        var n = 2
        while n < 500 {
            let alt = "\(stem) (\(n)).md"
            if !existingNames.contains(alt) {
                return alt
            }
            n += 1
        }
        return "\(stem)-\(Int(Date().timeIntervalSince1970)).md"
    }

    public static func parseTitleAndBodyFromMarkdown(_ rawMarkdown: String, fallbackFilename: String) -> (title: String, content: String) {
        let normalized = rawMarkdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        if let firstNonEmpty = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            let firstLine = lines[firstNonEmpty].trimmingCharacters(in: .whitespaces)
            if firstLine.hasPrefix("# ") {
                let heading = String(firstLine.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                var rest = Array(lines.dropFirst(firstNonEmpty + 1))
                if let firstRest = rest.first, firstRest.trimmingCharacters(in: .whitespaces).isEmpty {
                    rest.removeFirst()
                }
                var body = rest.joined(separator: "\n")
                if body.hasSuffix("\n") {
                    body.removeLast()
                }
                let title = heading.isEmpty ? stemFromFilename(fallbackFilename) : heading
                return (title, body)
            }
        }
        var bodyOnly = normalized
        if bodyOnly.hasSuffix("\n") {
            bodyOnly.removeLast()
        }
        return (stemFromFilename(fallbackFilename), bodyOnly)
    }

    public static func formatMarkdownFile(title: String, content: String) -> String {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let heading = cleanTitle.isEmpty ? "无标题笔记" : cleanTitle
        let body = content.replacingOccurrences(of: "\r\n", with: "\n")
        if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "# \(heading)\n"
        }
        return "# \(heading)\n\n\(body)\n"
    }

    public static func stemFromFilename(_ filename: String) -> String {
        let last = (filename as NSString).lastPathComponent
        if last.lowercased().hasSuffix(".md") {
            return String(last.dropLast(3))
        }
        return last.isEmpty ? "无标题笔记" : last
    }

    // MARK: - Board (.gnxboard.json) Helpers

    public static func sanitizedBoardFilename(title: String, existingNames: Set<String> = []) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var stem = trimmed.isEmpty ? "无标题画板" : trimmed
        let invalidChars = CharacterSet(charactersIn: "/\\:*?\"<>|\r\n\t")
        stem = stem.components(separatedBy: invalidChars).joined(separator: "_")
        if stem.hasPrefix(".") {
            stem = "_" + stem.dropFirst()
        }
        if stem.count > 80 {
            stem = String(stem.prefix(80)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if stem.isEmpty {
            stem = "无标题画板"
        }
        let candidate = "\(stem).gnxboard.json"
        if !existingNames.contains(candidate) {
            return candidate
        }
        var n = 2
        while n < 500 {
            let alt = "\(stem) (\(n)).gnxboard.json"
            if !existingNames.contains(alt) {
                return alt
            }
            n += 1
        }
        return "\(stem)-\(Int(Date().timeIntervalSince1970)).gnxboard.json"
    }

    public static func boardStats(canvasData: GNXJSONValue?) -> (nodeCount: Int, edgeCount: Int) {
        guard let root = canvasData?.objectValue else { return (0, 0) }
        let nodes = root["nodes"]?.arrayValue?.count ?? 0
        let edges = root["edges"]?.arrayValue?.count ?? 0
        return (nodes, edges)
    }

    public static func boardSummaryLine(note: GnxNoteRecord) -> String {
        if note.kind == "board" {
            let stats = boardStats(canvasData: note.canvasData)
            if stats.nodeCount == 0 && stats.edgeCount == 0 {
                return "思维画板（空白）"
            }
            return "思维画板 · \(stats.nodeCount) 个节点 · \(stats.edgeCount) 条连线"
        }
        if note.kind == "sketch" {
            let strokes = note.canvasData?.objectValue?["strokes"]?.arrayValue?.count ?? 0
            return strokes > 0 ? "手写画板 · \(strokes) 笔" : "手写画板"
        }
        let trimmed = note.content.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "（空白笔记）" : note.content
    }

    private struct BoardExportEnvelope: Encodable {
        let format: String = "gnx-board-mirror"
        let version: Int = 1
        let id: String
        let title: String
        let kind: String
        let rev: Int
        let updatedAt: String
        let tags: [String]
        let content: String
        let canvasData: GNXJSONValue?
    }

    public static func formatBoardExportData(note: GnxNoteRecord) -> Data {
        let envelope = BoardExportEnvelope(
            id: note.id,
            title: note.title,
            kind: note.kind,
            rev: note.rev,
            updatedAt: note.updatedAt,
            tags: note.tags,
            content: note.content,
            canvasData: note.canvasData
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(envelope)) ?? Data("{}".utf8)
    }

    public static func formatBoardOutlineMarkdown(note: GnxNoteRecord) -> String {
        let heading = note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "无标题画板" : note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines: [String] = ["# \(heading)"]
        let body = note.content.trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty {
            lines.append("")
            lines.append(body)
        }
        if let root = note.canvasData?.objectValue,
           let nodes = root["nodes"]?.arrayValue, !nodes.isEmpty {
            lines.append("")
            lines.append("## 画板节点（\(nodes.count)）")
            for node in nodes {
                guard let obj = node.objectValue else { continue }
                let label = obj["text"]?.stringValue
                    ?? obj["label"]?.stringValue
                    ?? obj["title"]?.stringValue
                    ?? obj["fileName"]?.stringValue
                    ?? obj["url"]?.stringValue
                    ?? obj["location"]?.stringValue
                    ?? ""
                let clean = label.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    lines.append("- \(clean)")
                }
            }
            if let edges = root["edges"]?.arrayValue, !edges.isEmpty {
                lines.append("")
                lines.append("> 共 \(edges.count) 条连线")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func markdownToAppleNotesHtml(title: String, content: String) -> String {
        let cleanTitle = escapeHtml(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "无标题笔记" : title)
        let lines = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var html = "<div><b>\(cleanTitle)</b></div>"
        if lines.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            return html
        }
        html += "<div><br></div>"
        for line in lines {
            let escaped = escapeHtml(line)
            html += escaped.isEmpty ? "<div><br></div>" : "<div>\(escaped)</div>"
        }
        return html
    }

    public static func appleNotesHtmlToMarkdown(html: String, plaintext: String, fallbackName: String) -> (title: String, content: String) {
        let raw = plaintext.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = raw.components(separatedBy: "\n")
        let firstNonEmpty = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
        if let idx = firstNonEmpty {
            let title = lines[idx].trimmingCharacters(in: .whitespaces)
            var rest = Array(lines.dropFirst(idx + 1))
            if let r0 = rest.first, r0.trimmingCharacters(in: .whitespaces).isEmpty {
                rest.removeFirst()
            }
            return (title.isEmpty ? fallbackName : title, rest.joined(separator: "\n"))
        }
        let stripped = html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (fallbackName.isEmpty ? "Apple 备忘录" : fallbackName, stripped)
    }

    private static func escapeHtml(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

// MARK: - Optional macOS Apple Notes Bridge ("GNX" Folder)

public struct AppleNoteEntry: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let plaintext: String
    public let body: String
}

public protocol AppleNotesGateway: Sendable {
    func listGnxFolderNotes() async throws -> [AppleNoteEntry]
    func createNoteInGnxFolder(htmlBody: String) async throws -> AppleNoteEntry
    func updateNote(appleNoteId: String, htmlBody: String) async throws -> AppleNoteEntry?
}

public struct AppleNotesBridgeError: Error, LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public final class SystemAppleNotesGateway: AppleNotesGateway, @unchecked Sendable {
    private static let folderName = "GNX"

    public init() {}

    public func listGnxFolderNotes() async throws -> [AppleNoteEntry] {
        let jxa = """
        const app = Application('Notes');
        const acc = app.defaultAccount();
        let target = null;
        const folders = acc.folders();
        for (let i = 0; i < folders.length; i++) {
          if (folders[i].name() === '\(Self.folderName)') { target = folders[i]; break; }
        }
        if (!target) {
          target = app.Folder({ name: '\(Self.folderName)' });
          acc.folders.push(target);
        }
        const out = [];
        const notes = target.notes();
        for (let i = 0; i < notes.length; i++) {
          const n = notes[i];
          out.push({
            id: String(n.id()),
            name: String(n.name()),
            plaintext: String(n.plaintext()),
            body: String(n.body())
          });
        }
        JSON.stringify(out);
        """
        let out = try runJxa(jxa)
        guard let data = out.data(using: .utf8) else { return [] }
        return try JSONDecoder().decode([AppleNoteEntry].self, from: data)
    }

    public func createNoteInGnxFolder(htmlBody: String) async throws -> AppleNoteEntry {
        let encodedBody = try jsonStringLiteral(htmlBody)
        let jxa = """
        const app = Application('Notes');
        const acc = app.defaultAccount();
        let target = null;
        const folders = acc.folders();
        for (let i = 0; i < folders.length; i++) {
          if (folders[i].name() === '\(Self.folderName)') { target = folders[i]; break; }
        }
        if (!target) {
          target = app.Folder({ name: '\(Self.folderName)' });
          acc.folders.push(target);
        }
        const note = app.Note({ body: \(encodedBody) });
        target.notes.push(note);
        JSON.stringify({
          id: String(note.id()),
          name: String(note.name()),
          plaintext: String(note.plaintext()),
          body: String(note.body())
        });
        """
        let out = try runJxa(jxa)
        guard let data = out.data(using: .utf8) else {
            throw AppleNotesBridgeError("创建 Apple 备忘录返回为空")
        }
        return try JSONDecoder().decode(AppleNoteEntry.self, from: data)
    }

    public func updateNote(appleNoteId: String, htmlBody: String) async throws -> AppleNoteEntry? {
        let encodedId = try jsonStringLiteral(appleNoteId)
        let encodedBody = try jsonStringLiteral(htmlBody)
        let jxa = """
        const app = Application('Notes');
        const notes = app.notes.whose({ id: \(encodedId) })();
        if (notes.length > 0) {
          notes[0].body = \(encodedBody);
          JSON.stringify({
            id: String(notes[0].id()),
            name: String(notes[0].name()),
            plaintext: String(notes[0].plaintext()),
            body: String(notes[0].body())
          });
        } else {
          '';
        }
        """
        let out = try runJxa(jxa)
        guard !out.isEmpty, let data = out.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(AppleNoteEntry.self, from: data)
    }

    private func jsonStringLiteral(_ value: String) throws -> String {
        let data = try JSONEncoder().encode(value)
        return String(data: data, encoding: .utf8) ?? "\"\""
    }

    private func runJxa(_ script: String) throws -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-l", "JavaScript", "-"]
        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        try proc.run()
        if let data = script.data(using: .utf8) {
            inPipe.fileHandleForWriting.write(data)
        }
        try? inPipe.fileHandleForWriting.close()
        proc.waitUntilExit()

        let stdoutStr = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let stderrStr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if proc.terminationStatus != 0 {
            if stderrStr.contains("-1743") || stderrStr.lowercased().contains("not authorized") {
                throw AppleNotesBridgeError("请在「系统设置 → 隐私与安全性 → 自动化」中允许 GNX Sync 访问「备忘录」")
            }
            throw AppleNotesBridgeError(stderrStr.isEmpty ? "Apple 备忘录执行失败" : stderrStr)
        }
        return stdoutStr
    }
}

// MARK: - Notes Sync State & Coordinator

public struct NotesLinkRecord: Codable, Equatable, Sendable {
    public var noteId: String
    public var filename: String
    public var lastSyncedRev: Int
    public var lastSyncedSha256: String
    public var appleNoteId: String
    public var appleSyncedSha256: String
    public var appleRemoteRev: Int

    private enum CodingKeys: String, CodingKey {
        case noteId, filename, lastSyncedRev, lastSyncedSha256, appleNoteId, appleSyncedSha256, appleRemoteRev
    }

    public init(
        noteId: String,
        filename: String = "",
        lastSyncedRev: Int = 0,
        lastSyncedSha256: String = "",
        appleNoteId: String = "",
        appleSyncedSha256: String = "",
        appleRemoteRev: Int = 0
    ) {
        self.noteId = noteId
        self.filename = filename
        self.lastSyncedRev = lastSyncedRev
        self.lastSyncedSha256 = lastSyncedSha256
        self.appleNoteId = appleNoteId
        self.appleSyncedSha256 = appleSyncedSha256
        self.appleRemoteRev = appleRemoteRev
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        noteId = try c.decode(String.self, forKey: .noteId)
        filename = try c.decodeIfPresent(String.self, forKey: .filename) ?? ""
        lastSyncedRev = try c.decodeIfPresent(Int.self, forKey: .lastSyncedRev) ?? 0
        lastSyncedSha256 = try c.decodeIfPresent(String.self, forKey: .lastSyncedSha256) ?? ""
        appleNoteId = try c.decodeIfPresent(String.self, forKey: .appleNoteId) ?? ""
        appleSyncedSha256 = try c.decodeIfPresent(String.self, forKey: .appleSyncedSha256) ?? ""
        appleRemoteRev = try c.decodeIfPresent(Int.self, forKey: .appleRemoteRev) ?? 0
    }
}

public struct PersistedNotesIndex: Codable, Equatable, Sendable {
    public var links: [NotesLinkRecord]
    public init(links: [NotesLinkRecord] = []) {
        self.links = links
    }
}

public struct NotesSyncSummary: Equatable, Sendable {
    public var notes: [GnxNoteRecord] = []
    public var uploaded: Int = 0
    public var downloaded: Int = 0
    public var deletedLocal: Int = 0
    public var deletedRemote: Int = 0
    public var conflictsPreserved: Int = 0
    public var appleSynced: Int = 0
    public var warning: String = ""

    public init() {}
}

public actor NotesSyncCoordinator {
    private let indexFileURL: URL
    private let appleGateway: AppleNotesGateway
    private var index: PersistedNotesIndex

    public init(
        indexFileURL: URL? = nil,
        appleGateway: AppleNotesGateway = SystemAppleNotesGateway()
    ) {
        if let indexFileURL {
            self.indexFileURL = indexFileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            self.indexFileURL = appSupport.appendingPathComponent("GNXSync/notes_sync_index.json", isDirectory: false)
        }
        self.appleGateway = appleGateway
        if let data = try? Data(contentsOf: self.indexFileURL),
           let decoded = try? JSONDecoder().decode(PersistedNotesIndex.self, from: data) {
            self.index = decoded
        } else {
            self.index = PersistedNotesIndex()
        }
    }

    private func saveIndex() {
        let parent = indexFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        if let encoded = try? JSONEncoder().encode(index) {
            try? encoded.write(to: indexFileURL, options: .atomic)
        }
    }

    public func syncAll(
        config: NotesSyncConfig,
        deviceLabel: String,
        client: StorageClient
    ) async throws -> NotesSyncSummary {
        var summary = NotesSyncSummary()
        guard config.enabled else { return summary }

        var remotePayload = try await client.fetchNotes(sinceRev: 0, includeDeleted: true)
        var remoteById = Dictionary(uniqueKeysWithValues: remotePayload.notes.map { ($0.id, $0) })

        if config.syncMacNotes {
            let dirPath = config.effectiveNotesDirectoryPath()
            let dirURL = URL(fileURLWithPath: dirPath, isDirectory: true)
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

            let localFiles = scanMarkdownFiles(in: dirURL)
            var linksByNoteId = Dictionary(uniqueKeysWithValues: index.links.map { ($0.noteId, $0) })
            var linksByFilename: [String: NotesLinkRecord] = [:]
            for link in index.links where !link.filename.isEmpty && link.filename.lowercased().hasSuffix(".md") {
                linksByFilename[link.filename] = link
            }
            var usedFilenames = Set(localFiles.keys).union(scanBoardFilenames(in: dirURL))

            // 1. Handle local `.md` additions & modifications
            for (filename, fileData) in localFiles.sorted(by: { $0.key < $1.key }) {
                let text = String(data: fileData, encoding: .utf8) ?? ""
                let parsed = NotesFormatHelpers.parseTitleAndBodyFromMarkdown(text, fallbackFilename: filename)
                let formattedCanonical = NotesFormatHelpers.formatMarkdownFile(title: parsed.title, content: parsed.content)
                let localSha = PathSafety.sha256Hex(data: Data(formattedCanonical.utf8))

                if let existingLink = linksByFilename[filename] {
                    guard localSha != existingLink.lastSyncedSha256 else {
                        continue // Local file unchanged
                    }
                    let remoteNote = remoteById[existingLink.noteId]
                    if let r = remoteNote, !r.deleted, r.rev != existingLink.lastSyncedRev {
                        // Conflict: preserve local conflict copy & pull remote below
                        let conflictName = PathSafety.conflictCopyRelPath(filename, tag: PathSafety.conflictTagFromIso(r.updatedAt))
                        let conflictURL = dirURL.appendingPathComponent(conflictName, isDirectory: false)
                        try fileData.write(to: conflictURL, options: .atomic)
                        usedFilenames.insert(conflictName)
                        summary.conflictsPreserved += 1

                        let remoteFormatted = NotesFormatHelpers.formatMarkdownFile(title: r.title, content: r.content)
                        let rData = Data(remoteFormatted.utf8)
                        try rData.write(to: dirURL.appendingPathComponent(filename, isDirectory: false), options: .atomic)
                        var updatedLink = existingLink
                        updatedLink.lastSyncedRev = r.rev
                        updatedLink.lastSyncedSha256 = PathSafety.sha256Hex(data: rData)
                        linksByNoteId[r.id] = updatedLink
                        summary.downloaded += 1
                    } else if let r = remoteNote, r.deleted {
                        // Remote deleted while local modified: recreate as a new remote note so user data isn't lost
                        let created = try await client.upsertNote(
                            title: parsed.title,
                            kind: "markdown",
                            content: parsed.content,
                            sourceApp: "mac_md",
                            sourceDevice: deviceLabel
                        )
                        linksByNoteId.removeValue(forKey: r.id)
                        linksByNoteId[created.note.id] = NotesLinkRecord(
                            noteId: created.note.id,
                            filename: filename,
                            lastSyncedRev: created.note.rev,
                            lastSyncedSha256: localSha
                        )
                        remoteById[created.note.id] = created.note
                        summary.uploaded += 1
                    } else {
                        // Clean push local update
                        do {
                            let res = try await client.upsertNote(
                                id: existingLink.noteId,
                                title: parsed.title,
                                kind: "markdown",
                                content: parsed.content,
                                pinned: remoteNote?.pinned ?? false,
                                baseRev: existingLink.lastSyncedRev,
                                sourceApp: "mac_md",
                                sourceDevice: deviceLabel
                            )
                            var updatedLink = existingLink
                            updatedLink.lastSyncedRev = res.note.rev
                            updatedLink.lastSyncedSha256 = localSha
                            linksByNoteId[res.note.id] = updatedLink
                            remoteById[res.note.id] = res.note
                            summary.uploaded += 1
                        } catch let err as NoteConflictError {
                            let conflictTag = PathSafety.conflictTagFromIso(err.currentRecord?.updatedAt ?? PathSafety.nowIso())
                            let conflictName = PathSafety.conflictCopyRelPath(filename, tag: conflictTag)
                            try fileData.write(to: dirURL.appendingPathComponent(conflictName, isDirectory: false), options: .atomic)
                            usedFilenames.insert(conflictName)
                            summary.conflictsPreserved += 1
                            if let cur = err.currentRecord {
                                let remoteFormatted = NotesFormatHelpers.formatMarkdownFile(title: cur.title, content: cur.content)
                                let rData = Data(remoteFormatted.utf8)
                                try rData.write(to: dirURL.appendingPathComponent(filename, isDirectory: false), options: .atomic)
                                var updatedLink = existingLink
                                updatedLink.lastSyncedRev = cur.rev
                                updatedLink.lastSyncedSha256 = PathSafety.sha256Hex(data: rData)
                                linksByNoteId[cur.id] = updatedLink
                                remoteById[cur.id] = cur
                            }
                        }
                    }
                } else {
                    // Brand-new local `.md` file -> push to backend
                    let created = try await client.upsertNote(
                        title: parsed.title,
                        kind: "markdown",
                        content: parsed.content,
                        sourceApp: "mac_md",
                        sourceDevice: deviceLabel
                    )
                    linksByNoteId[created.note.id] = NotesLinkRecord(
                        noteId: created.note.id,
                        filename: filename,
                        lastSyncedRev: created.note.rev,
                        lastSyncedSha256: localSha
                    )
                    remoteById[created.note.id] = created.note
                    summary.uploaded += 1
                }
            }

            // 2. Detect local `.md` deletions (strictly ignore `.gnxboard.json` board mirrors)
            for link in index.links where !link.filename.isEmpty && link.filename.lowercased().hasSuffix(".md") {
                if localFiles[link.filename] == nil {
                    if let r = remoteById[link.noteId], !r.deleted, r.rev == link.lastSyncedRev {
                        _ = try? await client.deleteNote(id: r.id, baseRev: r.rev)
                        linksByNoteId.removeValue(forKey: r.id)
                        summary.deletedRemote += 1
                    } else if let r = remoteById[link.noteId], r.deleted {
                        linksByNoteId.removeValue(forKey: r.id)
                    }
                }
            }

            // 3. Apply remote changes & tombstones to local `.md` directory
            for note in remoteById.values where note.kind == "markdown" {
                let existingLink = linksByNoteId[note.id]
                if note.deleted {
                    if let link = existingLink, !link.filename.isEmpty, localFiles[link.filename] != nil {
                        try? FileManager.default.removeItem(at: dirURL.appendingPathComponent(link.filename, isDirectory: false))
                        summary.deletedLocal += 1
                    }
                    linksByNoteId.removeValue(forKey: note.id)
                    continue
                }

                let formatted = NotesFormatHelpers.formatMarkdownFile(title: note.title, content: note.content)
                let data = Data(formatted.utf8)
                let remoteLocalSha = PathSafety.sha256Hex(data: data)

                if let link = existingLink, !link.filename.isEmpty {
                    let targetURL = dirURL.appendingPathComponent(link.filename, isDirectory: false)
                    let diskMissing = !FileManager.default.fileExists(atPath: targetURL.path)
                    if diskMissing || link.lastSyncedRev != note.rev || link.lastSyncedSha256 != remoteLocalSha {
                        try data.write(to: targetURL, options: .atomic)
                        var nextLink = link
                        nextLink.lastSyncedRev = note.rev
                        nextLink.lastSyncedSha256 = remoteLocalSha
                        linksByNoteId[note.id] = nextLink
                        summary.downloaded += 1
                    }
                } else {
                    let filename = NotesFormatHelpers.sanitizedMarkdownFilename(title: note.title, existingNames: usedFilenames)
                    usedFilenames.insert(filename)
                    try data.write(to: dirURL.appendingPathComponent(filename, isDirectory: false), options: .atomic)
                    linksByNoteId[note.id] = NotesLinkRecord(
                        noteId: note.id,
                        filename: filename,
                        lastSyncedRev: note.rev,
                        lastSyncedSha256: remoteLocalSha
                    )
                    summary.downloaded += 1
                }
            }

            // 3b. Mirror remote `board` notes losslessly to `<title>.gnxboard.json` (read-only mirror; never deletes remote from disk removal)
            for note in remoteById.values where note.kind == "board" {
                let existingLink = linksByNoteId[note.id]
                if note.deleted {
                    if let link = existingLink, !link.filename.isEmpty, link.filename.lowercased().hasSuffix(".gnxboard.json") {
                        let targetURL = dirURL.appendingPathComponent(link.filename, isDirectory: false)
                        if FileManager.default.fileExists(atPath: targetURL.path) {
                            try? FileManager.default.removeItem(at: targetURL)
                            summary.deletedLocal += 1
                        }
                    }
                    linksByNoteId.removeValue(forKey: note.id)
                    continue
                }

                let data = NotesFormatHelpers.formatBoardExportData(note: note)
                let remoteLocalSha = PathSafety.sha256Hex(data: data)

                if let link = existingLink, !link.filename.isEmpty, link.filename.lowercased().hasSuffix(".gnxboard.json") {
                    let targetURL = dirURL.appendingPathComponent(link.filename, isDirectory: false)
                    let diskMissing = !FileManager.default.fileExists(atPath: targetURL.path)
                    if diskMissing || link.lastSyncedRev != note.rev || link.lastSyncedSha256 != remoteLocalSha {
                        try data.write(to: targetURL, options: .atomic)
                        var nextLink = link
                        nextLink.lastSyncedRev = note.rev
                        nextLink.lastSyncedSha256 = remoteLocalSha
                        linksByNoteId[note.id] = nextLink
                        summary.downloaded += 1
                    }
                } else {
                    let filename = NotesFormatHelpers.sanitizedBoardFilename(title: note.title, existingNames: usedFilenames)
                    usedFilenames.insert(filename)
                    try data.write(to: dirURL.appendingPathComponent(filename, isDirectory: false), options: .atomic)
                    linksByNoteId[note.id] = NotesLinkRecord(
                        noteId: note.id,
                        filename: filename,
                        lastSyncedRev: note.rev,
                        lastSyncedSha256: remoteLocalSha
                    )
                    summary.downloaded += 1
                }
            }

            index.links = Array(linksByNoteId.values).sorted { $0.noteId < $1.noteId }
            saveIndex()
        }

        // 4. Optional Apple Notes ("GNX" folder) sync
        if config.syncAppleNotes {
            do {
                let appleCount = try await syncAppleNotesFolder(deviceLabel: deviceLabel, client: client)
                summary.appleSynced = appleCount
            } catch {
                summary.warning = error.localizedDescription
            }
        }

        remotePayload = try await client.fetchNotes(sinceRev: 0, includeDeleted: false)
        summary.notes = remotePayload.notes.filter { !$0.deleted }
        return summary
    }

    private func appleEntryCanonicalHash(_ an: AppleNoteEntry) -> (title: String, content: String, sha: String) {
        let parsed = NotesFormatHelpers.appleNotesHtmlToMarkdown(
            html: an.body,
            plaintext: an.plaintext,
            fallbackName: an.name
        )
        let sha = PathSafety.sha256Hex(data: Data((parsed.title + "\n" + parsed.content).utf8))
        return (parsed.title, parsed.content, sha)
    }

    private func syncAppleNotesFolder(deviceLabel: String, client: StorageClient) async throws -> Int {
        var changed = 0
        let appleNotes = try await appleGateway.listGnxFolderNotes()
        let remoteSnap = try await client.fetchNotes(sinceRev: 0, includeDeleted: false)
        var remoteById = Dictionary(
            uniqueKeysWithValues: remoteSnap.notes.filter { !$0.deleted && $0.kind == "markdown" }.map { ($0.id, $0) }
        )

        var linksByAppleId: [String: NotesLinkRecord] = [:]
        var linksByNoteId = Dictionary(uniqueKeysWithValues: index.links.map { ($0.noteId, $0) })
        for link in index.links where !link.appleNoteId.isEmpty {
            linksByAppleId[link.appleNoteId] = link
        }
        let remoteByExternal = Dictionary(
            remoteById.values.filter { !$0.externalId.isEmpty }.map { ($0.externalId, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let appleIdsPresent = Set(appleNotes.map(\.id))

        for an in appleNotes {
            let parsed = appleEntryCanonicalHash(an)

            if let link = linksByAppleId[an.id] {
                if parsed.sha != link.appleSyncedSha256 {
                    let remoteNote = remoteById[link.noteId]
                    if let rn = remoteNote, link.appleRemoteRev > 0, rn.rev != link.appleRemoteRev {
                        // Diverged on both sides: preserve Apple Notes edit as new conflict note, let newer GNX note win primary
                        _ = try await client.upsertNote(
                            title: "\(parsed.title) (Apple 冲突副本)",
                            kind: "markdown",
                            content: parsed.content,
                            sourceApp: "apple_notes",
                            sourceDevice: deviceLabel
                        )
                        changed += 1
                    } else {
                        let res = try await client.upsertNote(
                            id: link.noteId,
                            title: parsed.title,
                            kind: "markdown",
                            content: parsed.content,
                            baseRev: link.appleRemoteRev > 0 ? link.appleRemoteRev : nil,
                            sourceApp: "apple_notes",
                            sourceDevice: deviceLabel,
                            externalId: an.id
                        )
                        var upd = link
                        upd.lastSyncedRev = res.note.rev
                        upd.appleRemoteRev = res.note.rev
                        upd.appleSyncedSha256 = parsed.sha
                        linksByNoteId[res.note.id] = upd
                        remoteById[res.note.id] = res.note
                        changed += 1
                    }
                }
            } else if let matchedRemote = remoteByExternal[an.id] {
                var upd = linksByNoteId[matchedRemote.id] ?? NotesLinkRecord(noteId: matchedRemote.id)
                upd.appleNoteId = an.id
                upd.appleSyncedSha256 = parsed.sha
                upd.appleRemoteRev = matchedRemote.rev
                linksByNoteId[matchedRemote.id] = upd
            } else {
                let res = try await client.upsertNote(
                    title: parsed.title,
                    kind: "markdown",
                    content: parsed.content,
                    sourceApp: "apple_notes",
                    sourceDevice: deviceLabel,
                    externalId: an.id
                )
                var link = linksByNoteId[res.note.id] ?? NotesLinkRecord(noteId: res.note.id)
                link.lastSyncedRev = res.note.rev
                link.appleRemoteRev = res.note.rev
                link.appleNoteId = an.id
                link.appleSyncedSha256 = parsed.sha
                linksByNoteId[res.note.id] = link
                remoteById[res.note.id] = res.note
                changed += 1
            }
        }

        // Push active GNX markdown notes down to Apple Notes "GNX" folder if missing or updated remotely
        for rn in remoteById.values {
            let html = NotesFormatHelpers.markdownToAppleNotesHtml(title: rn.title, content: rn.content)
            let canonicalSha = PathSafety.sha256Hex(data: Data((rn.title + "\n" + rn.content).utf8))
            var link = linksByNoteId[rn.id] ?? NotesLinkRecord(noteId: rn.id)
            if !link.appleNoteId.isEmpty && appleIdsPresent.contains(link.appleNoteId) {
                if link.appleRemoteRev != rn.rev {
                    let updatedEntry = try await appleGateway.updateNote(appleNoteId: link.appleNoteId, htmlBody: html)
                    link.appleSyncedSha256 = updatedEntry.map { appleEntryCanonicalHash($0).sha } ?? canonicalSha
                    link.appleRemoteRev = rn.rev
                    linksByNoteId[rn.id] = link
                    changed += 1
                }
            } else if rn.externalId.isEmpty {
                let created = try await appleGateway.createNoteInGnxFolder(htmlBody: html)
                link.appleNoteId = created.id
                link.appleSyncedSha256 = appleEntryCanonicalHash(created).sha
                link.appleRemoteRev = rn.rev
                linksByNoteId[rn.id] = link
                changed += 1
            }
        }

        index.links = Array(linksByNoteId.values).sorted { $0.noteId < $1.noteId }
        saveIndex()
        return changed
    }

    private func scanMarkdownFiles(in dirURL: URL) -> [String: Data] {
        var result: [String: Data] = [:]
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return result
        }
        for url in items {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            let name = url.lastPathComponent
            guard name.lowercased().hasSuffix(".md") else { continue }
            if let data = try? Data(contentsOf: url) {
                result[name] = data
            }
        }
        return result
    }

    private func scanBoardFilenames(in dirURL: URL) -> Set<String> {
        var names: Set<String> = []
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return names
        }
        for url in items {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            let name = url.lastPathComponent
            if name.lowercased().hasSuffix(".gnxboard.json") {
                names.insert(name)
            }
        }
        return names
    }
}
