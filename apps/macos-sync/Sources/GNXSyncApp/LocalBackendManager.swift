import Foundation
import GNXSyncCore

/// 负责在 Mac 客户端内部一键启停、检测与持久化托管本地 Node `backend/server.js`
@MainActor
public final class LocalBackendManager {
    private var managedProcess: Process?
    public private(set) var lastLogLine: String = ""

    public var isManagedByApp: Bool {
        managedProcess?.isRunning == true
    }

    public init() {}

    public func findNodeExecutable() -> String? {
        let env = ProcessInfo.processInfo.environment
        var candidates: [String] = []
        if let custom = env["GNX_NODE_BIN"], !custom.isEmpty {
            candidates.append(custom)
        }
        candidates.append(contentsOf: [
            "/opt/homebrew/bin/node",
            "/usr/local/bin/node",
            "/usr/bin/node",
            "\(NSHomeDirectory())/Library/Preferences/command-line-tools/tool/node/bin/node"
        ])
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    public func findBackendServerScript() -> String? {
        let env = ProcessInfo.processInfo.environment
        var candidates: [String] = []
        if let customDir = env["GNX_BACKEND_DIR"], !customDir.isEmpty {
            candidates.append((customDir as NSString).appendingPathComponent("server.js"))
        }
        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("backend/server.js").path)
        }
        var cursor = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        for _ in 0..<5 {
            candidates.append(cursor.appendingPathComponent("backend/server.js").path)
            cursor = cursor.deletingLastPathComponent()
        }
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            return path
        }
        return nil
    }

    public func isLocalHealthReachable(port: Int) async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/health") else { return false }
        var req = URLRequest(url: url)
        req.timeoutInterval = 1.5
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else { return false }
            let text = String(data: data, encoding: .utf8) ?? ""
            return text.contains("ok")
        } catch {
            return false
        }
    }

    public func start(networkStore: BackendNetworkConfigStore) throws {
        if managedProcess?.isRunning == true {
            return
        }
        guard let nodePath = findNodeExecutable() else {
            throw NSError(domain: "GNXBackend", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "未找到 Node.js（请通过 Homebrew 或官网安装 Node.js）"
            ])
        }
        guard let serverScript = findBackendServerScript() else {
            throw NSError(domain: "GNXBackend", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "未找到 backend/server.js（请重新打包或检查资源目录）"
            ])
        }

        let cfg = networkStore.load()
        // 确保 config 文件已在磁盘落盘，Node 启动时直接读出完整状态
        networkStore.save(cfg)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: nodePath)
        proc.arguments = [serverScript]
        var env = ProcessInfo.processInfo.environment
        env["GNX_CONFIG_FILE"] = networkStore.configFileURL.path
        env["GNX_DATA_DIR"] = networkStore.backendDataDirURL.path
        env["GNX_PORT"] = String(cfg.lanPort)
        proc.environment = env

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                Task { @MainActor in
                    self?.lastLogLine = String(trimmed.suffix(220))
                }
            }
        }
        proc.terminationHandler = { [weak self] _ in
            pipe.fileHandleForReading.readabilityHandler = nil
            Task { @MainActor in
                self?.managedProcess = nil
            }
        }

        try proc.run()
        self.managedProcess = proc
    }

    public func stop() {
        guard let proc = managedProcess else { return }
        if proc.isRunning {
            proc.terminate()
        }
        managedProcess = nil
    }

    // MARK: - LaunchAgent 开机自启（显式按钮控制）

    private static let launchAgentLabel = "com.gravity.nexus.backend"

    public var launchAgentURL: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/LaunchAgents/\(Self.launchAgentLabel).plist")
    }

    public var isLaunchAgentInstalled: Bool {
        FileManager.default.fileExists(atPath: launchAgentURL.path)
    }

    public var isLaunchAgentLoaded: Bool {
        runLaunchctl(args: ["print", "gui/\(getuid())/\(Self.launchAgentLabel)"]) == 0
    }

    public func startPreferred(networkStore: BackendNetworkConfigStore) throws {
        let cfg = networkStore.load()
        networkStore.save(cfg)
        if isLaunchAgentInstalled {
            if isLaunchAgentLoaded {
                let code = runLaunchctl(args: ["kickstart", "-k", "gui/\(getuid())/\(Self.launchAgentLabel)"])
                if code == 0 { return }
            } else {
                let code = runLaunchctl(args: ["bootstrap", "gui/\(getuid())", launchAgentURL.path])
                if code == 0 { return }
            }
        }
        try start(networkStore: networkStore)
    }

    public func restartPreferred(networkStore: BackendNetworkConfigStore) async throws {
        let cfg = networkStore.load()
        networkStore.save(cfg)
        if isLaunchAgentLoaded {
            _ = runLaunchctl(args: ["kickstart", "-k", "gui/\(getuid())/\(Self.launchAgentLabel)"])
            return
        }
        if isLaunchAgentInstalled {
            _ = runLaunchctl(args: ["bootstrap", "gui/\(getuid())", launchAgentURL.path])
            return
        }
        stop()
        try? await Task.sleep(nanoseconds: 250_000_000)
        try start(networkStore: networkStore)
    }

    public func stopPreferred() {
        stop()
        if isLaunchAgentLoaded {
            _ = runLaunchctl(args: ["bootout", "gui/\(getuid())/\(Self.launchAgentLabel)"])
        }
    }

    public func installLaunchAgent(networkStore: BackendNetworkConfigStore) throws {
        guard let nodePath = findNodeExecutable(),
              let serverScript = findBackendServerScript() else {
            throw NSError(domain: "GNXBackend", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "缺少 Node.js 或 backend/server.js，无法写入开机自启"
            ])
        }
        networkStore.save(networkStore.load())
        let logPath = networkStore.backendDataDirURL.appendingPathComponent("backend.log").path
        let plist: [String: Any] = [
            "Label": Self.launchAgentLabel,
            "ProgramArguments": [nodePath, serverScript],
            "EnvironmentVariables": [
                "GNX_CONFIG_FILE": networkStore.configFileURL.path,
                "GNX_DATA_DIR": networkStore.backendDataDirURL.path,
                "GNX_PORT": String(networkStore.load().lanPort)
            ],
            "RunAtLoad": true,
            "KeepAlive": true,
            "StandardOutPath": logPath,
            "StandardErrorPath": logPath
        ]
        try FileManager.default.createDirectory(
            at: launchAgentURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: launchAgentURL, options: .atomic)

        // 先停止 App 内部临时子进程，再交由 launchd 接管，避免 8765 端口冲突
        stop()
        _ = runLaunchctl(args: ["bootout", "gui/\(getuid())/\(Self.launchAgentLabel)"])
        _ = runLaunchctl(args: ["bootstrap", "gui/\(getuid())", launchAgentURL.path])
    }

    public func uninstallLaunchAgent() throws {
        _ = runLaunchctl(args: ["bootout", "gui/\(getuid())/\(Self.launchAgentLabel)"])
        if FileManager.default.fileExists(atPath: launchAgentURL.path) {
            try FileManager.default.removeItem(at: launchAgentURL)
        }
    }

    @discardableResult
    private func runLaunchctl(args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus
        } catch {
            return -1
        }
    }
}
