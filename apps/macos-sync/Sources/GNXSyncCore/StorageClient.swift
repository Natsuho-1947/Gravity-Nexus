import Foundation

public struct StorageResponse: Sendable {
    public let status: Int
    public let headers: [String: String]
    public let body: Data

    public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        var lower: [String: String] = [:]
        for (k, v) in headers {
            lower[k.lowercased()] = v
        }
        self.headers = lower
        self.body = body
    }

    public var bodyText: String {
        String(data: body, encoding: .utf8) ?? ""
    }
}

public protocol StorageTransport: Sendable {
    func send(
        method: String,
        path: String,
        headers: [String: String],
        body: Data?
    ) async throws -> StorageResponse
}

public struct StorageApiError: Error, LocalizedError, Equatable, Sendable {
    public let status: Int
    public let code: String
    public let message: String

    public init(status: Int, code: String, message: String) {
        self.status = status
        self.code = code
        self.message = message
    }

    public var errorDescription: String? {
        message
    }
}

public struct UploadConflictError: Error, LocalizedError, Equatable, Sendable {
    public var errorDescription: String? {
        "文件已被其他设备修改（版本冲突）"
    }

    public init() {}
}

public struct FileChangeEvent: Codable, Equatable, Sendable {
    public let action: String
    public let id: String
    public let name: String?
    public let rev: Int?
    public let updatedAt: String?

    public init(action: String, id: String, name: String? = nil, rev: Int? = nil, updatedAt: String? = nil) {
        self.action = action
        self.id = id
        self.name = name
        self.rev = rev
        self.updatedAt = updatedAt
    }
}

public enum FileStreamEvent: Equatable, Sendable {
    case snapshot(count: Int)
    case changed(FileChangeEvent)
}

public struct DownloadResult: Sendable {
    public let data: Data
    public let sha256: String
    public let rev: Int

    public init(data: Data, sha256: String, rev: Int) {
        self.data = data
        self.sha256 = sha256
        self.rev = rev
    }
}

public final class URLSessionStorageTransport: StorageTransport, @unchecked Sendable {
    public let baseURL: String
    public let token: String
    private let session: URLSession

    public init(baseURL: String, token: String, timeoutSec: TimeInterval = 20) {
        self.baseURL = PathSafety.normalizeServerURL(baseURL)
        self.token = token
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeoutSec
        config.timeoutIntervalForResource = max(60, timeoutSec)
        self.session = URLSession(configuration: config)
    }

    public func send(
        method: String,
        path: String,
        headers: [String: String],
        body: Data?
    ) async throws -> StorageResponse {
        let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
        guard let url = URL(string: baseURL + normalizedPath) else {
            throw StorageApiError(status: 0, code: "BAD_URL", message: "服务端地址无效：\(baseURL)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        if normalizedPath != "/health" && !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        for (k, v) in headers {
            request.setValue(v, forHTTPHeaderField: k)
        }
        let (data, rawResponse) = try await session.data(for: request)
        guard let http = rawResponse as? HTTPURLResponse else {
            throw StorageApiError(status: 0, code: "INVALID_RESPONSE", message: "服务端返回非 HTTP 响应")
        }
        var mappedHeaders: [String: String] = [:]
        for (k, v) in http.allHeaderFields {
            if let ks = k as? String, let vs = v as? String {
                mappedHeaders[ks.lowercased()] = vs
            }
        }
        return StorageResponse(status: http.statusCode, headers: mappedHeaders, body: data)
    }
}

public struct StorageClient: Sendable {
    public static let defaultChunkSize: Int = 512 * 1024

    private let transport: StorageTransport
    private let stateStore: SyncStateStore?

    public init(transport: StorageTransport, stateStore: SyncStateStore? = nil) {
        self.transport = transport
        self.stateStore = stateStore
    }

    public init(baseURL: String, token: String, stateStore: SyncStateStore? = nil) {
        self.transport = URLSessionStorageTransport(baseURL: baseURL, token: token)
        self.stateStore = stateStore
    }

