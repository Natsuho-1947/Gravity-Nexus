import AppKit
import GNXSyncCore
import SwiftUI

// MARK: - 1. 文件库（Mac Finder 树形工作区 · 与 GNX 保持一致）

/// 仅在同步进行中挂载，避免 SwiftUI repeatForever 动画在空闲期持续空转烧 CPU
private struct SyncSpinningIcon: View {
    @State private var angle: Double = 0

    var body: some View {
        Image(systemName: "arrow.triangle.2.circlepath")
            .font(.system(size: 11, weight: .semibold))
            .rotationEffect(.degrees(angle))
            .onAppear {
                withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
                    angle = 360
                }
            }
            .onDisappear {
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) {
                    angle = 0
                }
            }
    }
}

private enum WorkspaceIconHelper {
    static func symbol(for kind: WorkspaceFileKind) -> String {
        switch kind {
        case .folder: return "folder.fill"
        case .image: return "photo.fill"
        case .video: return "film.fill"
        case .audio: return "music.note"
        case .pdf: return "doc.richtext.fill"
        case .sheet: return "tablecells.fill"
        case .doc: return "doc.text.fill"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .archive: return "doc.zipper"
        case .other: return "doc.fill"
        }
    }

    static func color(for kind: WorkspaceFileKind, accent: Color) -> Color {
        switch kind {
        case .folder: return Color(red: 0.22, green: 0.65, blue: 0.96)
        case .image: return Color(red: 0.68, green: 0.36, blue: 0.92)
        case .video: return Color(red: 0.39, green: 0.40, blue: 0.95)
        case .audio: return Color(red: 0.96, green: 0.52, blue: 0.16)
        case .pdf: return Color(red: 0.89, green: 0.25, blue: 0.25)
        case .sheet: return Color(red: 0.16, green: 0.72, blue: 0.42)
        case .doc: return Color(red: 0.20, green: 0.50, blue: 0.94)
        case .code: return Color(red: 0.08, green: 0.66, blue: 0.64)
        case .archive: return accent
        case .other: return .secondary
        }
    }

    static func statusColor(_ status: WorkspaceEntryStatus, accent: Color) -> Color {
        switch status {
        case .folder: return Color(red: 0.22, green: 0.65, blue: 0.96)
        case .synced: return .green
        case .pending: return accent
        case .remoteOnly: return .blue
        case .conflict: return .orange
        }
    }
}

public struct FilesStatusSectionView: View {
    @ObservedObject public var model: SyncAppModel
    @State private var filter: WorkspaceFilterMode = .all
    @State private var sortMode: WorkspaceSortMode = .nameAsc
    @State private var searchQuery: String = ""
    @State private var isGridView: Bool = true
    @State private var selectedKey: String = ""
    @State private var showSettingsDrawer: Bool = false
    @State private var showNewFolderPrompt: Bool = false
    @State private var newFolderName: String = ""
    @State private var pendingDeleteNode: WorkspaceNode?

    private let gridColumns = [GridItem(.adaptive(minimum: 112, maximum: 136), spacing: 10)]

    public var body: some View {
        let palette = model.resolvedPalette
        let accent = Color(gnxHex: palette.accentHex)
        let nodes = currentNodes()
        let selectedNode = nodes.first(where: { $0.key == selectedKey })

        VStack(alignment: .leading, spacing: 12) {
            GNXGlassCard(palette: palette, theme: model.theme, paddingAmount: 14) {
                topFinderToolbar(palette: palette, accent: accent)

                if showNewFolderPrompt {
                    newFolderBar(palette: palette, accent: accent)
                }

                if showSettingsDrawer {
                    workspaceSettingsPanel(palette: palette, accent: accent)
                }

                filterSortSearchBar(palette: palette, accent: accent)

                if !model.conflicts.isEmpty {
                    conflictsBanner(palette: palette, accent: accent)
                }

                Divider()

                workspaceCanvas(nodes: nodes, palette: palette, accent: accent)

                if let target = model.versionTarget {
                    Divider()
                    versionHistoryDrawer(node: target, palette: palette, accent: accent)
                }

                Divider()

                bottomInfoBar(nodes: nodes, selectedNode: selectedNode, accent: accent)
            }
        }
        .alert("确认删除", isPresented: Binding(
            get: { pendingDeleteNode != nil },
            set: { if !$0 { pendingDeleteNode = nil } }
        )) {
            Button("取消", role: .cancel) {
                pendingDeleteNode = nil
            }
            Button("删除", role: .destructive) {
                if let target = pendingDeleteNode {
                    pendingDeleteNode = nil
                    if selectedKey == target.key {
                        selectedKey = ""
                    }
                    Task { await model.deleteWorkspaceNode(target) }
                }
            }
        } message: {
            if let target = pendingDeleteNode {
                Text(target.isFolder
                     ? "确定删除文件夹「\(target.name)」及其所有内容吗？开启自动同步时将同步移除云端对应文件。"
                     : "确定删除「\(target.name)」吗？")
            }
        }
    }

