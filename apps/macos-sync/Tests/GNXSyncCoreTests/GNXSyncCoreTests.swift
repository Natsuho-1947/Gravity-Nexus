import Foundation
import Testing
@testable import GNXSyncCore

private final class InMemoryStorageServer: StorageTransport, @unchecked Sendable {
    struct StoredFile {
        var meta: FileMeta
        var bytes: Data
    }

    struct UploadSession {
        var id: String
        var name: String
        var mimeType: String
        var totalSize: Int64
        var chunkSize: Int
        var totalChunks: Int
        var expectedSha256: String
        var fileId: String
        var baseRev: Int
        var chunks: [Int: Data] = [:]
    }

    private let lock = NSLock()
    var files: [String: StoredFile] = [:]
    var sessions: [String: UploadSession] = [:]
    var cancelledUploadIds: [String] = []
    var forceChunkHashMismatchOnFirstPut = false
    var nextIdCounter = 1
    var clipboardRev = 0
    var clipboardHistory: [ClipboardEntry] = []
    var notesRev = 0
    var notesById: [String: GnxNoteRecord] = [:]

    func seedFile(id: String, name: String, text: String, rev: Int = 1) {
        lock.lock()
        defer { lock.unlock() }
        let data = Data(text.utf8)
        let meta = FileMeta(
            id: id,
            name: name,
            size: Int64(data.count),
            mimeType: PathSafety.mimeType(forRelPath: name),
            sha256: PathSafety.sha256Hex(data: data),
            rev: rev,
            createdAt: "2026-12-17T00:00:00.000Z",
            updatedAt: "2026-12-17T00:00:00.000Z"
        )
        files[id] = StoredFile(meta: meta, bytes: data)
    }

    func send(
        method: String,
        path: String,
        headers: [String: String],
        body: Data?
    ) async throws -> StorageResponse {
        try handleSync(method: method, path: path, headers: headers, body: body)
    }

    private func handleSync(
        method: String,
        path: String,
        headers: [String: String],
        body: Data?
    ) throws -> StorageResponse {
        lock.lock()
        defer { lock.unlock() }

        if path == "/health" {
            return StorageResponse(status: 200, body: Data("{\"status\":\"ok\"}".utf8))
        }
        if path == "/workspace/status" {
            return StorageResponse(status: 200, body: Data("{\"workspaceName\":\"Gravity Nexus\"}".utf8))
        }
        if path == "/files" && method == "GET" {
            let list = FileListPayload(files: files.values.map(\.meta).sorted { $0.name < $1.name })
            let data = try JSONEncoder().encode(list)
            return StorageResponse(status: 200, body: data)
        }
        if path == "/files/uploads" && method == "POST" {
            let json = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: Any] ?? [:]
            let name = json["name"] as? String ?? ""
            let mimeType = json["mimeType"] as? String ?? "application/octet-stream"
            let totalSize = Int64((json["totalSize"] as? NSNumber)?.int64Value ?? 0)
            let chunkSize = Int((json["chunkSize"] as? NSNumber)?.intValue ?? 512 * 1024)
            let expectedSha = (json["expectedSha256"] as? String ?? "").lowercased()
            let fileId = json["fileId"] as? String ?? ""
            let baseRev = Int((json["baseRev"] as? NSNumber)?.intValue ?? -1)
            let totalChunks = max(1, Int(ceil(Double(totalSize) / Double(max(1, chunkSize)))))
            let uid = "up-\(nextIdCounter)"
            nextIdCounter += 1
            sessions[uid] = UploadSession(
                id: uid,
                name: name,
                mimeType: mimeType,
                totalSize: totalSize,
                chunkSize: chunkSize,
                totalChunks: totalChunks,
                expectedSha256: expectedSha,
                fileId: fileId,
                baseRev: baseRev
            )
            let info = UploadSessionInfo(uploadId: uid, chunkSize: chunkSize, totalChunks: totalChunks, uploadedIndices: [])
            return StorageResponse(status: 201, body: try JSONEncoder().encode(info))
        }

        if path.hasPrefix("/files/uploads/") {
            let tail = String(path.dropFirst("/files/uploads/".count))
            let parts = tail.split(separator: "/").map(String.init)
            if parts.count == 1 {
                let uid = parts[0]
                if method == "GET" {
                    guard let s = sessions[uid] else {
                        return StorageResponse(status: 404, body: Data("{\"error\":{\"code\":\"UPLOAD_NOT_FOUND\"}}".utf8))
                    }
                    let info = UploadSessionInfo(
                        uploadId: uid,
                        chunkSize: s.chunkSize,
                        totalChunks: s.totalChunks,
                        uploadedIndices: s.chunks.keys.sorted()
                    )
                    return StorageResponse(status: 200, body: try JSONEncoder().encode(info))
                }
                if method == "DELETE" {
                    sessions.removeValue(forKey: uid)
                    cancelledUploadIds.append(uid)
                    return StorageResponse(status: 200, body: Data("{\"ok\":true}".utf8))
                }
            } else if parts.count == 3 && parts[1] == "chunks" && method == "PUT" {
                let uid = parts[0]
                let index = Int(parts[2]) ?? -1
                if forceChunkHashMismatchOnFirstPut {
                    forceChunkHashMismatchOnFirstPut = false
                    return StorageResponse(status: 400, body: Data("{\"error\":{\"code\":\"HASH_MISMATCH\",\"message\":\"Chunk SHA-256 mismatch.\"}}".utf8))
                }
                guard var s = sessions[uid] else {
                    return StorageResponse(status: 404)
                }
                s.chunks[index] = body ?? Data()
                sessions[uid] = s
                return StorageResponse(status: 200, body: Data("{\"ok\":true}".utf8))
            } else if parts.count == 2 && parts[1] == "complete" && method == "POST" {
                let uid = parts[0]
                guard let s = sessions[uid] else {
                    return StorageResponse(status: 404)
                }
                var assembled = Data()
                for idx in 0..<s.totalChunks {
                    assembled.append(s.chunks[idx] ?? Data())
                }
                let actualSha = PathSafety.sha256Hex(data: assembled)
                if !s.expectedSha256.isEmpty && s.expectedSha256 != actualSha {
                    return StorageResponse(status: 400, body: Data("{\"error\":{\"code\":\"HASH_MISMATCH\",\"message\":\"SHA-256 mismatch\"}}".utf8))
                }
                let targetId: String
                let newRev: Int
                if !s.fileId.isEmpty {
                    guard let existing = files[s.fileId] else {
                        return StorageResponse(status: 404)
                    }
                    if existing.meta.rev != s.baseRev {
                        return StorageResponse(status: 409, body: Data("{\"error\":{\"code\":\"REV_CONFLICT\"}}".utf8))
                    }
                    targetId = s.fileId
                    newRev = existing.meta.rev + 1
                } else {
                    targetId = "file-\(nextIdCounter)"
                    nextIdCounter += 1
                    newRev = 1
                }
                let meta = FileMeta(
                    id: targetId,
                    name: s.name,
                    size: Int64(assembled.count),
                    mimeType: s.mimeType,
                    sha256: actualSha,
                    rev: newRev,
                    createdAt: "2026-12-17T01:00:00.000Z",
                    updatedAt: "2026-12-17T01:00:00.000Z"
                )
                files[targetId] = StoredFile(meta: meta, bytes: assembled)
                sessions.removeValue(forKey: uid)
                return StorageResponse(status: 201, body: try JSONEncoder().encode(meta))
            }
        }

