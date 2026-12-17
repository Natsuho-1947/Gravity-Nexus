import AppKit
import GNXSyncCore
import SwiftUI

public enum SyncFileFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case unsynced = "本地未同步"
    case synced = "已同步"
    case remoteOnly = "仅云端"

    public var id: String { rawValue }
}

// MARK: - 1. 文件同步状态（已同步 / 本地未同步 / 冲突裁决）

public struct FilesStatusSectionView: View {
    @ObservedObject public var model: SyncAppModel
    @State private var filter: SyncFileFilter = .all

    public var body: some View {
        let palette = model.resolvedPalette
        let accent = Color(gnxHex: palette.accentHex)

        VStack(alignment: .leading, spacing: 14) {
            GNXGlassCard(palette: palette, theme: model.theme, paddingAmount: 14) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Image(systemName: model.config.enabled ? "arrow.triangle.2.circlepath.circle.fill" : "pause.circle")
                                .foregroundColor(model.config.enabled ? accent : .secondary)
                            Text(model.config.rootDir.isEmpty ? "尚未选择同步目录" : (model.config.rootDir as NSString).lastPathComponent)
                                .font(.system(size: 14, weight: .semibold))
                            Text(model.config.enabled ? "自动同步已开启" : "同步已暂停")
                                .font(.system(size: 11))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Color(gnxHex: palette.navActiveBgHex))
                                .foregroundColor(accent)
                                .clipShape(Capsule())
                        }
                        Text(model.config.lastSyncAt.isEmpty
                             ? "配置好本地目录与服务端后即可与鸿蒙端双向同步"
                             : "上次同步：\(model.config.lastSyncAt)")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    Spacer()

                    Button("扫描") {
                        Task { await model.refreshLocalScan() }
                    }
                    .buttonStyle(.bordered)

                    Button(model.isSyncing ? "同步中…" : "立即同步") {
                        Task { await model.syncNow() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
                    .disabled(model.isSyncing)
                }

                if !model.statusMessage.isEmpty {
                    Text(model.statusMessage)
                        .font(.system(size: 11))
                        .foregroundColor(model.statusIsError ? .red : .secondary)
                }
            }

