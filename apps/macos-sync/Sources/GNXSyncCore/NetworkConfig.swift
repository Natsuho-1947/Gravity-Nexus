import Foundation

public enum PublicTlsMode: String, Codable, CaseIterable, Sendable {
    case acmeDns01 = "acme_dns01"
    case customPem = "custom_pem"

    public var displayName: String {
        switch self {
        case .acmeDns01: return "DNS-01 自动 HTTPS 证书"
        case .customPem: return "导入已有 PEM 证书"
        }
    }
}

public enum DnsProviderKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case cloudflare
    case aliyun
    case tencent
    case webhook

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .cloudflare: return "Cloudflare DNS"
        case .aliyun: return "阿里云 DNS"
        case .tencent: return "腾讯云 DNSPod"
        case .webhook: return "自定义 Webhook"
        }
    }
}

public enum DdnsRecordType: String, Codable, CaseIterable, Identifiable, Sendable {
    case ipv4 = "A"
    case ipv6 = "AAAA"
    case both = "BOTH"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .ipv4: return "仅 IPv4 (A)"
        case .ipv6: return "仅 IPv6 (AAAA)"
        case .both: return "IPv4 + IPv6 双栈"
        }
    }
}

public struct PublicDdnsConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var recordType: DdnsRecordType
    public var intervalSec: Int
    public var extraDomains: [String]?
    public var customIp4Url: String?
    public var customIp6Url: String?
    public var lastSyncedTarget: String?
    public var lastDnsSyncAt: String?
    public var lastPublicIpv4: String
    public var lastPublicIpv6: String
    public var lastUpdatedAt: String
    public var lastStatus: String

    public init(
        enabled: Bool = false,
        recordType: DdnsRecordType = .ipv4,
        intervalSec: Int = 300,
        extraDomains: [String]? = nil,
        customIp4Url: String? = nil,
        customIp6Url: String? = nil,
        lastSyncedTarget: String? = nil,
        lastDnsSyncAt: String? = nil,
        lastPublicIpv4: String = "",
        lastPublicIpv6: String = "",
        lastUpdatedAt: String = "",
        lastStatus: String = ""
    ) {
        self.enabled = enabled
        self.recordType = recordType
        self.intervalSec = max(60, min(86400, intervalSec))
        self.extraDomains = extraDomains
        self.customIp4Url = customIp4Url
        self.customIp6Url = customIp6Url
        self.lastSyncedTarget = lastSyncedTarget
        self.lastDnsSyncAt = lastDnsSyncAt
        self.lastPublicIpv4 = lastPublicIpv4
        self.lastPublicIpv6 = lastPublicIpv6
        self.lastUpdatedAt = lastUpdatedAt
        self.lastStatus = lastStatus
    }
}

public struct PublicCertStatus: Codable, Equatable, Sendable {
    public var issuedDomain: String
    public var expiresAt: String
    public var lastRenewAt: String
    public var lastStatus: String

    public init(
        issuedDomain: String = "",
        expiresAt: String = "",
        lastRenewAt: String = "",
        lastStatus: String = ""
    ) {
        self.issuedDomain = issuedDomain
        self.expiresAt = expiresAt
        self.lastRenewAt = lastRenewAt
        self.lastStatus = lastStatus
    }
}