        if path.hasPrefix("/files/") && path.hasSuffix("/content") && method == "GET" {
            let trimmed = String(path.dropFirst("/files/".count).dropLast("/content".count))
            guard let stored = files[trimmed] else {
                return StorageResponse(status: 404)
            }
            return StorageResponse(
                status: 200,
                headers: [
                    "X-File-Sha256": stored.meta.sha256,
                    "X-File-Rev": String(stored.meta.rev)
                ],
                body: stored.bytes
            )
        }

        if path.hasPrefix("/files/") && method == "DELETE" {
            let fid = String(path.dropFirst("/files/".count))
            files.removeValue(forKey: fid)
            return StorageResponse(status: 200, body: Data("{\"ok\":true}".utf8))
        }

        if path == "/clipboard" && method == "GET" {
            let snap = ClipboardSnapshot(rev: clipboardRev, latest: clipboardHistory.first, history: clipboardHistory)
            return StorageResponse(status: 200, body: try JSONEncoder().encode(snap))
        }

        if path == "/clipboard" && (method == "POST" || method == "PUT") {
            let json = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: Any] ?? [:]
            let text = json["text"] as? String ?? ""
            let sourceDevice = json["sourceDevice"] as? String ?? "Unknown"
            let sourcePlatform = json["sourcePlatform"] as? String ?? "macos"
            let sha = PathSafety.sha256Hex(data: Data(text.utf8))
            if let existing = clipboardHistory.first, existing.sha256 == sha {
                let res = ClipboardPushResult(ok: true, deduplicated: true, rev: clipboardRev, latest: existing, history: clipboardHistory)
                return StorageResponse(status: 200, body: try JSONEncoder().encode(res))
            }
            clipboardRev += 1
            let entry = ClipboardEntry(
                id: "clip-\(clipboardRev)",
                rev: clipboardRev,
                text: text,
                sha256: sha,
                sourceDevice: sourceDevice,
                sourcePlatform: sourcePlatform,
                createdAt: "2026-12-17T08:00:00.000Z",
                expiresAt: "2026-12-17T09:00:00.000Z"
            )
            clipboardHistory.removeAll { $0.sha256 == sha }
            clipboardHistory.insert(entry, at: 0)
            let res = ClipboardPushResult(ok: true, deduplicated: false, rev: clipboardRev, latest: entry, history: clipboardHistory)
            return StorageResponse(status: 200, body: try JSONEncoder().encode(res))
        }

        if path == "/clipboard" && method == "DELETE" {
            clipboardRev += 1
            clipboardHistory = []
            let snap = ClipboardSnapshot(rev: clipboardRev, latest: nil, history: [])
            return StorageResponse(status: 200, body: try JSONEncoder().encode(snap))
        }

        if path.hasPrefix("/notes") {
            if method == "GET" {
                let list = NotesListPayload(
                    registryRev: notesRev,
                    notes: Array(notesById.values).sorted { $0.rev > $1.rev }
                )
                return StorageResponse(status: 200, body: try JSONEncoder().encode(list))
            }
            if path == "/notes" && method == "POST" {
                let json = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: Any] ?? [:]
                let rawId = json["id"] as? String ?? ""
                let title = (json["title"] as? String ?? "").isEmpty ? "无标题笔记" : (json["title"] as? String ?? "")
                let content = json["content"] as? String ?? ""
                let kind = json["kind"] as? String ?? "markdown"
                let baseRev = (json["baseRev"] as? NSNumber)?.intValue
                let externalId = json["externalId"] as? String ?? ""
                let sourceApp = json["sourceApp"] as? String ?? "gnx"

                if !rawId.isEmpty, let existing = notesById[rawId] {
                    if let baseRev, existing.rev != baseRev {
                        let errBody: [String: Any] = [
                            "error": [
                                "code": "REV_CONFLICT",
                                "message": "conflict",
                                "currentRecord": try JSONSerialization.jsonObject(with: try JSONEncoder().encode(existing))
                            ]
                        ]
                        return StorageResponse(status: 409, body: try JSONSerialization.data(withJSONObject: errBody))
                    }
                    notesRev += 1
                    let upd = GnxNoteRecord(
                        id: rawId,
                        title: title,
                        kind: kind,
                        content: content,
                        pinned: existing.pinned,
                        sourceApp: sourceApp,
                        externalId: externalId.isEmpty ? existing.externalId : externalId,
                        rev: notesRev,
                        deleted: false,
                        createdAt: existing.createdAt,
                        updatedAt: "2026-12-18T12:00:00.000Z",
                        sha256: PathSafety.sha256Hex(data: Data((title + content).utf8))
                    )
                    notesById[rawId] = upd
                    let resp = NoteMutationResponse(ok: true, created: false, deduplicated: false, registryRev: notesRev, note: upd)
                    return StorageResponse(status: 200, body: try JSONEncoder().encode(resp))
                } else {
                    notesRev += 1
                    let nid = rawId.isEmpty ? "note_\(notesRev)" : rawId
                    let created = GnxNoteRecord(
                        id: nid,
                        title: title,
                        kind: kind,
                        content: content,
                        sourceApp: sourceApp,
                        externalId: externalId,
                        rev: notesRev,
                        deleted: false,
                        createdAt: "2026-12-18T12:00:00.000Z",
                        updatedAt: "2026-12-18T12:00:00.000Z",
                        sha256: PathSafety.sha256Hex(data: Data((title + content).utf8))
                    )
                    notesById[nid] = created
                    let resp = NoteMutationResponse(ok: true, created: true, deduplicated: false, registryRev: notesRev, note: created)
                    return StorageResponse(status: 201, body: try JSONEncoder().encode(resp))
                }
            }
            if path.hasPrefix("/notes/") && method == "DELETE" {
                let rawTail = String(path.dropFirst("/notes/".count))
                let noteId = rawTail.components(separatedBy: "?").first ?? ""
                if let existing = notesById[noteId] {
                    notesRev += 1
                    let tomb = GnxNoteRecord(
                        id: existing.id,
                        title: existing.title,
                        kind: existing.kind,
                        content: "",
                        sourceApp: existing.sourceApp,
                        externalId: existing.externalId,
                        rev: notesRev,
                        deleted: true,
                        createdAt: existing.createdAt,
                        updatedAt: "2026-12-18T12:01:00.000Z"
                    )
                    notesById[noteId] = tomb
                    let resp = NoteMutationResponse(ok: true, created: false, deduplicated: false, registryRev: notesRev, note: tomb)
                    return StorageResponse(status: 200, body: try JSONEncoder().encode(resp))
                }
                return StorageResponse(status: 404)
            }
        }

        return StorageResponse(status: 404)
    }
}