    @ViewBuilder
    private func topFinderToolbar(palette: GNXPalette, accent: Color) -> some View {
        HStack(spacing: 8) {
            Button {
                selectedKey = ""
                model.currentWorkspaceDir = WorkspaceBrowser.parentDir(of: model.currentWorkspaceDir)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11.5, weight: .semibold))
                    .frame(width: 14, height: 14)
            }
            .buttonStyle(GNXQuickPillButtonStyle.icon(palette: palette, reduceMotion: model.theme.reduceMotion))
            .disabled(model.currentWorkspaceDir.isEmpty)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    let crumbs = WorkspaceBrowser.breadcrumbs(for: model.currentWorkspaceDir)
                    ForEach(Array(crumbs.enumerated()), id: \.element.id) { idx, seg in
                        if idx > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9))
                                .foregroundColor(.secondary)
                        }
                        Button {
                            selectedKey = ""
                            model.currentWorkspaceDir = seg.relPath
                        } label: {
                            Text(seg.label)
                                .font(.system(size: 13, weight: idx == crumbs.count - 1 ? .semibold : .regular))
                                .foregroundColor(idx == crumbs.count - 1 ? .primary : .secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                        }
                        .buttonStyle(
                            GNXCardButtonStyle(
                                radius: 6,
                                reduceMotion: model.theme.reduceMotion,
                                hoverTint: Color.primary.opacity(palette.isDark ? 0.08 : 0.05)
                            )
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 2) {
                toolbarIconButton(systemName: "square.grid.2x2", active: isGridView, palette: palette, accent: accent) {
                    isGridView = true
                }
                toolbarIconButton(systemName: "list.bullet", active: !isGridView, palette: palette, accent: accent) {
                    isGridView = false
                }
            }
            .padding(2)
            .background(Color(gnxHex: palette.navActiveBgHex).opacity(0.6), in: RoundedRectangle(cornerRadius: 7))

            MacFloatRow(radius: 7, reduceMotion: model.theme.reduceMotion) {
                Menu {
                    Button("新建文件夹", systemImage: "folder.badge.plus") {
                        newFolderName = ""
                        showNewFolderPrompt = true
                    }
                    Button("导入文件到本地目录…", systemImage: "doc.badge.plus") {
                        Task { await model.importFilesIntoWorkspace(immediatelySync: false) }
                    }
                    Button("上传新文件并立即同步…", systemImage: "arrow.up.doc") {
                        Task { await model.importFilesIntoWorkspace(immediatelySync: true) }
                    }
                    if let clip = model.copiedWorkspaceFile {
                        Divider()
                        Button("粘贴「\(clip.name)」", systemImage: "doc.on.clipboard") {
                            Task { await model.pasteCopiedWorkspaceFile() }
                        }
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.primary)
                        .frame(width: 26, height: 24)
                        .background(
                            Color.primary.opacity(palette.isDark ? 0.11 : 0.06),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(Color(gnxHex: palette.glassBorderHex), lineWidth: 0.75)
                        )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 26, height: 24)
                .disabled(model.config.rootDir.isEmpty)
                .opacity(model.config.rootDir.isEmpty ? 0.45 : 1.0)
            }

            Button {
                Task { await model.syncNow() }
            } label: {
                HStack(spacing: 4) {
                    if model.isSyncing && !model.theme.reduceMotion {
                        SyncSpinningIcon()
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    Text(model.isSyncing ? "同步中" : "同步")
                        .font(.system(size: 12, weight: .medium))
                }
            }
            .buttonStyle(
                GNXQuickPillButtonStyle.primary(
                    accent: accent,
                    onAccent: Color(gnxHex: palette.onAccentHex),
                    reduceMotion: model.theme.reduceMotion,
                    compact: true
                )
            )
            .disabled(model.isSyncing)

            Button {
                showSettingsDrawer.toggle()
            } label: {
                Image(systemName: showSettingsDrawer ? "gearshape.fill" : "gearshape")
                    .font(.system(size: 11.5))
                    .frame(width: 14, height: 14)
            }
            .buttonStyle(
                GNXQuickPillButtonStyle.icon(
                    palette: palette,
                    active: showSettingsDrawer,
                    accent: accent,
                    reduceMotion: model.theme.reduceMotion
                )
            )
            .help("文件库设置")
        }

        if !model.statusMessage.isEmpty {
            Text(model.statusMessage)
                .font(.system(size: 11))
                .foregroundColor(model.statusIsError ? .red : .secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func toolbarIconButton(
        systemName: String,
        active: Bool,
        palette: GNXPalette,
        accent: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11))
                .foregroundColor(active ? accent : .secondary)
                .frame(width: 22, height: 20)
                .background(active ? Color(gnxHex: palette.navActiveBgHex) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(
            GNXCardButtonStyle(
                radius: 5,
                reduceMotion: model.theme.reduceMotion,
                hoverTint: active ? .clear : Color.primary.opacity(palette.isDark ? 0.08 : 0.05)
            )
        )
    }

    @ViewBuilder
    private func newFolderBar(palette: GNXPalette, accent: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "folder.badge.plus")
                .foregroundColor(accent)
            TextField("输入新文件夹名称…", text: $newFolderName)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    let name = newFolderName
                    showNewFolderPrompt = false
                    newFolderName = ""
                    Task { await model.createWorkspaceFolder(named: name) }
                }
            Button("创建") {
                let name = newFolderName
                showNewFolderPrompt = false
                newFolderName = ""
                Task { await model.createWorkspaceFolder(named: name) }
            }
            .buttonStyle(
                GNXQuickPillButtonStyle.primary(
                    accent: accent,
                    onAccent: Color(gnxHex: palette.onAccentHex),
                    reduceMotion: model.theme.reduceMotion,
                    compact: true
                )
            )
            Button("取消") {
                showNewFolderPrompt = false
                newFolderName = ""
            }
            .buttonStyle(
                GNXQuickPillButtonStyle.secondary(
                    palette: palette,
                    reduceMotion: model.theme.reduceMotion,
                    compact: true
                )
            )
        }
        .padding(8)
        .background(Color(gnxHex: palette.navActiveBgHex).opacity(0.65), in: RoundedRectangle(cornerRadius: 9))
    }

    @ViewBuilder
    private func workspaceSettingsPanel(palette: GNXPalette, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("工作区同步设置")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(model.config.lastSyncAt.isEmpty ? "尚未同步" : "上次同步：\(model.config.lastSyncAt)")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }
            HStack(spacing: 8) {
                Text(model.config.rootDir.isEmpty ? "尚未绑定本地文件夹" : model.config.rootDir)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("选择目录…") {
                    model.pickSyncDirectory()
                }
                .buttonStyle(
                    GNXQuickPillButtonStyle.secondary(
                        palette: palette,
                        reduceMotion: model.theme.reduceMotion,
                        compact: true
                    )
                )
                if !model.config.rootDir.isEmpty {
                    Button("在 Finder 中打开") {
                        model.openFolderInFinder(relPath: model.currentWorkspaceDir)
                    }
                    .buttonStyle(
                        GNXQuickPillButtonStyle.secondary(
                            palette: palette,
                            reduceMotion: model.theme.reduceMotion,
                            compact: true
                        )
                    )
                }
            }
            HStack(spacing: 12) {
                Toggle("自动同步", isOn: Binding(
                    get: { model.config.enabled },
                    set: { model.setFolderSyncEnabled($0) }
                ))
                .toggleStyle(
                    GNXSwitchToggleStyle(
                        accent: accent,
                        palette: palette,
                        reduceMotion: model.theme.reduceMotion
                    )
                )

                Spacer()

                Button("立即扫描") {
                    Task { await model.refreshLocalScan() }
                }
                .buttonStyle(
                    GNXQuickPillButtonStyle.secondary(
                        palette: palette,
                        reduceMotion: model.theme.reduceMotion,
                        compact: true
                    )
                )

                Button("重置断点会话") {
                    model.resetCredentialsAndSessions()
                }
                .buttonStyle(
                    GNXQuickPillButtonStyle.secondary(
                        palette: palette,
                        reduceMotion: model.theme.reduceMotion,
                        compact: true
                    )
                )
            }
        }
        .padding(10)
        .background(Color(gnxHex: palette.navActiveBgHex).opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private func filterSortSearchBar(palette: GNXPalette, accent: Color) -> some View {
        HStack(spacing: 8) {
            ForEach(WorkspaceFilterMode.allCases) { item in
                let badge = countForFilter(item)
                let active = filter == item
                let pillShape = RoundedRectangle(cornerRadius: 7, style: .continuous)
                Button {
                    selectedKey = ""
                    filter = item
                } label: {
                    Text("\(item.rawValue) (\(badge))")
                        .font(.system(size: 11, weight: active ? .semibold : .regular))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(active ? accent : Color(gnxHex: palette.navActiveBgHex), in: pillShape)
                        .foregroundColor(active ? Color(gnxHex: palette.onAccentHex) : .primary)
                        .contentShape(pillShape)
                }
                .buttonStyle(
                    GNXCardButtonStyle(
                        radius: 7,
                        reduceMotion: model.theme.reduceMotion,
                        hoverTint: active ? .clear : Color.primary.opacity(palette.isDark ? 0.08 : 0.05)
                    )
                )
            }

            Spacer(minLength: 4)

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                TextField("搜索文件名…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .frame(width: 120)
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .padding(2)
                    }
                    .buttonStyle(
                        GNXCardButtonStyle(
                            radius: 6,
                            reduceMotion: model.theme.reduceMotion,
                            hoverTint: Color.primary.opacity(0.08)
                        )
                    )
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color(gnxHex: palette.navActiveBgHex).opacity(0.65), in: RoundedRectangle(cornerRadius: 7))

            GNXMenuPicker(
                selection: $sortMode,
                options: WorkspaceSortMode.allCases.map { GNXSegmentedOption($0, $0.rawValue) },
                palette: palette,
                reduceMotion: model.theme.reduceMotion
            )
        }
    }

    @ViewBuilder
    private func conflictsBanner(palette: GNXPalette, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("待处理同步冲突（\(model.conflicts.count) 项）", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.orange)

            ForEach(model.conflicts) { conflict in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(conflict.relPath)
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                        Text("\(conflict.kind.rawValue) · 远端 \(formatBytes(conflict.remoteSize)) · 本地 \(formatBytes(conflict.localSize))")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button("保留本地") {
                        Task { await model.resolveConflict(id: conflict.id, action: .keepLocal) }
                    }
                    .buttonStyle(
                        GNXQuickPillButtonStyle.secondary(
                            palette: palette,
                            reduceMotion: model.theme.reduceMotion,
                            compact: true
                        )
                    )
                    Button("采用远端") {
                        Task { await model.resolveConflict(id: conflict.id, action: .takeRemote) }
                    }
                    .buttonStyle(
                        GNXQuickPillButtonStyle.secondary(
                            palette: palette,
                            reduceMotion: model.theme.reduceMotion,
                            compact: true
                        )
                    )
                    if conflict.kind == .dualEdit {
                        Button("保留副本") {
                            Task { await model.resolveConflict(id: conflict.id, action: .saveCopy) }
                        }
                        .buttonStyle(
                            GNXQuickPillButtonStyle.primary(
                                accent: accent,
                                onAccent: Color(gnxHex: palette.onAccentHex),
                                reduceMotion: model.theme.reduceMotion,
                                compact: true
                            )
                        )
                    }
                }
            }
        }
        .padding(10)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
    }

    @ViewBuilder
    private func workspaceCanvas(nodes: [WorkspaceNode], palette: GNXPalette, accent: Color) -> some View {
        Group {
            if nodes.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: model.config.rootDir.isEmpty ? "folder.badge.questionmark" : "tray")
                        .font(.system(size: 28))
                        .foregroundColor(.secondary)
                    Text(model.config.rootDir.isEmpty
                         ? "尚未设置同步目录，点击右上角齿轮按钮绑定 Mac 本地目录"
                         : (currentDirEmptyMessage()))
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 220)
            } else if isGridView {
                LazyVGrid(columns: gridColumns, spacing: 10) {
                    ForEach(nodes) { node in
                        finderTile(node: node, palette: palette, accent: accent)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 220, alignment: .topLeading)
            } else {
                VStack(spacing: 5) {
                    ForEach(nodes) { node in
                        finderRow(node: node, palette: palette, accent: accent)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 220, alignment: .topLeading)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            selectedKey = ""
        }
        .contextMenu {
            blankContextMenu()
        }
    }

    @ViewBuilder
    private func finderTile(node: WorkspaceNode, palette: GNXPalette, accent: Color) -> some View {
        let selected = selectedKey == node.key
        let tileShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let iconColor = WorkspaceIconHelper.color(for: node.kind, accent: accent)
        let badgeColor = WorkspaceIconHelper.statusColor(node.syncStatus, accent: accent)

        MacFloatRow(radius: 10, reduceMotion: model.theme.reduceMotion) {
            VStack(spacing: 7) {
                HStack {
                    Spacer(minLength: 0)
                    statusBadgeView(node: node, accent: accent, badgeColor: badgeColor)
                }

                Image(systemName: WorkspaceIconHelper.symbol(for: node.kind))
                    .font(.system(size: 32, weight: .medium))
                    .foregroundColor(iconColor)
                    .frame(height: 36)

                Text(node.name)
                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(height: 28, alignment: .top)
            }
            .padding(9)
            .frame(maxWidth: .infinity)
            .background(
                selected ? Color(gnxHex: palette.navActiveBgHex) : Color(gnxHex: palette.navActiveBgHex).opacity(0.32),
                in: tileShape
            )
            .overlay(
                tileShape.strokeBorder(
                    selected ? accent : Color.clear,
                    lineWidth: selected ? 1.5 : 0
                )
            )
            .contentShape(tileShape)
            .onTapGesture(count: 2) {
                selectedKey = node.key
                Task { await model.openWorkspaceNode(node) }
            }
            .onTapGesture(count: 1) {
                selectedKey = node.key
            }
            .contextMenu {
                nodeContextMenu(node: node)
            }
        }
    }

    @ViewBuilder
    private func finderRow(node: WorkspaceNode, palette: GNXPalette, accent: Color) -> some View {
        let selected = selectedKey == node.key
        let rowShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let iconColor = WorkspaceIconHelper.color(for: node.kind, accent: accent)
        let badgeColor = WorkspaceIconHelper.statusColor(node.syncStatus, accent: accent)

        MacFloatRow(radius: 8, reduceMotion: model.theme.reduceMotion) {
            HStack(spacing: 10) {
                Image(systemName: WorkspaceIconHelper.symbol(for: node.kind))
                    .font(.system(size: 15))
                    .foregroundColor(iconColor)
                    .frame(width: 20)

                Text(node.name)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                    .lineLimit(1)

                Spacer(minLength: 8)

                statusBadgeView(node: node, accent: accent, badgeColor: badgeColor)

                Text(node.isFolder ? (node.childCount == 0 ? "空" : "\(node.childCount) 项") : formatBytes(node.size))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .frame(width: 68, alignment: .trailing)

                if !node.updatedAt.isEmpty {
                    Text(String(node.updatedAt.prefix(10)))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.secondary)
                        .frame(width: 74, alignment: .trailing)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                selected ? Color(gnxHex: palette.navActiveBgHex) : Color(gnxHex: palette.navActiveBgHex).opacity(0.32),
                in: rowShape
            )
            .overlay(
                rowShape.strokeBorder(selected ? accent : Color.clear, lineWidth: selected ? 1.2 : 0)
            )
            .contentShape(rowShape)
            .onTapGesture(count: 2) {
                selectedKey = node.key
                Task { await model.openWorkspaceNode(node) }
            }
            .onTapGesture(count: 1) {
                selectedKey = node.key
            }
            .contextMenu {
                nodeContextMenu(node: node)
            }
        }
    }

    @ViewBuilder
    private func statusBadgeView(node: WorkspaceNode, accent: Color, badgeColor: Color) -> some View {
        if node.isFolder {
            HStack(spacing: 3) {
                if node.conflictCount > 0 {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 8))
                        .foregroundColor(.orange)
                } else if node.unsyncedCount > 0 {
                    Circle().fill(accent).frame(width: 5, height: 5)
                }
                Text(node.childCount == 0 ? "空" : "\(node.childCount)")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.07), in: Capsule())
        } else {
            HStack(spacing: 3) {
                Image(systemName: syncSymbol(node.syncStatus))
                    .font(.system(size: 8, weight: .bold))
                Text(node.syncStatus.label)
                    .font(.system(size: 9, weight: .medium))
            }
            .foregroundColor(badgeColor)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(badgeColor.opacity(0.14), in: Capsule())
        }
    }

    @ViewBuilder
    private func nodeContextMenu(node: WorkspaceNode) -> some View {
        if node.isFolder {
            Button("打开文件夹") {
                selectedKey = ""
                model.currentWorkspaceDir = node.relPath
            }
            if !model.config.rootDir.isEmpty {
                Button("在 Finder 中显示") {
                    model.openFolderInFinder(relPath: node.relPath)
                }
            }
            Divider()
            Button("删除文件夹", role: .destructive) {
                pendingDeleteNode = node
            }
        } else {
            Button(node.syncStatus == .remoteOnly ? "下载并打开" : "打开文件") {
                Task { await model.openWorkspaceNode(node) }
            }
            if node.syncStatus == .remoteOnly || !node.fileId.isEmpty {
                Button("下载到本地") {
                    Task { await model.downloadWorkspaceNode(node) }
                }
            }
            Button("复制") {
                model.copyWorkspaceFile(node)
            }
            if let clip = model.copiedWorkspaceFile {
                Button("粘贴「\(clip.name)」到当前目录") {
                    Task { await model.pasteCopiedWorkspaceFile() }
                }
            }
            if !node.fileId.isEmpty {
                Button("查看历史版本") {
                    Task { await model.loadVersions(for: node) }
                }
            }
            if node.syncStatus != .remoteOnly && !model.config.rootDir.isEmpty {
                Button("在 Finder 中定位") {
                    model.openFolderInFinder(relPath: node.relPath)
                }
            }
            Divider()
            Button("删除", role: .destructive) {
                pendingDeleteNode = node
            }
        }
    }

    @ViewBuilder
    private func blankContextMenu() -> some View {
        Button("新建文件夹") {
            newFolderName = ""
            showNewFolderPrompt = true
        }
        .disabled(model.config.rootDir.isEmpty)

        Button("导入文件到当前目录…") {
            Task { await model.importFilesIntoWorkspace(immediatelySync: false) }
        }
        .disabled(model.config.rootDir.isEmpty)

        if let clip = model.copiedWorkspaceFile {
            Button("粘贴「\(clip.name)」") {
                Task { await model.pasteCopiedWorkspaceFile() }
            }
            .disabled(model.config.rootDir.isEmpty)
        }

        Divider()

        Button("立即同步") {
            Task { await model.syncNow() }
        }
        .disabled(model.isSyncing || model.config.rootDir.isEmpty)

        if !model.config.rootDir.isEmpty {
            Button("在 Finder 中打开") {
                model.openFolderInFinder(relPath: model.currentWorkspaceDir)
            }
        }
    }

    @ViewBuilder
    private func versionHistoryDrawer(node: WorkspaceNode, palette: GNXPalette, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("版本历史：\(node.name)", systemImage: "clock.arrow.circlepath")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("关闭") {
                    model.versionTarget = nil
                    model.versionItems = []
                }
                .buttonStyle(
                    GNXQuickPillButtonStyle.secondary(
                        palette: palette,
                        reduceMotion: model.theme.reduceMotion,
                        compact: true
                    )
                )
            }

            if model.versionLoading {
                ProgressView()
                    .controlSize(.small)
            } else if model.versionItems.isEmpty {
                Text("暂无历史版本")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            } else {
                ForEach(model.versionItems) { ver in
                    MacFloatRow(radius: 7, reduceMotion: model.theme.reduceMotion) {
                        HStack(spacing: 10) {
                            Text("v\(ver.rev)")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundColor(accent)
                            Text(formatBytes(ver.size))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                            Text(ver.updatedAt)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(.secondary)
                            Spacer()
                            Button("下载此版本") {
                                Task { await model.downloadHistoricalVersion(node: node, version: ver) }
                            }
                            .buttonStyle(
                                GNXQuickPillButtonStyle.secondary(
                                    palette: palette,
                                    reduceMotion: model.theme.reduceMotion,
                                    compact: true
                                )
                            )
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color(gnxHex: palette.navActiveBgHex).opacity(0.45), in: RoundedRectangle(cornerRadius: 7))
                    }
                }
            }
        }
        .padding(10)
        .background(Color(gnxHex: palette.navActiveBgHex).opacity(0.4), in: RoundedRectangle(cornerRadius: 9))
    }

    @ViewBuilder
    private func bottomInfoBar(nodes: [WorkspaceNode], selectedNode: WorkspaceNode?, accent: Color) -> some View {
        HStack(spacing: 8) {
            if let item = selectedNode {
                Image(systemName: WorkspaceIconHelper.symbol(for: item.kind))
                    .font(.system(size: 12))
                    .foregroundColor(WorkspaceIconHelper.color(for: item.kind, accent: accent))
                Text(item.name)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                Text("· \(item.kind.displayName)")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                if item.isFolder {
                    Text("· \(item.childCount) 项（已同步 \(item.syncedCount) / 未同步 \(item.unsyncedCount)）")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                } else {
                    Text("· \(formatBytes(item.size)) · \(item.syncStatus.label)")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    if !item.updatedAt.isEmpty {
                        Text("· \(String(item.updatedAt.prefix(16)).replacingOccurrences(of: "T", with: " "))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                }
            } else {
                Text("当前位置：\(model.currentWorkspaceDir.isEmpty ? "根目录" : model.currentWorkspaceDir) · 共 \(nodes.count) 项")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                if let clip = model.copiedWorkspaceFile {
                    Text("· 已复制「\(clip.name)」")
                        .font(.system(size: 11))
                        .foregroundColor(accent)
                }
            }
            Spacer()
        }
    }

    private func currentNodes() -> [WorkspaceNode] {
        WorkspaceBrowser.buildNodes(
            currentDir: model.currentWorkspaceDir,
            inspection: model.inspection,
            localDirs: model.localDirectories,
            filter: filter,
            searchQuery: searchQuery,
            sortMode: sortMode
        )
    }

    private func currentDirEmptyMessage() -> String {
        if !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
            return "没有匹配「\(searchQuery)」的文件"
        }
        return filter == .all ? "当前文件夹为空，可右键新建文件夹或导入文件" : "当前筛选下暂无文件"
    }

    private func countForFilter(_ item: WorkspaceFilterMode) -> Int {
        switch item {
        case .all: return model.inspection.totalCount
        case .unsynced: return model.inspection.unsyncedRows.count + model.inspection.conflictRows.count
        case .synced: return model.inspection.syncedRows.count
        case .remoteOnly: return model.inspection.remoteOnlyRows.count
        }
    }

    private func syncSymbol(_ status: WorkspaceEntryStatus) -> String {
        switch status {
        case .folder: return "folder"
        case .synced: return "checkmark"
        case .pending: return "arrow.up"
        case .remoteOnly: return "icloud.and.arrow.down"
        case .conflict: return "exclamationmark"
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
                    .buttonStyle(
                        GNXQuickPillButtonStyle.primary(
                            accent: accent,
                            onAccent: Color(gnxHex: palette.onAccentHex),
                            reduceMotion: model.theme.reduceMotion
                        )
                    )
                }

                Toggle("启用文件夹自动同步", isOn: Binding(
                    get: { model.config.enabled },
                    set: { model.setFolderSyncEnabled($0) }
                ))
                .toggleStyle(
                    GNXSwitchToggleStyle(
                        accent: accent,
                        palette: palette,
                        reduceMotion: model.theme.reduceMotion
                    )
                )

                GNXSegmentedPicker(
                    "自动巡检周期",
                    selection: $intervalSec,
                    options: [
                        GNXSegmentedOption(15, "每 15 秒"),
                        GNXSegmentedOption(30, "每 30 秒"),
                        GNXSegmentedOption(60, "每 60 秒"),
                        GNXSegmentedOption(300, "每 5 分钟")
                    ],
                    palette: palette,
                    accent: accent,
                    reduceMotion: model.theme.reduceMotion
                )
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
                        .buttonStyle(
                            GNXQuickPillButtonStyle.secondary(
                                palette: palette,
                                reduceMotion: model.theme.reduceMotion,
                                compact: true
                            )
                        )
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
                    .buttonStyle(
                        GNXQuickPillButtonStyle.primary(
                            accent: accent,
                            onAccent: Color(gnxHex: palette.onAccentHex),
                            reduceMotion: model.theme.reduceMotion
                        )
                    )

                    Button("测试连通性") {
                        Task { await model.testServerConnection(url: draftURL, token: draftToken) }
                    }
                    .buttonStyle(
                        GNXQuickPillButtonStyle.secondary(
                            palette: palette,
                            reduceMotion: model.theme.reduceMotion
                        )
                    )

                    Button("复制局域网配置") {
                        model.copyLanPairingSummary()
                    }
                    .buttonStyle(
                        GNXQuickPillButtonStyle.secondary(
                            palette: palette,
                            reduceMotion: model.theme.reduceMotion
                        )
                    )

                    if !model.connectionStatus.isEmpty {
                        Text(model.connectionStatus)
                            .font(.system(size: 11))
                            .foregroundColor(model.connectionStatus.hasPrefix("✓") ? .green : .secondary)
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(model.backendRunning ? Color.green : Color.secondary.opacity(0.6))
                                .frame(width: 7, height: 7)
                            Text("server.js \(model.backendStatusSummary)")
                                .font(.system(size: 11.5, weight: .medium))
                        }

                        if !model.backendRunning {
                            Button("启动本机服务") {
                                Task { await model.startLocalBackend() }
                            }
                            .buttonStyle(
                                GNXQuickPillButtonStyle.primary(
                                    accent: accent,
                                    onAccent: Color(gnxHex: palette.onAccentHex),
                                    reduceMotion: model.theme.reduceMotion,
                                    compact: true
                                )
                            )
                        } else {
                            if model.canStopOrRestartBackend {
                                Button("重启服务") {
                                    Task { await model.restartLocalBackend() }
                                }
                                .buttonStyle(
                                    GNXQuickPillButtonStyle.secondary(
                                        palette: palette,
                                        reduceMotion: model.theme.reduceMotion,
                                        compact: true
                                    )
                                )

                                Button("停止服务") {
                                    model.stopLocalBackend()
                                }
                                .buttonStyle(
                                    GNXQuickPillButtonStyle.secondary(
                                        palette: palette,
                                        reduceMotion: model.theme.reduceMotion,
                                        compact: true
                                    )
                                )
                            }
                        }

                        Spacer()

                        if let lanFirst = model.networkRuntime?.lanUrls.first {
                            Text("局域网：\(lanFirst)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                    }

                    HStack(spacing: 14) {
                        Toggle("打开 GNX Sync 时自动启动本机服务", isOn: Binding(
                            get: { model.config.autoStartBackend },
                            set: { model.setAutoStartBackend($0) }
                        ))
                        Toggle("开机后台自启（LaunchAgent）", isOn: Binding(
                            get: { model.launchAgentInstalled },
                            set: { val in Task { await model.setLaunchAgentEnabled(val) } }
                        ))
                    }
                    .toggleStyle(
                        GNXSwitchToggleStyle(
                            accent: accent,
                            palette: palette,
                            reduceMotion: model.theme.reduceMotion
                        )
                    )
                }
            }

            GNXGlassCard(palette: palette, theme: model.theme) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("公网访问与内置 Lucky（有公网 IP 适用）")
                            .font(.system(size: 14, weight: .semibold))
                        Text(publicEnabled
                             ? "支持高位端口原生 HTTPS、DNS-01 证书与独立 DDNS 开关"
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
                    .toggleStyle(
                        GNXSwitchToggleStyle(
                            accent: accent,
                            palette: palette,
                            reduceMotion: model.theme.reduceMotion,
                            showsLabel: false
                        )
                    )
                }

                if publicEnabled {
                    Divider()

                    if model.config.serverToken == SyncFolderConfig.defaultServerToken {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.shield.fill")
                                .foregroundColor(accent)
                            Text("公网访问建议立即更换默认开发口令 `gnx-dev-token`")
                                .font(.system(size: 11))
                                .foregroundColor(.primary)
                            Spacer()
                            Button("生成 32 位强口令") {
                                Task { await model.generateStrongTokenAndApply() }
                            }
                            .buttonStyle(
                                GNXQuickPillButtonStyle.primary(
                                    accent: accent,
                                    onAccent: Color(gnxHex: palette.onAccentHex),
                                    reduceMotion: model.theme.reduceMotion,
                                    compact: true
                                )
                            )
                        }
                        .padding(8)
                        .background(Color(gnxHex: palette.navActiveBgHex), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(accent.opacity(0.35), lineWidth: 0.75)
                        )
                    } else {
                        HStack {
                            Text("强访问令牌已启用")
                                .font(.system(size: 11))
                                .foregroundColor(.green)
                            Spacer()
                            Button("轮换 32 位新口令") {
                                Task { await model.generateStrongTokenAndApply() }
                            }
                            .buttonStyle(
                                GNXQuickPillButtonStyle.secondary(
                                    palette: palette,
                                    reduceMotion: model.theme.reduceMotion,
                                    compact: true
                                )
                            )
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

                    GNXSegmentedPicker(
                        "HTTPS 证书方式",
                        selection: $tlsMode,
                        options: PublicTlsMode.allCases.map { GNXSegmentedOption($0, $0.displayName) },
                        palette: palette,
                        accent: accent,
                        reduceMotion: model.theme.reduceMotion
                    )

                    if tlsMode == .acmeDns01 {
                        GNXMenuPicker(
                            "DNS 服务商",
                            selection: $dnsProvider,
                            options: DnsProviderKind.allCases.map { GNXSegmentedOption($0, $0.displayName) },
                            palette: palette,
                            reduceMotion: model.theme.reduceMotion
                        )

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
                            .buttonStyle(
                                GNXQuickPillButtonStyle.secondary(
                                    palette: palette,
                                    reduceMotion: model.theme.reduceMotion
                                )
                            )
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
                            .buttonStyle(
                                GNXQuickPillButtonStyle.secondary(
                                    palette: palette,
                                    reduceMotion: model.theme.reduceMotion
                                )
                            )
                        }
                        HStack {
                            TextField("私钥路径 (.key)", text: $customKeyPath)
                                .textFieldStyle(.roundedBorder)
                            Button("选择私钥…") {
                                pickPemFile(title: "选择 HTTPS 私钥文件 (.key / .pem)") { customKeyPath = $0 }
                            }
                            .buttonStyle(
                                GNXQuickPillButtonStyle.secondary(
                                    palette: palette,
                                    reduceMotion: model.theme.reduceMotion
                                )
                            )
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
                            .toggleStyle(
                                GNXSwitchToggleStyle(
                                    accent: accent,
                                    palette: palette,
                                    reduceMotion: model.theme.reduceMotion,
                                    showsLabel: false
                                )
                            )
                    }

                    if ddnsEnabled {
                        HStack(spacing: 10) {
                            GNXMenuPicker(
                                "记录类型",
                                selection: $ddnsRecordType,
                                options: DdnsRecordType.allCases.map { GNXSegmentedOption($0, $0.displayName) },
                                palette: palette,
                                reduceMotion: model.theme.reduceMotion
                            )
                            TextField("间隔秒", text: $ddnsIntervalText)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 72)
                            Button("立即更新解析") {
                                Task {
                                    model.networkConfig = buildNetworkConfigDraft()
                                    await model.runDdnsNow()
                                }
                            }
                            .buttonStyle(
                                GNXQuickPillButtonStyle.secondary(
                                    palette: palette,
                                    reduceMotion: model.theme.reduceMotion
                                )
                            )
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
                        .buttonStyle(
                            GNXQuickPillButtonStyle.primary(
                                accent: accent,
                                onAccent: Color(gnxHex: palette.onAccentHex),
                                reduceMotion: model.theme.reduceMotion
                            )
                        )
                        .disabled(model.publicBusy)

                        Button("检测公网 HTTPS 连通性") {
                            Task { await model.probePublicEndpoint() }
                        }
                        .buttonStyle(
                            GNXQuickPillButtonStyle.secondary(
                                palette: palette,
                                reduceMotion: model.theme.reduceMotion
                            )
                        )
                        .disabled(model.publicBusy)

                        Button("外网地址填入客户端") {
                            Task {
                                await model.saveAndApplyNetworkConfig(buildNetworkConfigDraft(), applyClientURL: true)
                                draftURL = model.config.serverURL
                            }
                        }
                        .buttonStyle(
                            GNXQuickPillButtonStyle.secondary(
                                palette: palette,
                                reduceMotion: model.theme.reduceMotion
                            )
                        )
                        .disabled(model.publicBusy || publicDomain.trimmingCharacters(in: .whitespaces).isEmpty)

                        Button("复制公网配置") {
                            model.copyPublicPairingSummary()
                        }
                        .buttonStyle(
                            GNXQuickPillButtonStyle.secondary(
                                palette: palette,
                                reduceMotion: model.theme.reduceMotion
                            )
                        )
                        .disabled(publicDomain.trimmingCharacters(in: .whitespaces).isEmpty)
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
    @State private var showQuickNoteComposer = false
    @State private var quickNoteTitle = ""
    @State private var quickNoteContent = ""

    public var body: some View {
        let palette = model.resolvedPalette
        let accent = Color(gnxHex: palette.accentHex)

        VStack(alignment: .leading, spacing: 14) {
            GNXGlassCard(palette: palette, theme: model.theme) {
                HStack {
                    Label("同步剪贴板（Mac ↔ Fold S）", systemImage: "doc.on.clipboard")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Text(model.extensions.clipboard.enabled ? "已开启" : "已关闭")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Color(gnxHex: palette.navActiveBgHex), in: Capsule())
                        .foregroundColor(model.extensions.clipboard.enabled ? accent : .secondary)
                }
                Text("自动监听本机纯文本剪贴板并同步至服务端 `/clipboard`，内置 SHA-256 防回环去重并自动屏蔽密码管理器密文与文件拖拽。")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)

                VStack(alignment: .leading, spacing: 4) {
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
                .toggleStyle(
                    GNXSwitchToggleStyle(
                        accent: accent,
                        palette: palette,
                        reduceMotion: model.theme.reduceMotion
                    )
                )

                GNXSegmentedPicker(
                    "云端保留时长",
                    selection: Binding(
                        get: { model.extensions.clipboard.retentionMinutes },
                        set: { mins in model.updateExtensions { $0.clipboard.retentionMinutes = mins } }
                    ),
                    options: [
                        GNXSegmentedOption(15, "15 分钟"),
                        GNXSegmentedOption(60, "1 小时"),
                        GNXSegmentedOption(360, "6 小时"),
                        GNXSegmentedOption(1440, "24 小时")
                    ],
                    palette: palette,
                    accent: accent,
                    reduceMotion: model.theme.reduceMotion
                )
                .disabled(!model.extensions.clipboard.enabled)

                HStack(spacing: 8) {
                    Button("推送本机剪贴板") {
                        Task { await model.pushCurrentPasteboardNow() }
                    }
                    .buttonStyle(
                        GNXQuickPillButtonStyle.primary(
                            accent: accent,
                            onAccent: Color(gnxHex: palette.onAccentHex),
                            reduceMotion: model.theme.reduceMotion
                        )
                    )

                    Button("拉取云端") {
                        Task { await model.syncClipboardNow(pushCurrent: false) }
                    }
                    .buttonStyle(
                        GNXQuickPillButtonStyle.secondary(
                            palette: palette,
                            reduceMotion: model.theme.reduceMotion
                        )
                    )

                    if !model.clipboardHistory.isEmpty {
                        Button("清空云端") {
                            Task { await model.clearRemoteClipboard() }
                        }
                        .buttonStyle(
                            GNXQuickPillButtonStyle.secondary(
                                palette: palette,
                                reduceMotion: model.theme.reduceMotion,
                                tint: .red
                            )
                        )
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
                            MacFloatRow(radius: 8, reduceMotion: model.theme.reduceMotion) {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.text)
                                            .font(.system(size: 12))
                                            .lineLimit(2)
                                        Text("来自 \(entry.sourceDevice)（\(entry.sourcePlatform)）")
                                            .font(.system(size: 10))
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer(minLength: 6)
                                    Button("复制") {
                                        model.copyHistoryItemToPasteboard(entry)
                                    }
                                    .buttonStyle(
                                        GNXQuickPillButtonStyle.secondary(
                                            palette: palette,
                                            reduceMotion: model.theme.reduceMotion,
                                            compact: true
                                        )
                                    )
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(Color(gnxHex: palette.navActiveBgHex).opacity(0.55), in: rowShape)
                            }
                        }
                    }
                }
            }

            GNXGlassCard(palette: palette, theme: model.theme) {
                HStack {
                    Label("同步笔记（GNX ↔ Mac）", systemImage: "note.text")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Text(
                        !model.extensions.notes.enabled
                            ? "已关闭"
                            : (model.notesSSEConnected ? "实时已连 · \(model.notesList.count) 条" : "自动同步 · \(model.notesList.count) 条")
                    )
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color(gnxHex: palette.navActiveBgHex), in: Capsule())
                    .foregroundColor(model.extensions.notes.enabled ? accent : .secondary)
                }
                Text("双向同步 GNX 应用内笔记与 Mac 本地 `.md` 文件夹（支持 Obsidian/外部编辑）；可选同步系统 Apple 备忘录「GNX」文件夹。受鸿蒙沙箱限制不支持后台静默读写华为备忘录，Fold S 侧使用 GNX 笔记页。")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)

                VStack(alignment: .leading, spacing: 4) {
                    Toggle("启用多端笔记同步", isOn: Binding(
                        get: { model.extensions.notes.enabled },
                        set: { v in model.updateExtensions { $0.notes.enabled = v } }
                    ))

                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("同步 GNX 鸿蒙端与工作区笔记（NotesPage）", isOn: Binding(
                            get: { model.extensions.notes.syncHarmonyNotes },
                            set: { v in model.updateExtensions { $0.notes.syncHarmonyNotes = v; $0.notes.syncGnxNotes = v } }
                        ))
                        Toggle("同步 Mac 本地 Markdown 目录（.md）", isOn: Binding(
                            get: { model.extensions.notes.syncMacNotes },
                            set: { v in model.updateExtensions { $0.notes.syncMacNotes = v } }
                        ))
                        Toggle("同步系统备忘录（Apple Notes · GNX 文件夹）", isOn: Binding(
                            get: { model.extensions.notes.syncAppleNotes },
                            set: { v in model.updateExtensions { $0.notes.syncAppleNotes = v } }
                        ))
                    }
                    .padding(.leading, 12)
                    .disabled(!model.extensions.notes.enabled)
                }
                .toggleStyle(
                    GNXSwitchToggleStyle(
                        accent: accent,
                        palette: palette,
                        reduceMotion: model.theme.reduceMotion
                    )
                )

                if model.extensions.notes.syncMacNotes {
                    HStack(spacing: 8) {
                        Text("笔记目录：\(model.extensions.notes.effectiveNotesDirectoryPath())")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 6)
                        Button("选择目录") {
                            model.pickNotesDirectory()
                        }
                        .buttonStyle(
                            GNXQuickPillButtonStyle.secondary(
                                palette: palette,
                                reduceMotion: model.theme.reduceMotion,
                                compact: true
                            )
                        )
                        Button("在访达中打开") {
                            model.openNotesDirectoryInFinder()
                        }
                        .buttonStyle(
                            GNXQuickPillButtonStyle.secondary(
                                palette: palette,
                                reduceMotion: model.theme.reduceMotion,
                                compact: true
                            )
                        )
                    }
                }

                HStack(spacing: 8) {
                    Button(model.isNotesSyncing ? "同步中…" : "立即同步笔记") {
                        Task { await model.syncNotesNow() }
                    }
                    .disabled(!model.extensions.notes.enabled || model.isNotesSyncing)
                    .buttonStyle(
                        GNXQuickPillButtonStyle.primary(
                            accent: accent,
                            onAccent: Color(gnxHex: palette.onAccentHex),
                            reduceMotion: model.theme.reduceMotion
                        )
                    )

                    Button(showQuickNoteComposer ? "收起新建" : "新建笔记") {
                        showQuickNoteComposer.toggle()
                    }
                    .buttonStyle(
                        GNXQuickPillButtonStyle.secondary(
                            palette: palette,
                            reduceMotion: model.theme.reduceMotion
                        )
                    )

                    Spacer()
                }

                if showQuickNoteComposer {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("输入笔记标题...", text: $quickNoteTitle)
                            .textFieldStyle(.roundedBorder)
                        TextEditor(text: $quickNoteContent)
                            .font(.system(size: 12))
                            .frame(height: 86)
                            .padding(4)
                            .background(Color(gnxHex: palette.navActiveBgHex).opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
                        HStack {
                            Spacer()
                            Button("保存并同步") {
                                let t = quickNoteTitle
                                let c = quickNoteContent
                                quickNoteTitle = ""
                                quickNoteContent = ""
                                showQuickNoteComposer = false
                                Task { await model.createQuickNoteFromMac(title: t, content: c) }
                            }
                            .buttonStyle(
                                GNXQuickPillButtonStyle.primary(
                                    accent: accent,
                                    onAccent: Color(gnxHex: palette.onAccentHex),
                                    reduceMotion: model.theme.reduceMotion,
                                    compact: true
                                )
                            )
                        }
                    }
                    .padding(10)
                    .background(Color(gnxHex: palette.navActiveBgHex).opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
                }

                if !model.notesStatus.isEmpty {
                    Text(model.notesStatus)
                        .font(.system(size: 11))
                        .foregroundColor(model.notesIsError ? .red : .secondary)
                }

                if !model.notesList.isEmpty {
                    Divider()
                    Text("最近多端笔记（点击复制 Markdown）")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.secondary)

                    VStack(spacing: 6) {
                        ForEach(model.notesList.prefix(6)) { note in
                            let rowShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
                            MacFloatRow(radius: 8, reduceMotion: model.theme.reduceMotion) {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(note.title)
                                                .font(.system(size: 12, weight: .semibold))
                                                .lineLimit(1)
                                            if note.kind == "board" || note.kind == "sketch" {
                                                Text(note.kind == "board" ? "画板" : "手写")
                                                    .font(.system(size: 9.5, weight: .semibold))
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(Color(gnxHex: palette.navActiveBgHex), in: Capsule())
                                                    .foregroundColor(accent)
                                            }
                                        }
                                        Text(NotesFormatHelpers.boardSummaryLine(note: note))
                                            .font(.system(size: 11))
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 6)
                                    Button("复制") {
                                        model.copyNoteToPasteboard(note)
                                    }
                                    .buttonStyle(
                                        GNXQuickPillButtonStyle.secondary(
                                            palette: palette,
                                            reduceMotion: model.theme.reduceMotion,
                                            compact: true
                                        )
                                    )
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(Color(gnxHex: palette.navActiveBgHex).opacity(0.55), in: rowShape)
                            }
                        }
                    }
                }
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
                    .buttonStyle(
                        GNXQuickPillButtonStyle.primary(
                            accent: accent,
                            onAccent: Color(gnxHex: palette.onAccentHex),
                            reduceMotion: model.theme.reduceMotion
                        )
                    )

                    Button("重置令牌与上传会话") {
                        model.resetCredentialsAndSessions()
                    }
                    .buttonStyle(
                        GNXQuickPillButtonStyle.secondary(
                            palette: palette,
                            reduceMotion: model.theme.reduceMotion
                        )
                    )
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
                    .toggleStyle(
                        GNXSwitchToggleStyle(
                            accent: accent,
                            palette: palette,
                            reduceMotion: model.theme.reduceMotion
                        )
                    )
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

                GNXSegmentedPicker(
                    "玻璃光学质感",
                    selection: Binding(
                        get: { model.theme.glassStyle },
                        set: { model.setGlassStyle($0) }
                    ),
                    options: GlassStyle.allCases.map {
                        GNXSegmentedOption($0, "\($0.displayName) · \($0.subtitle)")
                    },
                    palette: palette,
                    accent: accent,
                    reduceMotion: model.theme.reduceMotion
                )

                GNXHoverRow(palette: palette) {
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
                }

                GNXHoverRow(palette: palette) {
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
                }

                Toggle("减弱动态效果（关闭按压微缩）", isOn: Binding(
                    get: { model.theme.reduceMotion },
                    set: { model.setReduceMotion($0) }
                ))
                .toggleStyle(
                    GNXSwitchToggleStyle(
                        accent: accent,
                        palette: palette,
                        reduceMotion: model.theme.reduceMotion
                    )
                )

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("背景壁纸与自定义图片")
                            .font(.system(size: 13, weight: .semibold))
                        Text(model.theme.wallpaperUri.isEmpty
                             ? "当前：跟随主题渐变"
                             : (GNXTheme.wallpaperPreset(id: model.theme.wallpaperUri)?.name ?? "当前：自定义本地壁纸"))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button("选择本地图片…") {
                        model.pickCustomWallpaper()
                    }
                    .buttonStyle(
                        GNXQuickPillButtonStyle.secondary(
                            palette: palette,
                            reduceMotion: model.theme.reduceMotion,
                            compact: true
                        )
                    )

                    if !model.theme.wallpaperUri.isEmpty {
                        Button("恢复主题底色") {
                            model.selectWallpaper("")
                        }
                        .buttonStyle(
                            GNXQuickPillButtonStyle.secondary(
                                palette: palette,
                                reduceMotion: model.theme.reduceMotion,
                                compact: true
                            )
                        )
                    }
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                    let defaultSelected = model.theme.wallpaperUri.isEmpty
                    wallpaperOptionCard(
                        title: "主题原生渐变",
                        subtitle: palette.name,
                        selected: defaultSelected,
                        isDark: palette.isDark,
                        topHex: palette.bgTopHex,
                        bottomHex: palette.bgBottomHex,
                        accent: accent,
                        reduceMotion: model.theme.reduceMotion
                    ) {
                        model.selectWallpaper("")
                    }

                    ForEach(GNXTheme.wallpaperPresets) { preset in
                        wallpaperOptionCard(
                            title: preset.name,
                            subtitle: preset.subtitle,
                            selected: model.theme.wallpaperUri == preset.id,
                            isDark: preset.isDark,
                            topHex: preset.bgTopHex,
                            bottomHex: preset.bgBottomHex,
                            accent: accent,
                            reduceMotion: model.theme.reduceMotion
                        ) {
                            model.selectWallpaper(preset.id, isDark: preset.isDark)
                        }
                    }
                }

                if !model.theme.wallpaperUri.isEmpty {
                    GNXHoverRow(palette: palette) {
                        HStack {
                            Text("壁纸模糊：\(model.theme.wallpaperBlur)")
                                .font(.system(size: 12))
                                .frame(width: 100, alignment: .leading)
                            Slider(
                                value: Binding(
                                    get: { Double(model.theme.wallpaperBlur) },
                                    set: { model.setWallpaperBlur(Int($0)) }
                                ),
                                in: 0...28,
                                step: 1
                            )
                            .tint(accent)
                        }
                    }

                    GNXHoverRow(palette: palette) {
                        HStack {
                            Text("背景压暗：\(model.theme.wallpaperScrim)%")
                                .font(.system(size: 12))
                                .frame(width: 100, alignment: .leading)
                            Slider(
                                value: Binding(
                                    get: { Double(model.theme.wallpaperScrim) },
                                    set: { model.setWallpaperScrim(Int($0)) }
                                ),
                                in: 0...80,
                                step: 1
                            )
                            .tint(accent)
                        }
                    }
                }
            }
        }
        .onAppear {
            draftAccount = model.config.accountName
            draftDevice = model.config.deviceLabel
        }
    }

    @ViewBuilder
    private func wallpaperOptionCard(
        title: String,
        subtitle: String,
        selected: Bool,
        isDark: Bool,
        topHex: String,
        bottomHex: String,
        accent: Color,
        reduceMotion: Bool,
        onTap: @escaping () -> Void
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(isDark ? .white : .black)
                Text(subtitle)
                    .font(.system(size: 9))
                    .foregroundColor(isDark ? .white.opacity(0.68) : .black.opacity(0.6))
                    .lineLimit(1)
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(
                    colors: [Color(gnxHex: topHex), Color(gnxHex: bottomHex)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: shape
            )
            .overlay(
                shape.stroke(selected ? accent : Color.gray.opacity(0.28), lineWidth: selected ? 2 : 0.8)
            )
            .contentShape(shape)
        }
        .buttonStyle(
            GNXCardButtonStyle(radius: 9, reduceMotion: reduceMotion, hoverTint: .clear)
        )
    }
}