public struct PublicAccessConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var domain: String
    public var httpsPort: Int
    public var tlsMode: PublicTlsMode
    public var customCertPath: String
    public var customKeyPath: String
    public var acmeEmail: String
    public var acmeDirectory: String
    public var dnsProvider: DnsProviderKind
    public var dnsToken: String
    public var dnsKeyId: String
    public var dnsKeySecret: String
    public var ddns: PublicDdnsConfig
    public var certStatus: PublicCertStatus
    public var hasDnsToken: Bool?
    public var hasDnsKeySecret: Bool?

    public init(
        enabled: Bool = false,
        domain: String = "",
        httpsPort: Int = 18443,
        tlsMode: PublicTlsMode = .acmeDns01,
        customCertPath: String = "",
        customKeyPath: String = "",
        acmeEmail: String = "",
        acmeDirectory: String = "letsencrypt",
        dnsProvider: DnsProviderKind = .cloudflare,
        dnsToken: String = "",
        dnsKeyId: String = "",
        dnsKeySecret: String = "",
        ddns: PublicDdnsConfig = PublicDdnsConfig(),
        certStatus: PublicCertStatus = PublicCertStatus(),
        hasDnsToken: Bool? = nil,
        hasDnsKeySecret: Bool? = nil
    ) {
        self.enabled = enabled
        self.domain = domain
        self.httpsPort = max(1, min(65535, httpsPort))
        self.tlsMode = tlsMode
        self.customCertPath = customCertPath
        self.customKeyPath = customKeyPath
        self.acmeEmail = acmeEmail
        self.acmeDirectory = acmeDirectory
        self.dnsProvider = dnsProvider
        self.dnsToken = dnsToken
        self.dnsKeyId = dnsKeyId
        self.dnsKeySecret = dnsKeySecret
        self.ddns = ddns
        self.certStatus = certStatus
        self.hasDnsToken = hasDnsToken
        self.hasDnsKeySecret = hasDnsKeySecret
    }

    public var publicBaseURL: String {
        let cleanDomain = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanDomain.isEmpty else { return "" }
        return httpsPort == 443 ? "https://\(cleanDomain)" : "https://\(cleanDomain):\(httpsPort)"
    }
}

public struct BackendNetworkConfig: Codable, Equatable, Sendable {
    public var lanPort: Int
    public var authToken: String
    public var publicAccess: PublicAccessConfig
    public var hasCustomToken: Bool?

    public init(
        lanPort: Int = 8765,
        authToken: String = "",
        publicAccess: PublicAccessConfig = PublicAccessConfig(),
        hasCustomToken: Bool? = nil
    ) {
        self.lanPort = max(1, min(65535, lanPort))
        self.authToken = authToken
        self.publicAccess = publicAccess
        self.hasCustomToken = hasCustomToken
    }
}

public struct NetworkRuntimeStatus: Codable, Equatable, Sendable {
    public let config: BackendNetworkConfig
    public let lanUrls: [String]
    public let publicUrl: String
    public let httpsActive: Bool
    public let httpsPort: Int
    public let httpsError: String
    public let certReady: Bool
    public let certDomain: String
    public let certExpiresAt: String
}

public struct NetworkWanProbeResult: Codable, Equatable, Sendable {
    public let ok: Bool
    public let url: String
    public let status: Int?
    public let error: String?
}

public struct NetworkActionResponse: Codable, Equatable, Sendable {
    public let ok: Bool
    public let status: String?
    public let lanUrls: [String]?
    public let publicUrl: String?
    public let httpsActive: Bool?
    public let httpsPort: Int?
    public let httpsError: String?
    public let certReady: Bool?
    public let certExpiresAt: String?
    public let config: BackendNetworkConfig?
}

/// 本地共享 `gnx_backend_config.json` 读写仓库（与 Node `backend/lucky/config.js` 同构共用一份配置文件）
public final class BackendNetworkConfigStore: @unchecked Sendable {
    public let configFileURL: URL
    public let backendDataDirURL: URL
    private let lock = NSLock()

    public init(directoryURL: URL = SyncStateStore.defaultStateDirectory()) {
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        self.configFileURL = directoryURL.appendingPathComponent("gnx_backend_config.json")
        self.backendDataDirURL = directoryURL.appendingPathComponent("backend-data", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.backendDataDirURL, withIntermediateDirectories: true)
    }