private func makeTempDir() throws -> URL {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("gnx-mac-sync-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

@Suite("GNXSyncCore Tests")
struct GNXSyncCoreTests {
    @Test("Path safety & conflict naming parity with HarmonyOS")
    func pathSafetyAndConflictCopyNamingParity() {
        #expect(PathSafety.normalizeRelPath("docs\\sub/readme.md") == "docs/sub/readme.md")
        #expect(PathSafety.normalizeRelPath(" /a//b/ ") == "a/b")
        #expect(PathSafety.normalizeRelPath("../secret.txt") == "")
        #expect(PathSafety.normalizeRelPath("docs/./note.md") == "")
        #expect(PathSafety.normalizeRelPath("bad\u{0}name") == "")

        #expect(
            PathSafety.conflictCopyRelPath("docs/note.md", tag: "20261217-1200")
            == "docs/note (conflict 20261217-1200).md"
        )
        #expect(
            PathSafety.conflictCopyRelPath("README", tag: "20261217-1200")
            == "README (conflict 20261217-1200)"
        )
    }

    @Test("GNX 6 palettes & follow-system theme resolution")
    func themePalettesAndFollowSystemResolution() {
        #expect(GNXTheme.palettes.count == 6)
        #expect(GNXTheme.palette(id: "warm_gold").accentHex == "#B8860B")
        #expect(GNXTheme.palette(id: "obsidian_violet").accentHex == "#A78BFA")
        #expect(GNXTheme.palette(id: "titanium_silver").onAccentHex == "#111215")

        let followCfg = ThemeConfig(
            themeId: "warm_gold",
            followSystem: true,
            lastLightThemeId: "glacier_blue",
            lastDarkThemeId: "pine_terminal"
        )
        #expect(GNXTheme.resolvePalette(config: followCfg, systemIsDark: false).id == "glacier_blue")
        #expect(GNXTheme.resolvePalette(config: followCfg, systemIsDark: true).id == "pine_terminal")

        let manualCfg = ThemeConfig(themeId: "obsidian_violet", followSystem: false)
        #expect(GNXTheme.resolvePalette(config: manualCfg, systemIsDark: false).id == "obsidian_violet")
    }

    @Test("Atomic state persistence & clipboard/notes switches round-trip")
    func stateStoreAtomicRoundTripWithExtensionSwitches() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SyncStateStore(directoryURL: dir)
        store.update { state in
            state.config.rootDir = "/tmp/gnx-folder"
            state.config.accountName = "Natsuho"
            state.config.deviceLabel = "Mac mini"
            state.theme.glassStyle = .clear
            state.extensions.clipboard.enabled = true
            state.extensions.clipboard.syncTextOnly = false
            state.extensions.notes.enabled = true
            state.extensions.notes.syncGnxNotes = true
            state.extensions.notes.syncHarmonyNotes = true
            state.extensions.notes.syncMacNotes = false
        }

        let reloaded = SyncStateStore(directoryURL: dir).load()
        #expect(reloaded.config.rootDir == "/tmp/gnx-folder")
        #expect(reloaded.config.accountName == "Natsuho")
        #expect(reloaded.theme.glassStyle == .clear)
        #expect(reloaded.extensions.clipboard.enabled)
        #expect(!reloaded.extensions.clipboard.syncTextOnly)
        #expect(reloaded.extensions.notes.enabled)
        #expect(reloaded.extensions.notes.syncHarmonyNotes)
        #expect(!reloaded.extensions.notes.syncMacNotes)
    }

    @Test("Chunked upload & mismatch cancels upload session cleanly")
    func storageClientChunkedUploadAndMismatchCancelCleanup() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SyncStateStore(directoryURL: dir)
        let server = InMemoryStorageServer()
        let client = StorageClient(transport: server, stateStore: store)

        let payloadFile = dir.appendingPathComponent("big.txt")
        let content = String(repeating: "GNX-SYNC-CHUNK-", count: 10)
        try Data(content.utf8).write(to: payloadFile)

        server.forceChunkHashMismatchOnFirstPut = true
        do {
            _ = try await client.uploadFileChunked(fileURL: payloadFile, relPath: "big.txt", chunkSize: 16)
            Issue.record("Expected chunk hash mismatch error")
        } catch let err as StorageApiError {
            #expect(err.code == "HASH_MISMATCH")
        }
        #expect(server.cancelledUploadIds.count == 1)
        #expect(store.load().uploadSessions.isEmpty)

        let meta = try await client.uploadFileChunked(fileURL: payloadFile, relPath: "big.txt", chunkSize: 16)
        #expect(meta.name == "big.txt")
        #expect(meta.rev == 1)
        #expect(meta.sha256 == PathSafety.sha256Hex(data: Data(content.utf8)))
    }

    @Test("4-way folder sync, conflict copy resolution & synced/unsynced classification")
    func folderSyncEngineUploadDownloadConflictAndInspection() async throws {
        let stateDir = try makeTempDir()
        let syncRoot = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: stateDir)
            try? FileManager.default.removeItem(at: syncRoot)
        }

        let store = SyncStateStore(directoryURL: stateDir)
        let server = InMemoryStorageServer()

        store.update { state in
            state.config.enabled = true
            state.config.rootDir = syncRoot.path
        }

        try Data("hello mac sync".utf8).write(to: syncRoot.appendingPathComponent("hello.txt"))
        let subDir = syncRoot.appendingPathComponent("docs", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        try Data("# Note".utf8).write(to: subDir.appendingPathComponent("plan.md"))
        try Data().write(to: syncRoot.appendingPathComponent("empty.txt"))
        try Data("junk".utf8).write(to: syncRoot.appendingPathComponent(".DS_Store"))

        let engine = FolderSyncEngine(store: store, transportFactory: { _ in server })

        _ = await engine.scanAndEnqueue()
        let before = await engine.inspectWorkspace()
        #expect(before.syncedRows.isEmpty)
        #expect(before.unsyncedRows.filter { $0.state == .unsyncedLocal }.map(\.relPath) == ["docs/plan.md", "hello.txt"])
        #expect(before.unsyncedRows.filter { $0.state == .skippedEmpty }.map(\.relPath) == ["empty.txt"])

        server.seedFile(id: "folds-1", name: "from-folds.md", text: "from HarmonyOS", rev: 1)

        let s1 = await engine.syncNow()
        #expect(s1.uploaded == 2)
        #expect(s1.downloaded == 1)
        #expect(s1.conflicts == 0)
        #expect(s1.skippedEmpty == 1)

        let downloadedText = try String(contentsOf: syncRoot.appendingPathComponent("from-folds.md"), encoding: .utf8)
        #expect(downloadedText == "from HarmonyOS")

        let after = await engine.inspectWorkspace()
        #expect(after.syncedRows.map(\.relPath) == ["docs/plan.md", "from-folds.md", "hello.txt"])
        #expect(after.unsyncedRows.filter { $0.state == .unsyncedLocal }.isEmpty)

        try Data("mac-local-edit".utf8).write(to: syncRoot.appendingPathComponent("from-folds.md"))
        server.seedFile(id: "folds-1", name: "from-folds.md", text: "folds-remote-edit", rev: 2)

        let s2 = await engine.syncNow()
        #expect(s2.conflictsAdded == 1)
        #expect(s2.conflicts == 1)

        let inspectionConflict = await engine.inspectWorkspace()
        #expect(inspectionConflict.conflictRows.count == 1)
        let conflictId = inspectionConflict.conflictRows[0].conflictId

        let res = try await engine.resolveConflict(conflictId: conflictId, action: .saveCopy)
        #expect(res.downloaded == 1)
        let resolvedMain = try String(contentsOf: syncRoot.appendingPathComponent("from-folds.md"), encoding: .utf8)
        #expect(resolvedMain == "folds-remote-edit")

        let allFiles = try FileManager.default.contentsOfDirectory(atPath: syncRoot.path)
        let conflictCopy = allFiles.first { $0.hasPrefix("from-folds (conflict ") && $0.hasSuffix(").md") }
        let copyName = try #require(conflictCopy)
        let copyText = try String(contentsOf: syncRoot.appendingPathComponent(copyName), encoding: .utf8)
        #expect(copyText == "mac-local-edit")
    }

    @Test("Clipboard Sync: push, anti-echo dedup, pull auto-write & clear")
    func clipboardSyncAntiEchoAndPull() async throws {
        let server = InMemoryStorageServer()
        let client = StorageClient(transport: server)
        let coordinator = ClipboardSyncCoordinator()
        let cfg = ClipboardSyncConfig(enabled: true, syncTextOnly: true, autoWriteToPasteboard: true, retentionMinutes: 60)

        let pushed = try await coordinator.pushIfChanged(
            text: "Hello Fold S",
            config: cfg,
            deviceLabel: "Mac mini",
            client: client
        )
        #expect(pushed?.rev == 1)
        #expect(pushed?.deduplicated == false)

        // Same text again from local must short-circuit without redundant push.
        let skipped = try await coordinator.pushIfChanged(
            text: "Hello Fold S",
            config: cfg,
            deviceLabel: "Mac mini",
            client: client
        )
        #expect(skipped == nil)

        // Pull right after own push should NOT echo back locally.
        let selfPull = try await coordinator.pullRemote(config: cfg, deviceLabel: "Mac mini", client: client)
        #expect(selfPull.textToApplyLocally == nil)

        // Remote device pushes new content -> pull returns textToApplyLocally!
        _ = try await client.pushClipboard(text: "From Fold S", sourceDevice: "Fold S", sourcePlatform: "harmonyos")
        let remotePull = try await coordinator.pullRemote(config: cfg, deviceLabel: "Mac mini", client: client)
        #expect(remotePull.textToApplyLocally == "From Fold S")
        #expect(remotePull.snapshot.rev == 2)

        // Repeating pull does not re-apply same revision.
        let repeatPull = try await coordinator.pullRemote(config: cfg, deviceLabel: "Mac mini", client: client)
        #expect(repeatPull.textToApplyLocally == nil)

        // Re-copying previously pushed local text AFTER remote overwrote latest must push again!
        let rePushed = try await coordinator.pushIfChanged(
            text: "Hello Fold S",
            config: cfg,
            deviceLabel: "Mac mini",
            client: client
        )
        #expect(rePushed != nil)
        #expect(rePushed?.rev == 3)

        let cleared = try await client.clearClipboard()
        #expect(cleared.rev == 4)
        #expect(cleared.latest == nil)

        // Switching to a fresh backend starting at rev=1 must still auto-apply!
        let freshServer = InMemoryStorageServer()
        let freshClient = StorageClient(transport: freshServer)
        _ = try await freshClient.pushClipboard(text: "Fresh Reset", sourceDevice: "Fold S", sourcePlatform: "harmonyos")
        let resetPull = try await coordinator.pullRemote(config: cfg, deviceLabel: "Mac mini", client: freshClient)
        #expect(resetPull.snapshot.rev == 1)
        #expect(resetPull.textToApplyLocally == "Fresh Reset")
    }

    @Test("SSE Frame Parser: parses CJK chunked events, pings, and multi-line data")
    func sseFrameParserHandlesSplitChunksAndPings() throws {
        var parser = SSEFrameParser()
        let raw1 = Data("retry: 3000\n\n: ping\r\nevent: clipboard\ndata: {\"rev\":4".utf8)
        let raw2 = Data(",\"text\":\"你好 Fold S\"}\r\n\r\nevent: cleared\ndata: {\"rev\":5}\n\n".utf8)

        let frames1 = parser.feed(raw1)
        #expect(frames1.isEmpty)

        let frames2 = parser.feed(raw2)
        #expect(frames2.count == 2)
        #expect(frames2[0].event == "clipboard")
        #expect(frames2[0].data == "{\"rev\":4,\"text\":\"你好 Fold S\"}")
        #expect(frames2[1].event == "cleared")
        #expect(frames2[1].data == "{\"rev\":5}")
        #expect(parser.finish().isEmpty)
    }

    @Test("Pasteboard filtering: blocks concealed secrets, file URLs & oversize text")
    func pasteboardPrivacyAndSizeFiltering() {
        #expect(PasteboardFiltering.isSafeTextToSync(text: "hello", typeIdentifiers: ["public.utf8-plain-text"], syncTextOnly: true))
        #expect(!PasteboardFiltering.isSafeTextToSync(text: "", typeIdentifiers: ["public.utf8-plain-text"], syncTextOnly: true))
        #expect(!PasteboardFiltering.isSafeTextToSync(
            text: "secret-pw",
            typeIdentifiers: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"],
            syncTextOnly: true
        ))
        #expect(!PasteboardFiltering.isSafeTextToSync(
            text: "document.pdf",
            typeIdentifiers: ["public.utf8-plain-text", "public.file-url"],
            syncTextOnly: true
        ))
        #expect(!PasteboardFiltering.isSafeTextToSync(
            text: String(repeating: "a", count: 49 * 1024),
            typeIdentifiers: ["public.utf8-plain-text"],
            syncTextOnly: true
        ))
    }

    @Test("Backend network config & Built-in Lucky dual-mode switches")
    func backendNetworkConfigAndDdnsDefaults() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let netStore = BackendNetworkConfigStore(directoryURL: dir)
        let initial = netStore.load()
        #expect(initial.lanPort == 8765)
        #expect(initial.publicAccess.enabled == false)
        #expect(initial.publicAccess.ddns.enabled == false)
        #expect(initial.publicAccess.httpsPort == 18443)
        #expect(initial.publicAccess.publicBaseURL == "")

        var updated = initial
        updated.authToken = "gnx_custom_secret_token"
        updated.publicAccess.enabled = true
        updated.publicAccess.domain = "gnx.example.com"
        updated.publicAccess.httpsPort = 18443
        updated.publicAccess.ddns.enabled = false
        netStore.save(updated)

        let reloaded = netStore.load()
        #expect(reloaded.publicAccess.enabled == true)
        #expect(reloaded.publicAccess.ddns.enabled == false)
        #expect(reloaded.publicAccess.publicBaseURL == "https://gnx.example.com:18443")

        var stdPort = updated
        stdPort.publicAccess.httpsPort = 443
        #expect(stdPort.publicAccess.publicBaseURL == "https://gnx.example.com")

        // Verify legacy DDNS config JSON decodes cleanly and new metadata fields round-trip
        let legacyNetworkJSON = """
        {
          "lanPort": 8765,
          "authToken": "tok",
          "publicAccess": {
            "enabled": true,
            "domain": "gnx.example.com",
            "httpsPort": 18443,
            "tlsMode": "acme_dns01",
            "customCertPath": "",
            "customKeyPath": "",
            "acmeEmail": "",
            "acmeDirectory": "letsencrypt",
            "dnsProvider": "cloudflare",
            "dnsToken": "",
            "dnsKeyId": "",
            "dnsKeySecret": "",
            "ddns": {
              "enabled": true,
              "recordType": "A",
              "intervalSec": 300,
              "lastPublicIpv4": "114.114.114.114",
              "lastPublicIpv6": "",
              "lastUpdatedAt": "2026-12-18T00:00:00Z",
              "lastStatus": "ok"
            },
            "certStatus": {
              "issuedDomain": "",
              "expiresAt": "",
              "lastRenewAt": "",
              "lastStatus": ""
            }
          }
        }
        """
        let decodedLegacy = try JSONDecoder().decode(BackendNetworkConfig.self, from: Data(legacyNetworkJSON.utf8))
        #expect(decodedLegacy.publicAccess.ddns.enabled == true)
        #expect(decodedLegacy.publicAccess.ddns.lastPublicIpv4 == "114.114.114.114")
        #expect(decodedLegacy.publicAccess.ddns.extraDomains == nil)

        updated.publicAccess.ddns.extraDomains = ["nas.example.com"]
        updated.publicAccess.ddns.lastSyncedTarget = "target-v1"
        updated.publicAccess.ddns.lastDnsSyncAt = "2026-12-18T01:00:00Z"
        netStore.save(updated)
        let reloadedRich = netStore.load()
        #expect(reloadedRich.publicAccess.ddns.extraDomains == ["nas.example.com"])
        #expect(reloadedRich.publicAccess.ddns.lastSyncedTarget == "target-v1")
    }

    @Test("ThemeConfig backward-compatible decoding and wallpaper luminance resolution")
    func themeConfigBackwardDecodeAndWallpaperSurface() throws {
        let legacyJSON = """
        {
          "themeId": "warm_gold",
          "followSystem": false,
          "lastLightThemeId": "warm_gold",
          "lastDarkThemeId": "obsidian_violet",
          "glassStyle": "clear",
          "glassBlur": 18,
          "glassOpacity": 20,
          "reduceMotion": true
        }
        """
        let decoded = try JSONDecoder().decode(ThemeConfig.self, from: Data(legacyJSON.utf8))
        #expect(decoded.themeId == "warm_gold")
        #expect(decoded.glassStyle == .clear)
        #expect(decoded.reduceMotion == true)
        #expect(decoded.wallpaperUri == "")
        #expect(decoded.wallpaperScrim == 22)
        #expect(decoded.wallpaperBlur == 4)
        #expect(decoded.wallpaperIsDark == false)

        let lightPalette = GNXTheme.palette(id: "warm_gold")
        #expect(GNXTheme.resolvedSurfaceIsDark(palette: lightPalette, theme: decoded) == false)

        var presetTheme = decoded
        presetTheme.wallpaperUri = "preset:aurora"
        #expect(GNXTheme.resolvedSurfaceIsDark(palette: lightPalette, theme: presetTheme) == true)

        var customDark = decoded
        customDark.wallpaperUri = "/tmp/night.jpg"
        customDark.wallpaperIsDark = true
        #expect(GNXTheme.resolvedSurfaceIsDark(palette: lightPalette, theme: customDark) == true)

        let legacyCfgJSON = """
        {
          "enabled": true,
          "rootDir": "/tmp/gnx",
          "autoSyncIntervalSec": 15,
          "serverURL": "http://127.0.0.1:8765",
          "serverToken": "tok",
          "accountName": "Natsuho",
          "deviceLabel": "Mac",
          "lastSyncAt": "",
          "lastError": ""
        }
        """
        let cfgDecoded = try JSONDecoder().decode(SyncFolderConfig.self, from: Data(legacyCfgJSON.utf8))
        #expect(cfgDecoded.autoStartBackend == false)
        #expect(cfgDecoded.autoSyncIntervalSec == 15)
    }

    @Test("WorkspaceBrowser hierarchy, empty folders, filters & breadcrumbs")
    func workspaceBrowserHierarchyAndFilters() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let emptyFolder = dir.appendingPathComponent("空目录", isDirectory: true)
        let docsFolder = dir.appendingPathComponent("docs/nested", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: docsFolder, withIntermediateDirectories: true)

        let localDirs = WorkspaceBrowser.listLocalDirectories(rootDir: dir.path)
        #expect(localDirs.contains("空目录"))
        #expect(localDirs.contains("docs"))
        #expect(localDirs.contains("docs/nested"))

        let inspection = WorkspaceInspection(
            syncedRows: [
                WorkspaceSyncRow(relPath: "readme.md", state: .synced, fileId: "f1", rev: 1, size: 120, updatedAt: "2026-12-17T10:00:00Z"),
                WorkspaceSyncRow(relPath: "docs/spec.pdf", state: .synced, fileId: "f2", rev: 2, size: 2048, updatedAt: "2026-12-17T11:00:00Z")
            ],
            unsyncedRows: [
                WorkspaceSyncRow(relPath: "docs/draft.docx", state: .unsyncedLocal, size: 512)
            ],
            conflictRows: [],
            remoteOnlyRows: [
                WorkspaceSyncRow(relPath: "media/demo.png", state: .remoteOnly, fileId: "f3", rev: 1, size: 4096)
            ]
        )

        let rootNodes = WorkspaceBrowser.buildNodes(
            currentDir: "",
            inspection: inspection,
            localDirs: localDirs,
            filter: .all
        )
        let names = rootNodes.map(\.name)
        #expect(names.count == 4)
        #expect(Set(names.prefix(3)) == Set(["docs", "media", "空目录"]))
        #expect(names.last == "readme.md")

        let remoteFiltered = WorkspaceBrowser.buildNodes(
            currentDir: "",
            inspection: inspection,
            localDirs: localDirs,
            filter: .remoteOnly
        )
        #expect(remoteFiltered.map(\.name) == ["media"])

        let docsNodes = WorkspaceBrowser.buildNodes(
            currentDir: "docs",
            inspection: inspection,
            localDirs: localDirs,
            filter: .all
        )
        #expect(docsNodes.map(\.name) == ["nested", "draft.docx", "spec.pdf"])
        #expect(docsNodes.first(where: { $0.name == "spec.pdf" })?.kind == .pdf)

        let crumbs = WorkspaceBrowser.breadcrumbs(for: "docs/nested")
        #expect(crumbs.map(\.label) == ["文件库", "docs", "nested"])
        #expect(crumbs.map(\.relPath) == ["", "docs", "docs/nested"])
    }

    @Test("NotesSyncConfig backward decoding, Markdown & Apple Notes HTML helpers, SSE decode & 4-way notes sync")
    func notesSyncEndToEnd() async throws {
        // Legacy NotesSyncConfig JSON without syncAppleNotes / notesDirectoryPath
        let legacyJson = Data("{\"enabled\":true,\"syncGnxNotes\":true,\"syncHarmonyNotes\":true,\"syncMacNotes\":true,\"conflictStrategy\":\"preserve_both\"}".utf8)
        let decodedCfg = try JSONDecoder().decode(NotesSyncConfig.self, from: legacyJson)
        #expect(decodedCfg.enabled == true)
        #expect(decodedCfg.syncAppleNotes == false)
        #expect(decodedCfg.notesDirectoryPath == "")

        // Format helpers
        #expect(NotesFormatHelpers.sanitizedMarkdownFilename(title: "工作/周报:第1期") == "工作_周报_第1期.md")
        let md = NotesFormatHelpers.formatMarkdownFile(title: "AI 备忘", content: "接入 OpenClaw\n支持 M-Pencil")
        let parsedMd = NotesFormatHelpers.parseTitleAndBodyFromMarkdown(md, fallbackFilename: "fallback.md")
        #expect(parsedMd.title == "AI 备忘")
        #expect(parsedMd.content == "接入 OpenClaw\n支持 M-Pencil")

        let html = NotesFormatHelpers.markdownToAppleNotesHtml(title: "Apple 标题", content: "Line <1> & Line 2")
        #expect(html.contains("&lt;1&gt; &amp; Line 2"))
        let fromApple = NotesFormatHelpers.appleNotesHtmlToMarkdown(
            html: html,
            plaintext: "Apple 标题\n\n第一行正文\n第二行正文",
            fallbackName: "Apple 标题"
        )
        #expect(fromApple.title == "Apple 标题")
        #expect(fromApple.content == "第一行正文\n第二行正文")

        // SSE decode
        let frame = SSEFrame(
            event: "note.upsert",
            data: "{\"registryRev\":9,\"note\":{\"id\":\"n1\",\"title\":\"SSE 笔记\",\"kind\":\"markdown\",\"content\":\"hi\",\"rev\":9,\"deleted\":false}}"
        )
        let ev = StorageClient.decodeNoteStreamFrame(frame)
        if case .upsert(let rev, let note)? = ev {
            #expect(rev == 9)
            #expect(note.title == "SSE 笔记")
        } else {
            Issue.record("Expected .upsert NoteStreamEvent")
        }

        // 4-way Markdown folder sync + conflict preservation + mock Apple Notes bridge
        let notesDir = try makeTempDir()
        let stateDir = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: notesDir)
            try? FileManager.default.removeItem(at: stateDir)
        }

        let server = InMemoryStorageServer()
        let client = StorageClient(transport: server)

        actor MockAppleGateway: AppleNotesGateway {
            var appleNotes: [AppleNoteEntry] = [
                AppleNoteEntry(id: "ap-1", name: "Apple 收件箱", plaintext: "Apple 收件箱\n\n来自系统备忘录", body: "")
            ]
            private func htmlToPlain(_ html: String) -> String {
                html.replacingOccurrences(of: "<div><br></div>", with: "\n")
                    .replacingOccurrences(of: "</div><div>", with: "\n")
                    .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                    .replacingOccurrences(of: "&lt;", with: "<")
                    .replacingOccurrences(of: "&gt;", with: ">")
                    .replacingOccurrences(of: "&amp;", with: "&")
            }
            func listGnxFolderNotes() async throws -> [AppleNoteEntry] { appleNotes }
            func createNoteInGnxFolder(htmlBody: String) async throws -> AppleNoteEntry {
                let plain = htmlToPlain(htmlBody)
                let first = plain.components(separatedBy: "\n").first ?? "Note"
                let entry = AppleNoteEntry(id: "ap-\(appleNotes.count + 1)", name: first, plaintext: plain, body: htmlBody)
                appleNotes.append(entry)
                return entry
            }
            func updateNote(appleNoteId: String, htmlBody: String) async throws -> AppleNoteEntry? {
                if let idx = appleNotes.firstIndex(where: { $0.id == appleNoteId }) {
                    let existing = appleNotes[idx]
                    let plain = htmlToPlain(htmlBody)
                    let upd = AppleNoteEntry(id: existing.id, name: existing.name, plaintext: plain, body: htmlBody)
                    appleNotes[idx] = upd
                    return upd
                }
                return nil
            }
        }

        let appleMock = MockAppleGateway()
        let coordinator = NotesSyncCoordinator(
            indexFileURL: stateDir.appendingPathComponent("notes_index.json"),
            appleGateway: appleMock
        )

        // Create local Mac note + remote Fold S note
        let localURL = notesDir.appendingPathComponent("Mac 本地草稿.md")
        try Data("# Mac 本地草稿\n\nMac 写的计划\n".utf8).write(to: localURL)
        _ = try await client.upsertNote(title: "Fold S 笔记", content: "手机端记下的灵感", sourceApp: "gnx", sourceDevice: "Fold S")

        let cfg = NotesSyncConfig(
            enabled: true,
            syncGnxNotes: true,
            syncHarmonyNotes: true,
            syncMacNotes: true,
            syncAppleNotes: true,
            notesDirectoryPath: notesDir.path
        )
        let s1 = try await coordinator.syncAll(config: cfg, deviceLabel: "Mac mini", client: client)
        #expect(s1.uploaded >= 1)
        #expect(s1.downloaded >= 1)
        #expect(s1.appleSynced >= 1)
        #expect(FileManager.default.fileExists(atPath: notesDir.appendingPathComponent("Fold S 笔记.md").path))

        // Diverge both Mac local file and remote note -> conflict copy must be preserved
        try Data("# Fold S 笔记\n\nMac 本地改版\n".utf8).write(to: notesDir.appendingPathComponent("Fold S 笔记.md"))
        let foldRemote = s1.notes.first { $0.title == "Fold S 笔记" }!
        _ = try await client.upsertNote(
            id: foldRemote.id,
            title: foldRemote.title,
            content: "Fold S 端也同时改了",
            baseRev: foldRemote.rev,
            sourceApp: "gnx",
            sourceDevice: "Fold S"
        )
        let s2 = try await coordinator.syncAll(config: cfg, deviceLabel: "Mac mini", client: client)
        #expect(s2.conflictsPreserved == 1)
        let filesInDir = try FileManager.default.contentsOfDirectory(atPath: notesDir.path)
        #expect(filesInDir.contains(where: { $0.contains("Fold S 笔记 (conflict ") }))

        // Delete remote note -> clean local unchanged file should be removed
        let s2Remote = s2.notes.first { $0.title == "Fold S 笔记" }!
        _ = try await client.deleteNote(id: s2Remote.id, baseRev: s2Remote.rev)
        let s3 = try await coordinator.syncAll(config: cfg, deviceLabel: "Mac mini", client: client)
        #expect(s3.deletedLocal >= 1)
        #expect(!FileManager.default.fileExists(atPath: notesDir.appendingPathComponent("Fold S 笔记.md").path))
    }

    @Test("File SSE frame decoding handles snapshot and file.changed events")
    func testFileSSEFrameDecoding() {
        let snapFrame = SSEFrame(event: "snapshot", data: #"{"count":12}"#)
        #expect(StorageClient.decodeFileStreamFrame(snapFrame) == .snapshot(count: 12))

        let upsertFrame = SSEFrame(
            event: "file.changed",
            data: #"{"action":"upsert","id":"f_1","name":"docs/spec.md","rev":3}"#
        )
        #expect(
            StorageClient.decodeFileStreamFrame(upsertFrame) ==
            .changed(FileChangeEvent(action: "upsert", id: "f_1", name: "docs/spec.md", rev: 3))
        )

        let deleteFrame = SSEFrame(
            event: "file.changed",
            data: #"{"action":"delete","id":"f_1","name":"docs/spec.md","rev":4}"#
        )
        #expect(
            StorageClient.decodeFileStreamFrame(deleteFrame) ==
            .changed(FileChangeEvent(action: "delete", id: "f_1", name: "docs/spec.md", rev: 4))
        )

        #expect(StorageClient.decodeFileStreamFrame(SSEFrame(event: "unknown", data: "{}")) == nil)
        #expect(StorageClient.decodeFileStreamFrame(SSEFrame(event: "file.changed", data: "not-json")) == nil)
    }

    @Test("RecursiveFolderWatcher ignores temp/meta files and detects nested subfolder writes")
    func testRecursiveFolderWatcher() async throws {
        #expect(RecursiveFolderWatcher.shouldIgnore(path: "/tmp/root/.DS_Store"))
        #expect(RecursiveFolderWatcher.shouldIgnore(path: "/tmp/root/sub/._photo.png"))
        #expect(RecursiveFolderWatcher.shouldIgnore(path: "/tmp/root/sub/file.pdf.gnxtmp"))
        #expect(RecursiveFolderWatcher.shouldIgnore(path: "/tmp/root/.git/index"))
        #expect(!RecursiveFolderWatcher.shouldIgnore(path: "/tmp/root/sub/deep/notes.md"))

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("gnx-fsevent-test-\(UUID().uuidString)")
        let nested = root.appendingPathComponent("level1/level2")
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        final class Box: @unchecked Sendable {
            private let lock = NSLock()
            private var detectedPaths: [String] = []

            func append(_ paths: [String]) {
                lock.withLock { detectedPaths.append(contentsOf: paths) }
            }

            func contains(suffix: String) -> Bool {
                lock.withLock { detectedPaths.contains(where: { $0.hasSuffix(suffix) }) }
            }
        }
        let box = Box()

        let watcher = RecursiveFolderWatcher(rootPath: root.path, latencySec: 0.1) { paths in
            box.append(paths)
        }
        #expect(watcher.start())
        defer { watcher.stop() }

        try await Task.sleep(nanoseconds: 200_000_000)
        let target = nested.appendingPathComponent("hello.txt")
        try Data("nested change".utf8).write(to: target)

        var sawTarget = false
        for _ in 0..<25 {
            try await Task.sleep(nanoseconds: 120_000_000)
            sawTarget = box.contains(suffix: "level1/level2/hello.txt")
            if sawTarget { break }
        }
        #expect(sawTarget)
    }
}