    public func sendRaw(
        method: String,
        path: String,
        headers: [String: String] = [:],
        body: Data? = nil
    ) async throws -> StorageResponse {
        try await transport.send(method: method, path: path, headers: headers, body: body)
    }

    public func healthAndAuthCheck() async throws -> String {
        let healthResp = try await transport.send(method: "GET", path: "/health", headers: [:], body: nil)
        guard healthResp.status == 200 else {
            throw makeError(healthResp, fallback: "健康检查失败")
        }
        let statusResp = try await transport.send(method: "GET", path: "/workspace/status", headers: [:], body: nil)
        guard statusResp.status == 200 else {
            throw makeError(statusResp, fallback: "鉴权或工作区状态校验失败")
        }
        return "连接与鉴权通过"
    }

    public func list() async throws -> [FileMeta] {
        let resp = try await transport.send(method: "GET", path: "/files", headers: [:], body: nil)
        guard resp.status == 200 else {
            throw makeError(resp, fallback: "获取远端文件列表失败")
        }
        let decoded = try JSONDecoder().decode(FileListPayload.self, from: resp.body)
        return decoded.files
    }

    public func download(id: String) async throws -> DownloadResult {
        let encodedId = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let resp = try await transport.send(method: "GET", path: "/files/\(encodedId)/content", headers: [:], body: nil)
        guard resp.status == 200 else {
            throw makeError(resp, fallback: "下载文件失败")
        }
        let expected = (resp.headers["x-file-sha256"] ?? "").lowercased()
        let actual = PathSafety.sha256Hex(data: resp.body)
        if expected.isEmpty || expected != actual {
            throw StorageApiError(status: resp.status, code: "HASH_MISMATCH", message: "下载内容 SHA-256 校验失败，已拒绝落盘")
        }
        let rev = Int(resp.headers["x-file-rev"] ?? "0") ?? 0
        return DownloadResult(data: resp.body, sha256: actual, rev: rev)
    }

    public func remove(id: String) async throws {
        let encodedId = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let resp = try await transport.send(method: "DELETE", path: "/files/\(encodedId)", headers: [:], body: nil)
        guard resp.status == 200 else {
            throw makeError(resp, fallback: "删除远端文件失败")
        }
    }

    public func listVersions(id: String) async throws -> [VersionMeta] {
        let encodedId = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let resp = try await transport.send(method: "GET", path: "/files/\(encodedId)/versions", headers: [:], body: nil)
        guard resp.status == 200 else {
            throw makeError(resp, fallback: "获取版本历史失败")
        }
        let decoded = try JSONDecoder().decode(VersionListPayload.self, from: resp.body)
        return decoded.versions
    }

    public func downloadVersion(id: String, rev: Int) async throws -> DownloadResult {
        let encodedId = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let resp = try await transport.send(
            method: "GET",
            path: "/files/\(encodedId)/versions/\(rev)/content",
            headers: [:],
            body: nil
        )
        guard resp.status == 200 else {
            throw makeError(resp, fallback: "下载历史版本失败")
        }
        let expected = (resp.headers["x-file-sha256"] ?? "").lowercased()
        let actual = PathSafety.sha256Hex(data: resp.body)
        if expected.isEmpty || expected != actual {
            throw StorageApiError(status: resp.status, code: "HASH_MISMATCH", message: "版本文件 SHA-256 校验失败，已拒绝保存")
        }
        return DownloadResult(data: resp.body, sha256: actual, rev: rev)
    }