    public func load() -> BackendNetworkConfig {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: configFileURL),
              let decoded = try? JSONDecoder().decode(BackendNetworkConfig.self, from: data) else {
            return BackendNetworkConfig()
        }
        return decoded
    }

    public func save(_ config: BackendNetworkConfig) {
        lock.lock()
        defer { lock.unlock() }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(config) else { return }
        let tmp = configFileURL.deletingLastPathComponent()
            .appendingPathComponent(configFileURL.lastPathComponent + ".tmp")
        do {
            try data.write(to: tmp, options: .atomic)
            if FileManager.default.fileExists(atPath: configFileURL.path) {
                _ = try FileManager.default.replaceItemAt(configFileURL, withItemAt: tmp)
            } else {
                try FileManager.default.moveItem(at: tmp, to: configFileURL)
            }
        } catch {
            try? FileManager.default.removeItem(at: tmp)
        }
    }
}

extension StorageClient {
    private struct GenerateTokenResponse: Decodable {
        let ok: Bool
        let token: String
    }

    private struct WanProbeRequest: Encodable {
        let url: String
    }

    private struct DdnsRunRequest: Encodable {
        let force: Bool
    }

    public func fetchNetworkStatus() async throws -> NetworkRuntimeStatus {
        let resp = try await sendRaw(method: "GET", path: "/workspace/network", headers: [:], body: nil)
        guard resp.status == 200 else {
            throw makeError(resp, fallback: "获取网络与公网状态失败")
        }
        return try JSONDecoder().decode(NetworkRuntimeStatus.self, from: resp.body)
    }

    public func pushNetworkConfig(_ config: BackendNetworkConfig) async throws -> NetworkRuntimeStatus {
        let body = try JSONEncoder().encode(config)
        let resp = try await sendRaw(
            method: "POST",
            path: "/workspace/network",
            headers: ["Content-Type": "application/json"],
            body: body
        )
        guard resp.status == 200 else {
            throw makeError(resp, fallback: "应用公网配置失败")
        }
        return try JSONDecoder().decode(NetworkRuntimeStatus.self, from: resp.body)
    }

    public func generateStrongServerToken() async throws -> String {
        let resp = try await sendRaw(
            method: "POST",
            path: "/workspace/network/generate-token",
            headers: ["Content-Type": "application/json"],
            body: Data("{}".utf8)
        )
        guard resp.status == 200 else {
            throw makeError(resp, fallback: "生成强密钥失败")
        }
        return try JSONDecoder().decode(GenerateTokenResponse.self, from: resp.body).token
    }

    public func triggerDdnsNow(force: Bool = true) async throws -> NetworkActionResponse {
        let body = try JSONEncoder().encode(DdnsRunRequest(force: force))
        let resp = try await sendRaw(
            method: "POST",
            path: "/workspace/network/ddns-run",
            headers: ["Content-Type": "application/json"],
            body: body
        )
        guard resp.status == 200 else {
            throw makeError(resp, fallback: "执行 DDNS 失败")
        }
        return try JSONDecoder().decode(NetworkActionResponse.self, from: resp.body)
    }

    public func issueAcmeCertNow() async throws -> NetworkActionResponse {
        let resp = try await sendRaw(
            method: "POST",
            path: "/workspace/network/cert-issue",
            headers: ["Content-Type": "application/json"],
            body: Data("{}".utf8)
        )
        guard resp.status == 200 else {
            throw makeError(resp, fallback: "签发 HTTPS 证书失败")
        }
        return try JSONDecoder().decode(NetworkActionResponse.self, from: resp.body)
    }

    public func probePublicEndpoint(url: String = "") async throws -> NetworkWanProbeResult {
        let body = try JSONEncoder().encode(WanProbeRequest(url: url))
        let resp = try await sendRaw(
            method: "POST",
            path: "/workspace/network/wan-probe",
            headers: ["Content-Type": "application/json"],
            body: body
        )
        guard resp.status == 200 else {
            throw makeError(resp, fallback: "公网穿透自检失败")
        }
        return try JSONDecoder().decode(NetworkWanProbeResult.self, from: resp.body)
    }
}