            if !model.conflicts.isEmpty {
                GNXGlassCard(palette: palette, theme: model.theme, paddingAmount: 14) {
                    HStack {
                        Label("待处理同步冲突（\(model.conflicts.count) 项）", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.orange)
                        Spacer()
                    }
                    ForEach(model.conflicts) { conflict in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(conflict.relPath)
                                .font(.system(size: 12, weight: .medium))
                            Text("类型：\(conflict.kind.rawValue) · 远端 v\(conflict.remoteRev)（\(formatBytes(conflict.remoteSize))）· 本地（\(formatBytes(conflict.localSize))）")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                            HStack(spacing: 8) {
                                Button("保留本地") {
                                    Task { await model.resolveConflict(id: conflict.id, action: .keepLocal) }
                                }
                                .buttonStyle(.bordered)
                                Button("采用远端") {
                                    Task { await model.resolveConflict(id: conflict.id, action: .takeRemote) }
                                }
                                .buttonStyle(.bordered)
                                if conflict.kind == .dualEdit {
                                    Button("另存本地副本 + 拉取远端") {
                                        Task { await model.resolveConflict(id: conflict.id, action: .saveCopy) }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(accent)
                                }
                            }
                        }
                        .padding(10)
                        .background(Color.orange.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
            }

            // 已同步 vs 本地未同步统计与列表
            GNXGlassCard(palette: palette, theme: model.theme, paddingAmount: 14) {
                HStack(spacing: 8) {
                    ForEach(SyncFileFilter.allCases) { item in
                        let badge = countForFilter(item)
                        let active = filter == item
                        let pillShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
                        Button {
                            filter = item
                        } label: {
                            Text("\(item.rawValue) (\(badge))")
                                .font(.system(size: 12, weight: active ? .semibold : .regular))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(active ? accent : Color(gnxHex: palette.navActiveBgHex), in: pillShape)
                                .foregroundColor(active ? Color(gnxHex: palette.onAccentHex) : .primary)
                                .contentShape(pillShape)
                        }
                        .buttonStyle(
                            GNXCardButtonStyle(
                                radius: 8,
                                reduceMotion: model.theme.reduceMotion,
                                hoverTint: active ? .clear : Color.primary.opacity(palette.isDark ? 0.08 : 0.05)
                            )
                        )
                    }
                    Spacer()
                    if !model.config.rootDir.isEmpty {
                        Button("在 Finder 中打开") {
                            model.openFolderInFinder()
                        }
                        .buttonStyle(.link)
                        .font(.system(size: 12))
                    }
                }

                let rows = filteredRows()
                if rows.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "tray")
                            .font(.system(size: 24))
                            .foregroundColor(.secondary)
                        Text(model.config.rootDir.isEmpty ? "请先选择同步文件夹" : "当前分类下暂无文件")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                } else {
                    VStack(spacing: 6) {
                        ForEach(rows) { row in
                            HStack(spacing: 10) {
                                Image(systemName: iconForRow(row))
                                    .foregroundColor(colorForRow(row, accent: accent))
                                    .frame(width: 18)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.relPath)
                                        .font(.system(size: 12, weight: .medium))
                                        .lineLimit(1)
                                    Text(row.detailNote)
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                if row.size > 0 {
                                    Text(formatBytes(row.size))
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                }
                                Button("定位") {
                                    model.openFolderInFinder(relPath: row.relPath)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Color(gnxHex: palette.navActiveBgHex).opacity(0.6))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
        }
    }

    private func countForFilter(_ item: SyncFileFilter) -> Int {
        switch item {
        case .all: return model.inspection.totalCount
        case .unsynced: return model.inspection.unsyncedRows.count
        case .synced: return model.inspection.syncedRows.count
        case .remoteOnly: return model.inspection.remoteOnlyRows.count
        }
    }

    private func filteredRows() -> [WorkspaceSyncRow] {
        switch filter {
        case .all:
            return model.inspection.conflictRows
                + model.inspection.unsyncedRows
                + model.inspection.remoteOnlyRows
                + model.inspection.syncedRows
        case .unsynced:
            return model.inspection.unsyncedRows
        case .synced:
            return model.inspection.syncedRows
        case .remoteOnly:
            return model.inspection.remoteOnlyRows
        }
    }

    private func iconForRow(_ row: WorkspaceSyncRow) -> String {
        switch row.state {
        case .synced: return "checkmark.circle.fill"
        case .unsyncedLocal: return "arrow.up.circle.fill"
        case .pendingDelete: return "trash.circle.fill"
        case .conflict: return "exclamationmark.triangle.fill"
        case .remoteOnly: return "icloud.and.arrow.down"
        case .skippedEmpty: return "doc"
        }
    }

    private func colorForRow(_ row: WorkspaceSyncRow, accent: Color) -> Color {
        switch row.state {
        case .synced: return .green
        case .unsyncedLocal, .pendingDelete: return accent
        case .conflict: return .orange
        case .remoteOnly: return .blue
        case .skippedEmpty: return .secondary
        }
    }

    private func formatBytes(_ size: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

// MARK: - 2. 目录与连接设置（支持局域网极简模式 + 公网内置 Lucky 开关）

public struct DirectoryConnectionSectionView: View {
    @ObservedObject public var model: SyncAppModel
    @State private var draftURL: String = ""
    @State private var draftToken: String = ""
    @State private var intervalSec: Int = 30
    @State private var showToken: Bool = false

    @State private var publicEnabled: Bool = false
    @State private var publicDomain: String = ""
    @State private var publicHttpsPortText: String = "18443"
    @State private var tlsMode: PublicTlsMode = .acmeDns01
    @State private var customCertPath: String = ""
    @State private var customKeyPath: String = ""
    @State private var acmeEmail: String = ""
    @State private var dnsProvider: DnsProviderKind = .cloudflare
    @State private var dnsToken: String = ""
    @State private var dnsKeyId: String = ""
    @State private var dnsKeySecret: String = ""
    @State private var ddnsEnabled: Bool = false
    @State private var ddnsRecordType: DdnsRecordType = .ipv4
    @State private var ddnsIntervalText: String = "300"

    public var body: some View {
        let palette = model.resolvedPalette
        let accent = Color(gnxHex: palette.accentHex)

        VStack(alignment: .leading, spacing: 14) {
            GNXGlassCard(palette: palette, theme: model.theme) {
                Text("本地同步目录")
                    .font(.system(size: 14, weight: .semibold))
                Text("选中文件夹后，Mac 同步端会监听本地改动并与 Storage Node 保持四向一致（保留冲突副本）。")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)

                HStack {
                    Text(model.config.rootDir.isEmpty ? "未选择目录" : model.config.rootDir)
                        .font(.system(size: 12, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(gnxHex: palette.navActiveBgHex), in: RoundedRectangle(cornerRadius: 8))

                    Button("选择目录…") {
                        model.pickSyncDirectory()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
                }

                Toggle("启用文件夹自动同步", isOn: Binding(
                    get: { model.config.enabled },
                    set: { model.setFolderSyncEnabled($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(accent)

                Picker("自动巡检周期", selection: $intervalSec) {
                    Text("每 15 秒").tag(15)
                    Text("每 30 秒").tag(30)
                    Text("每 60 秒").tag(60)
                    Text("每 5 分钟").tag(300)
                }
                .pickerStyle(.segmented)
            }

            GNXGlassCard(palette: palette, theme: model.theme) {
                HStack {
                    Text("服务端与连接")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    HStack(spacing: 6) {
                        Circle()
                            .fill(model.backendRunning ? Color.green : Color.secondary.opacity(0.4))
                            .frame(width: 8, height: 8)
                        Text(model.backendRunning
                             ? (model.backendManagedByApp ? "本机服务运行中 · 托管" : "本机服务运行中")
                             : "本机服务未启动")
                            .font(.system(size: 11))
                            .foregroundColor(model.backendRunning ? .green : .secondary)
                    }
                }

                LabeledContent("服务端地址") {
                    TextField("http://127.0.0.1:8765", text: $draftURL)
                        .textFieldStyle(.roundedBorder)
                }

                LabeledContent("Bearer Token") {
                    HStack {
                        if showToken {
                            TextField("gnx-dev-token", text: $draftToken)
                                .textFieldStyle(.roundedBorder)
                        } else {
                            SecureField("gnx-dev-token", text: $draftToken)
                                .textFieldStyle(.roundedBorder)
                        }
                        Button(showToken ? "隐藏" : "显示") {
                            showToken.toggle()
                        }
                        .buttonStyle(.bordered)
                    }
                }

                HStack(spacing: 8) {
                    Button("保存连接配置") {
                        model.saveConnectionAndAccount(
                            serverURL: draftURL,
                            token: draftToken,
                            accountName: model.config.accountName,
                            deviceLabel: model.config.deviceLabel,
                            intervalSec: intervalSec
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accent)

                    Button("测试连通性") {
                        Task { await model.testServerConnection(url: draftURL, token: draftToken) }
                    }
                    .buttonStyle(.bordered)

                    Button("复制手机配置") {
                        model.copyPairingSummaryForPhone()
                    }
                    .buttonStyle(.bordered)

                    if !model.connectionStatus.isEmpty {
                        Text(model.connectionStatus)
                            .font(.system(size: 11))
                            .foregroundColor(model.connectionStatus.hasPrefix("✓") ? .green : .secondary)
                    }
                }

                Divider()

                HStack(spacing: 10) {
                    if !model.backendRunning {
                        Button("启动本机服务") {
                            Task { await model.startLocalBackend() }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(accent)
                    } else if model.backendManagedByApp {
                        Button("停止托管服务") {
                            model.stopLocalBackend()
                        }
                        .buttonStyle(.bordered)
                    }

                    Toggle("开机后台自启", isOn: Binding(
                        get: { model.launchAgentInstalled },
                        set: { val in Task { await model.setLaunchAgentEnabled(val) } }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(accent)

                    Spacer()

                    if let lanFirst = model.networkRuntime?.lanUrls.first {
                        Text("局域网：\(lanFirst)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                }
            }

            GNXGlassCard(palette: palette, theme: model.theme) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("公网访问与内置 Lucky（有公网 IP 适用）")
                            .font(.system(size: 14, weight: .semibold))
                        Text(publicEnabled
                             ? "支持高位端口原生 HTTPS（避开 443）、DNS-01 证书与独立 DDNS 开关"
                             : "当前仅局域网同步（默认隐藏外网设置，保持界面极简）")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { publicEnabled },
                        set: { v in
                            publicEnabled = v
                            Task { await model.saveAndApplyNetworkConfig(buildNetworkConfigDraft()) }
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(accent)
                }

                if publicEnabled {
                    Divider()

                    if model.config.serverToken == SyncFolderConfig.defaultServerToken {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.shield.fill")
                                .foregroundColor(.orange)
                            Text("公网访问建议立即更换默认开发口令 `gnx-dev-token`")
                                .font(.system(size: 11))
                                .foregroundColor(.orange)
                            Spacer()
                            Button("生成 32 位强口令") {
                                Task { await model.generateStrongTokenAndApply() }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                            .controlSize(.small)
                        }
                        .padding(8)
                        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    } else {
                        HStack {
                            Text("强访问令牌已启用")
                                .font(.system(size: 11))
                                .foregroundColor(.green)
                            Spacer()
                            Button("轮换 32 位新口令") {
                                Task { await model.generateStrongTokenAndApply() }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }

                    LabeledContent("公网域名") {
                        TextField("gnx.example.com", text: $publicDomain)
                            .textFieldStyle(.roundedBorder)
                    }

                    LabeledContent("公网 HTTPS 端口") {
                        HStack(spacing: 8) {
                            TextField("18443", text: $publicHttpsPortText)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 96)
                            Text("避开 443 · 路由器将该端口转发至本机同端口")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                            Spacer()
                        }
                    }

                    Picker("HTTPS 证书方式", selection: $tlsMode) {
                        ForEach(PublicTlsMode.allCases, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    if tlsMode == .acmeDns01 {
                        Picker("DNS 服务商", selection: $dnsProvider) {
                            ForEach(DnsProviderKind.allCases) { p in
                                Text(p.displayName).tag(p)
                            }
                        }

                        if dnsProvider == .cloudflare || dnsProvider == .webhook {
                            LabeledContent(dnsProvider == .webhook ? "Webhook URL" : "API Token") {
                                SecureField(
                                    model.networkRuntime?.config.publicAccess.hasDnsToken == true
                                        ? "已保存（留空保留原密钥）"
                                        : (dnsProvider == .webhook ? "https://..." : "Cloudflare DNS:Edit Token"),
                                    text: $dnsToken
                                )
                                .textFieldStyle(.roundedBorder)
                            }
                        } else {
                            LabeledContent("AccessKey / SecretId") {
                                TextField("Key ID", text: $dnsKeyId)
                                    .textFieldStyle(.roundedBorder)
                            }
                            LabeledContent("SecretKey") {
                                SecureField(
                                    model.networkRuntime?.config.publicAccess.hasDnsKeySecret == true
                                        ? "已保存（留空保留原密钥）" : "Key Secret",
                                    text: $dnsKeySecret
                                )
                                .textFieldStyle(.roundedBorder)
                            }
                        }

                        HStack(spacing: 8) {
                            TextField("ACME 通知邮箱（可选）", text: $acmeEmail)
                                .textFieldStyle(.roundedBorder)
                            Button("签发 / 续期证书") {
                                Task {
                                    model.networkConfig = buildNetworkConfigDraft()
                                    await model.issueAcmeCertificate()
                                }
                            }
                            .buttonStyle(.bordered)
                            .disabled(model.publicBusy)
                        }

                        if let certExp = model.networkRuntime?.certExpiresAt, !certExp.isEmpty {
                            Text("证书已就绪（到期时间：\(String(certExp.prefix(10)))）")
                                .font(.system(size: 11))
                                .foregroundColor(.green)
                        } else if let status = model.networkRuntime?.config.publicAccess.certStatus.lastStatus, !status.isEmpty {
                            Text(status)
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    } else {
                        HStack {
                            TextField("证书路径 (.pem / fullchain.crt)", text: $customCertPath)
                                .textFieldStyle(.roundedBorder)
                            Button("选择证书…") {
                                pickPemFile(title: "选择 HTTPS 公钥证书 (.pem / .crt)") { customCertPath = $0 }
                            }
                            .buttonStyle(.bordered)
                        }
                        HStack {
                            TextField("私钥路径 (.key)", text: $customKeyPath)
                                .textFieldStyle(.roundedBorder)
                            Button("选择私钥…") {
                                pickPemFile(title: "选择 HTTPS 私钥文件 (.key / .pem)") { customKeyPath = $0 }
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    Divider()

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("启用内置 DDNS（自动解析公网 IP）")
                                .font(.system(size: 13, weight: .medium))
                            Text(ddnsEnabled
                                 ? "将定时向 DNS 服务商更新域名的公网 IP 记录"
                                 : "已关闭：适合已有 DDNS-GO / 路由器解析的用户，不会冲突")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: $ddnsEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .tint(accent)
                    }

                    if ddnsEnabled {
                        HStack(spacing: 10) {
                            Picker("记录类型", selection: $ddnsRecordType) {
                                ForEach(DdnsRecordType.allCases) { r in
                                    Text(r.displayName).tag(r)
                                }
                            }
                            .frame(maxWidth: 230)
                            TextField("间隔秒", text: $ddnsIntervalText)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 72)
                            Button("立即更新解析") {
                                Task {
                                    model.networkConfig = buildNetworkConfigDraft()
                                    await model.runDdnsNow()
                                }
                            }
                            .buttonStyle(.bordered)
                            .disabled(model.publicBusy)
                        }
                        if let ddnsStatus = model.networkRuntime?.config.publicAccess.ddns.lastStatus, !ddnsStatus.isEmpty {
                            Text(ddnsStatus)
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }

                    HStack(spacing: 8) {
                        Button("保存并启用公网") {
                            Task { await model.saveAndApplyNetworkConfig(buildNetworkConfigDraft()) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(accent)
                        .disabled(model.publicBusy)

                        Button("检测公网 HTTPS 连通性") {
                            Task { await model.probePublicEndpoint() }
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.publicBusy)

                        Button("外网地址填入客户端") {
                            Task {
                                await model.saveAndApplyNetworkConfig(buildNetworkConfigDraft(), applyClientURL: true)
                                draftURL = model.config.serverURL
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.publicBusy || publicDomain.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }

                if !model.publicActionStatus.isEmpty {
                    Text(model.publicActionStatus)
                        .font(.system(size: 11))
                        .foregroundColor(model.publicActionIsError ? .red : .secondary)
                }
            }
        }
        .onAppear {
            syncDraftsFromModel()
            Task { await model.refreshBackendAndNetworkStatus() }
        }
        .onChange(of: model.config.serverToken) { _, newToken in
            draftToken = newToken
        }
    }

    private func syncDraftsFromModel() {
        draftURL = model.config.serverURL
        draftToken = model.config.serverToken
        intervalSec = model.config.autoSyncIntervalSec

        let pa = model.networkConfig.publicAccess
        publicEnabled = pa.enabled
        publicDomain = pa.domain
        publicHttpsPortText = String(pa.httpsPort)
        tlsMode = pa.tlsMode
        customCertPath = pa.customCertPath
        customKeyPath = pa.customKeyPath
        acmeEmail = pa.acmeEmail
        dnsProvider = pa.dnsProvider
        dnsToken = pa.dnsToken
        dnsKeyId = pa.dnsKeyId
        dnsKeySecret = pa.dnsKeySecret
        ddnsEnabled = pa.ddns.enabled
        ddnsRecordType = pa.ddns.recordType
        ddnsIntervalText = String(pa.ddns.intervalSec)
    }

    private func buildNetworkConfigDraft() -> BackendNetworkConfig {
        var next = model.networkConfig
        next.publicAccess.enabled = publicEnabled
        next.publicAccess.domain = publicDomain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        next.publicAccess.httpsPort = max(1, min(65535, Int(publicHttpsPortText) ?? 18443))
        next.publicAccess.tlsMode = tlsMode
        next.publicAccess.customCertPath = customCertPath.trimmingCharacters(in: .whitespacesAndNewlines)
        next.publicAccess.customKeyPath = customKeyPath.trimmingCharacters(in: .whitespacesAndNewlines)
        next.publicAccess.acmeEmail = acmeEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        next.publicAccess.dnsProvider = dnsProvider
        next.publicAccess.dnsToken = dnsToken.trimmingCharacters(in: .whitespacesAndNewlines)
        next.publicAccess.dnsKeyId = dnsKeyId.trimmingCharacters(in: .whitespacesAndNewlines)
        next.publicAccess.dnsKeySecret = dnsKeySecret.trimmingCharacters(in: .whitespacesAndNewlines)
        next.publicAccess.ddns.enabled = ddnsEnabled
        next.publicAccess.ddns.recordType = ddnsRecordType
        next.publicAccess.ddns.intervalSec = max(60, min(86400, Int(ddnsIntervalText) ?? 300))
        return next
    }

    private func pickPemFile(title: String, onSelect: (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = title
        if panel.runModal() == .OK, let url = panel.url {
            onSelect(url.path)
        }
    }
}

// MARK: - 3. 扩展同步（跨端剪贴板已接入 · 笔记下一阶段接入）

public struct ExtensionsSyncSectionView: View {
    @ObservedObject public var model: SyncAppModel

    public var body: some View {
        let palette = model.resolvedPalette
        let accent = Color(gnxHex: palette.accentHex)

        VStack(alignment: .leading, spacing: 14) {
            GNXGlassCard(palette: palette, theme: model.theme) {
                HStack {
                    Label("同步剪贴板（Mac ↔ Fold S）", systemImage: "doc.on.clipboard")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Text(model.extensions.clipboard.enabled ? "已开启 · v\(model.clipboardRev)" : "已关闭")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Color(gnxHex: palette.navActiveBgHex), in: Capsule())
                        .foregroundColor(model.extensions.clipboard.enabled ? accent : .secondary)
                }
                Text("自动监听本机纯文本剪贴板并同步至服务端 `/clipboard`，内置 SHA-256 防回环去重并自动屏蔽密码管理器密文与文件拖拽。")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)

                VStack(alignment: .leading, spacing: 8) {
                    Toggle("启用剪贴板自动同步", isOn: Binding(
                        get: { model.extensions.clipboard.enabled },
                        set: { v in model.updateExtensions { $0.clipboard.enabled = v } }
                    ))
                    Toggle("仅同步纯文本（跳过文件/隐私密文）", isOn: Binding(
                        get: { model.extensions.clipboard.syncTextOnly },
                        set: { v in model.updateExtensions { $0.clipboard.syncTextOnly = v } }
                    ))
                    .disabled(!model.extensions.clipboard.enabled)
                    Toggle("收到远端剪贴板更新后自动写入本机剪贴板", isOn: Binding(
                        get: { model.extensions.clipboard.autoWriteToPasteboard },
                        set: { v in model.updateExtensions { $0.clipboard.autoWriteToPasteboard = v } }
                    ))
                    .disabled(!model.extensions.clipboard.enabled)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(accent)

                Picker("云端保留时长", selection: Binding(
                    get: { model.extensions.clipboard.retentionMinutes },
                    set: { mins in model.updateExtensions { $0.clipboard.retentionMinutes = mins } }
                )) {
                    Text("15 分钟").tag(15)
                    Text("1 小时").tag(60)
                    Text("6 小时").tag(360)
                    Text("24 小时").tag(1440)
                }
                .pickerStyle(.segmented)
                .disabled(!model.extensions.clipboard.enabled)

                HStack(spacing: 8) {
                    Button("推送本机剪贴板") {
                        Task { await model.pushCurrentPasteboardNow() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accent)

                    Button("拉取云端") {
                        Task { await model.syncClipboardNow(pushCurrent: false) }
                    }
                    .buttonStyle(.bordered)

                    if !model.clipboardHistory.isEmpty {
                        Button("清空云端") {
                            Task { await model.clearRemoteClipboard() }
                        }
                        .buttonStyle(.bordered)
                    }

                    Spacer()
                }

                if !model.clipboardStatus.isEmpty {
                    Text(model.clipboardStatus)
                        .font(.system(size: 11))
                        .foregroundColor(model.clipboardIsError ? .red : .secondary)
                }

                if !model.clipboardHistory.isEmpty {
                    Divider()
                    Text("最近跨端剪贴板（点击复制回本机）")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.secondary)

                    VStack(spacing: 6) {
                        ForEach(model.clipboardHistory.prefix(6)) { entry in
                            let rowShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.text)
                                        .font(.system(size: 12))
                                        .lineLimit(2)
                                    Text("v\(entry.rev) · 来自 \(entry.sourceDevice)（\(entry.sourcePlatform)）")
                                        .font(.system(size: 10))
                                        .foregroundColor(.secondary)
                                }
                                Spacer(minLength: 6)
                                Button("复制") {
                                    model.copyHistoryItemToPasteboard(entry)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Color(gnxHex: palette.navActiveBgHex).opacity(0.55), in: rowShape)
                        }
                    }
                }
            }

            GNXGlassCard(palette: palette, theme: model.theme) {
                HStack {
                    Label("同步笔记（三端互通）", systemImage: "note.text")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Text("下一阶段接入（Slice 3）")
                        .font(.system(size: 11))
                        .foregroundColor(accent)
                }
                Text("打通 GNX 应用内 NotesPage、同步目录 `.md` 文件与 Mac 备忘录之间的增量同步与双向冲突保留。")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)

                VStack(alignment: .leading, spacing: 8) {
                    Toggle("启用多端笔记同步", isOn: Binding(
                        get: { model.extensions.notes.enabled },
                        set: { v in model.updateExtensions { $0.notes.enabled = v } }
                    ))

                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("同步 GNX 工作区笔记", isOn: Binding(
                            get: { model.extensions.notes.syncGnxNotes },
                            set: { v in model.updateExtensions { $0.notes.syncGnxNotes = v } }
                        ))
                        Toggle("同步鸿蒙笔记", isOn: Binding(
                            get: { model.extensions.notes.syncHarmonyNotes },
                            set: { v in model.updateExtensions { $0.notes.syncHarmonyNotes = v } }
                        ))
                        Toggle("同步 Mac 笔记（Apple Notes / Markdown）", isOn: Binding(
                            get: { model.extensions.notes.syncMacNotes },
                            set: { v in model.updateExtensions { $0.notes.syncMacNotes = v } }
                        ))
                    }
                    .padding(.leading, 12)
                    .disabled(!model.extensions.notes.enabled)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(accent)
            }
        }
    }
}

// MARK: - 4. 账号与外观（1:1 对齐 GNX 6 套配色 & 磨砂/清透双玻璃）

public struct AccountAppearanceSectionView: View {
    @ObservedObject public var model: SyncAppModel
    @State private var draftAccount: String = ""
    @State private var draftDevice: String = ""

    private let columns = [GridItem(.adaptive(minimum: 168), spacing: 10)]

    public var body: some View {
        let palette = model.resolvedPalette
        let accent = Color(gnxHex: palette.accentHex)

        VStack(alignment: .leading, spacing: 14) {
            GNXGlassCard(palette: palette, theme: model.theme) {
                Text("账号与设备管理")
                    .font(.system(size: 14, weight: .semibold))
                LabeledContent("账号名称") {
                    TextField("Natsuho", text: $draftAccount)
                        .textFieldStyle(.roundedBorder)
                }
                LabeledContent("设备标签") {
                    TextField("Mac mini", text: $draftDevice)
                        .textFieldStyle(.roundedBorder)
                }
                HStack(spacing: 10) {
                    Button("保存资料") {
                        model.saveConnectionAndAccount(
                            serverURL: model.config.serverURL,
                            token: model.config.serverToken,
                            accountName: draftAccount,
                            deviceLabel: draftDevice,
                            intervalSec: model.config.autoSyncIntervalSec
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accent)

                    Button("重置令牌与上传会话") {
                        model.resetCredentialsAndSessions()
                    }
                    .buttonStyle(.bordered)
                }
            }

            GNXGlassCard(palette: palette, theme: model.theme) {
                HStack {
                    Text("外观与配色方案（与 GNX 保持一致）")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Toggle("跟随系统深浅", isOn: Binding(
                        get: { model.theme.followSystem },
                        set: { model.setFollowSystem($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(accent)
                }

                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(GNXTheme.palettes) { item in
                        let selected = palette.id == item.id && (!model.theme.followSystem || item.isDark == model.systemIsDark)
                        let cardShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                        Button {
                            model.selectPalette(item.id)
                        } label: {
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(Color(gnxHex: item.accentHex))
                                    .frame(width: 14, height: 14)
                                    .overlay(
                                        Circle().stroke(Color(gnxHex: item.bgBottomHex), lineWidth: 2)
                                    )
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(item.isDark ? .white : .black)
                                    Text(item.subtitle)
                                        .font(.system(size: 10))
                                        .foregroundColor(item.isDark ? .white.opacity(0.68) : .black.opacity(0.6))
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                LinearGradient(
                                    colors: [Color(gnxHex: item.bgTopHex), Color(gnxHex: item.bgBottomHex)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                in: cardShape
                            )
                            .overlay(
                                cardShape.stroke(
                                    selected ? Color(gnxHex: item.accentHex) : Color.gray.opacity(0.25),
                                    lineWidth: selected ? 2 : 0.8
                                )
                            )
                            .contentShape(cardShape)
                        }
                        .buttonStyle(
                            GNXCardButtonStyle(
                                radius: 10,
                                reduceMotion: model.theme.reduceMotion,
                                hoverTint: .clear
                            )
                        )
                    }
                }

                Divider()

                Picker("玻璃光学质感", selection: Binding(
                    get: { model.theme.glassStyle },
                    set: { model.setGlassStyle($0) }
                )) {
                    ForEach(GlassStyle.allCases, id: \.self) { style in
                        Text("\(style.displayName) · \(style.subtitle)").tag(style)
                    }
                }
                .pickerStyle(.segmented)

                HStack {
                    Text("模糊半径：\(model.theme.glassBlur)")
                        .font(.system(size: 12))
                        .frame(width: 100, alignment: .leading)
                    Slider(
                        value: Binding(
                            get: { Double(model.theme.glassBlur) },
                            set: { model.setGlassBlur(Int($0)) }
                        ),
                        in: 4...36,
                        step: 1
                    )
                    .tint(accent)
                }

                HStack {
                    Text("玻璃不透明度：\(model.theme.glassOpacity)%")
                        .font(.system(size: 12))
                        .frame(width: 120, alignment: .leading)
                    Slider(
                        value: Binding(
                            get: { Double(model.theme.glassOpacity) },
                            set: { model.setGlassOpacity(Int($0)) }
                        ),
                        in: 8...55,
                        step: 1
                    )
                    .tint(accent)
                }

                Toggle("减弱动态效果（关闭按压微缩）", isOn: Binding(
                    get: { model.theme.reduceMotion },
                    set: { model.setReduceMotion($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(accent)
            }
        }
        .onAppear {
            draftAccount = model.config.accountName
            draftDevice = model.config.deviceLabel
        }
    }
}
