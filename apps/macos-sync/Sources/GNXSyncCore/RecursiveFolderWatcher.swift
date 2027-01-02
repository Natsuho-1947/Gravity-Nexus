import Foundation
#if os(macOS)
import CoreServices
#endif

/// 低功耗递归目录监听器（基于 macOS CoreServices FSEventStream）：
/// 监听 rootDir 及全部子目录的真实文件增删改/重命名事件，自动过滤 Finder 与临时写入碎片，
/// 并支持按路径忽略规则防止无效触发。
public final class RecursiveFolderWatcher: @unchecked Sendable {
    public let rootPath: String
    private let latencySec: CFTimeInterval
    private let onChange: @Sendable ([String]) -> Void

    private let lock = NSLock()
    private var isRunning = false
    #if os(macOS)
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "com.gravity.nexus.sync.fsevents", qos: .utility)
    #endif

    public init(
        rootPath: String,
        latencySec: CFTimeInterval = 0.6,
        onChange: @escaping @Sendable ([String]) -> Void
    ) {
        self.rootPath = rootPath
        self.latencySec = max(0.1, latencySec)
        self.onChange = onChange
    }

    deinit {
        stop()
    }

    public static func shouldIgnore(path: String) -> Bool {
        let components = path.split(separator: "/").map(String.init)
        for comp in components {
            if comp == ".DS_Store" || comp == ".AppleDouble" || comp == ".git" {
                return true
            }
            if comp.hasPrefix("._") || comp.hasSuffix(".gnxtmp") {
                return true
            }
        }
        return false
    }

    public func start() -> Bool {
        #if os(macOS)
        lock.lock()
        defer { lock.unlock() }
        if isRunning { return true }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: rootPath, isDirectory: &isDir), isDir.boolValue else {
            return false
        }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents |
            kFSEventStreamCreateFlagNoDefer |
            kFSEventStreamCreateFlagUseCFTypes
        )

        let pathsToWatch = [rootPath] as CFArray
        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            { _, info, numEvents, eventPaths, _, _ in
                guard let info else { return }
                let watcher = Unmanaged<RecursiveFolderWatcher>.fromOpaque(info).takeUnretainedValue()
                watcher.handleEvents(numEvents: numEvents, eventPaths: eventPaths)
            },
            &context,
            pathsToWatch,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latencySec,
            flags
        ) else {
            return false
        }

        FSEventStreamSetDispatchQueue(created, queue)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return false
        }

        stream = created
        isRunning = true
        return true
        #else
        return false
        #endif
    }

    public func stop() {
        #if os(macOS)
        let toRelease: FSEventStreamRef?
        lock.lock()
        toRelease = stream
        stream = nil
        isRunning = false
        lock.unlock()

        if let s = toRelease {
            FSEventStreamStop(s)
            FSEventStreamInvalidate(s)
            FSEventStreamRelease(s)
        }
        #endif
    }

    #if os(macOS)
    private func handleEvents(numEvents: Int, eventPaths: UnsafeMutableRawPointer) {
        guard numEvents > 0 else { return }
        let cfArray = unsafeBitCast(eventPaths, to: CFArray.self)
        guard let paths = cfArray as? [String] else { return }

        let relevant = paths.filter { !Self.shouldIgnore(path: $0) }
        guard !relevant.isEmpty else { return }
        onChange(relevant)
    }
    #endif
}