    public func uploadFileChunked(
        fileURL: URL,
        relPath: String,
        fileId: String = "",
        baseRev: Int = -1,
        chunkSize: Int = StorageClient.defaultChunkSize
    ) async throws -> FileMeta {
        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let totalSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        if totalSize <= 0 {
            throw StorageApiError(status: 400, code: "EMPTY_FILE", message: "暂不支持上传 0 字节文件")
        }
        let fullSha = try PathSafety.sha256Hex(fileURL: fileURL, chunkSize: chunkSize)
        let mime = PathSafety.mimeType(forRelPath: relPath)
        let sessionKey = "\(relPath)|\(totalSize)|\(fullSha)|\(fileId)|\(baseRev)"

        var sessionInfo: UploadSessionInfo? = nil
        if let cachedId = loadSessionId(key: sessionKey), !cachedId.isEmpty {
            if let existing = try? await getUpload(uploadId: cachedId) {
                sessionInfo = existing
            } else {
                removeSessionId(key: sessionKey)
            }
        }

        let session: UploadSessionInfo
        if let existing = sessionInfo {
            session = existing
        } else {
            let created = try await initUpload(
                name: relPath,
                mimeType: mime,
                totalSize: totalSize,
                chunkSize: chunkSize,
                expectedSha256: fullSha,
                fileId: fileId,
                baseRev: baseRev
            )
            saveSessionId(key: sessionKey, uploadId: created.uploadId)
            session = created
        }

        let uploadedSet = Set(session.uploadedIndices)
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        for index in 0..<session.totalChunks {
            if uploadedSet.contains(index) {
                continue
            }
            let offset = UInt64(index) * UInt64(session.chunkSize)
            try handle.seek(toOffset: offset)
            let bytes = try handle.read(upToCount: session.chunkSize) ?? Data()
            do {
                try await putChunk(uploadId: session.uploadId, index: index, data: bytes)
            } catch let err as StorageApiError where err.code == "HASH_MISMATCH" {
                try? await cancelUpload(uploadId: session.uploadId)
                removeSessionId(key: sessionKey)
                throw err
            }
        }

        do {
            let meta = try await completeUpload(uploadId: session.uploadId)
            removeSessionId(key: sessionKey)
            if meta.sha256.lowercased() != fullSha {
                throw StorageApiError(status: 500, code: "HASH_MISMATCH", message: "服务端提交校验和与本地不一致")
            }
            return meta
        } catch let err as UploadConflictError {
            try? await cancelUpload(uploadId: session.uploadId)
            removeSessionId(key: sessionKey)
            throw err
        } catch let err as StorageApiError {
            if err.status == 400 || err.status == 404 || err.status == 413 || err.code == "HASH_MISMATCH" {
                try? await cancelUpload(uploadId: session.uploadId)
                removeSessionId(key: sessionKey)
            }
            throw err
        }
    }

    // MARK: - Chunked endpoints

    private struct InitUploadPayload: Encodable {
        let name: String
        let mimeType: String
        let totalSize: Int64
        let chunkSize: Int
        let expectedSha256: String
        let fileId: String
        let baseRev: Int
    }

    public func initUpload(
        name: String,
        mimeType: String,
        totalSize: Int64,
        chunkSize: Int,
        expectedSha256: String,
        fileId: String = "",
        baseRev: Int = -1
    ) async throws -> UploadSessionInfo {
        let payload = InitUploadPayload(
            name: name,
            mimeType: mimeType,
            totalSize: totalSize,
            chunkSize: chunkSize,
            expectedSha256: expectedSha256,
            fileId: fileId,
            baseRev: baseRev
        )
        let body = try JSONEncoder().encode(payload)
        let resp = try await transport.send(
            method: "POST",
            path: "/files/uploads",
            headers: ["Content-Type": "application/json"],
            body: body
        )
        guard resp.status == 201 else {
            throw makeError(resp, fallback: "初始化分块上传失败")
        }
        return try JSONDecoder().decode(UploadSessionInfo.self, from: resp.body)
    }

    public func getUpload(uploadId: String) async throws -> UploadSessionInfo {
        let encodedId = uploadId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? uploadId
        let resp = try await transport.send(method: "GET", path: "/files/uploads/\(encodedId)", headers: [:], body: nil)
        guard resp.status == 200 else {
            throw makeError(resp, fallback: "查询上传进度失败")
        }
        return try JSONDecoder().decode(UploadSessionInfo.self, from: resp.body)
    }

    public func putChunk(uploadId: String, index: Int, data: Data) async throws {
        let encodedId = uploadId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? uploadId
        let chunkSha = PathSafety.sha256Hex(data: data)
        let resp = try await transport.send(
            method: "PUT",
            path: "/files/uploads/\(encodedId)/chunks/\(index)",
            headers: [
                "Content-Type": "application/octet-stream",
                "X-Chunk-Sha256": chunkSha
            ],
            body: data
        )
        guard resp.status == 200 else {
            throw makeError(resp, fallback: "分片上传失败")
        }
    }

    public func completeUpload(uploadId: String) async throws -> FileMeta {
        let encodedId = uploadId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? uploadId
        let resp = try await transport.send(
            method: "POST",
            path: "/files/uploads/\(encodedId)/complete",
            headers: ["Content-Type": "application/json"],
            body: Data("{}".utf8)
        )
        if resp.status == 409 {
            throw UploadConflictError()
        }
        guard resp.status == 201 else {
            throw makeError(resp, fallback: "完成上传失败")
        }
        return try JSONDecoder().decode(FileMeta.self, from: resp.body)
    }

    public func cancelUpload(uploadId: String) async throws {
        let encodedId = uploadId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? uploadId
        _ = try await transport.send(method: "DELETE", path: "/files/uploads/\(encodedId)", headers: [:], body: nil)
    }

    // MARK: - Live file events SSE (/files/events)

    public static func streamFileEvents(
        baseURL: String,
        token: String,
        pingTimeoutSec: TimeInterval = 120
    ) -> AsyncThrowingStream<FileStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let normalized = PathSafety.normalizeServerURL(baseURL)
            guard let url = URL(string: normalized + "/files/events") else {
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
                        throw StorageApiError(status: 0, code: "INVALID_RESPONSE", message: "文件事件流响应无效")
                    }
                    guard http.statusCode == 200 else {
                        throw StorageApiError(status: http.statusCode, code: "SSE_HTTP_\(http.statusCode)", message: "文件实时流连接失败（HTTP \(http.statusCode)）")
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
                                if let ev = Self.decodeFileStreamFrame(frame) {
                                    continuation.yield(ev)
                                }
                            }
                        }
                    }
                    if !chunk.isEmpty {
                        for frame in parser.feed(chunk) {
                            if let ev = Self.decodeFileStreamFrame(frame) {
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

    public static func decodeFileStreamFrame(_ frame: SSEFrame) -> FileStreamEvent? {
        guard let data = frame.data.data(using: .utf8) else { return nil }
        if frame.event == "snapshot" {
            struct SnapshotPayload: Decodable { let count: Int? }
            let count = (try? JSONDecoder().decode(SnapshotPayload.self, from: data))?.count ?? 0
            return .snapshot(count: count)
        }
        if frame.event == "file.changed" {
            guard let ev = try? JSONDecoder().decode(FileChangeEvent.self, from: data) else { return nil }
            return .changed(ev)
        }
        return nil
    }

    // MARK: - Error envelope parsing

    private struct ErrorEnvelope: Decodable {
        struct ErrorBody: Decodable {
            let code: String?
            let message: String?
        }
        let error: ErrorBody?
    }

    public func makeError(_ resp: StorageResponse, fallback: String) -> StorageApiError {
        if let env = try? JSONDecoder().decode(ErrorEnvelope.self, from: resp.body), let err = env.error {
            let code = err.code ?? ""
            let msg = (err.message?.isEmpty == false ? err.message : nil)
                ?? (code.isEmpty ? "\(fallback)（HTTP \(resp.status)）" : code)
            return StorageApiError(status: resp.status, code: code, message: msg)
        }
        return StorageApiError(status: resp.status, code: "", message: "\(fallback)（HTTP \(resp.status)）")
    }

    private func loadSessionId(key: String) -> String? {
        guard let store = stateStore else { return nil }
        return store.load().uploadSessions.first(where: { $0.key == key })?.uploadId
    }

    private func saveSessionId(key: String, uploadId: String) {
        stateStore?.update { state in
            if let idx = state.uploadSessions.firstIndex(where: { $0.key == key }) {
                state.uploadSessions[idx].uploadId = uploadId
            } else {
                state.uploadSessions.append(UploadSessionRecord(key: key, uploadId: uploadId))
            }
        }
    }

    private func removeSessionId(key: String) {
        stateStore?.update { state in
            state.uploadSessions.removeAll(where: { $0.key == key })
        }
    }
}
