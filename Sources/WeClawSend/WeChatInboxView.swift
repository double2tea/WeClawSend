import AppKit
import QuickLook
import SwiftUI

struct WeChatInboxView: View {
    @ObservedObject var model: AppModel
    @State private var query = ""
    @State private var appliedQuery = ""
    @State private var filter: Filter = .all
    @State private var category: InboxDisplayCategory?
    @FocusState private var searchFocused: Bool
    @State private var missingCopies: Set<String> = []
    @State private var previewURL: URL?
    @State private var trashCandidate: WeChatInboxItem?
    @State private var showsTrashConfirmation = false
    @State private var checkGeneration = 0

    private enum Filter: String, CaseIterable {
        case all = "全部状态", saved = "已保存", pending = "等待下载", failed = "需处理"
    }

    private struct Filters: Hashable {
        let query: String
        let filter: Filter
        let category: InboxDisplayCategory?
    }

    private struct CopyCheck: Equatable {
        let savedIDs: [String]
        let generation: Int
    }

    private var scope: Filters {
        Filters(query: appliedQuery, filter: filter, category: category)
    }

    var body: some View {
        let filters = scope
        let matching = model.inboxItems.filter { item in
            (filters.category.map { $0 == InboxDisplayCategory(item) } ?? true)
                && (filters.query.isEmpty || item.name.localizedStandardContains(filters.query))
        }
        let groups = Dictionary(grouping: matching) { item in
            if missingCopies.contains(item.id) || item.failure != nil { return Filter.failed }
            return item.saved ? .saved : .pending
        }
        let items = filter == .all ? matching : groups[filter, default: []]
        return VStack(spacing: 0) {
            header
            Divider()
            if let notice = model.inboxStorageNotice {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle")
                        .accessibilityHidden(true)
                    Text(notice).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("设置", action: openSettings)
                        .buttonStyle(.link)
                }
                .font(.system(size: 11))
                .foregroundStyle(Brand.warning)
                .padding(.horizontal, Brand.pageInset)
                .padding(.top, 10)
            }
            if !model.inboxItems.isEmpty {
                searchControls(matchingCount: matching.count, counts: groups.mapValues(\.count))
                    .padding(.horizontal, Brand.pageInset)
                    .padding(.top, 14)
                    .padding(.bottom, 10)
                Divider().opacity(0.55)
            }
            contentList(items)
                .id(filters)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider().opacity(0.4)
            footer(visibleCount: items.count)
        }
        .quickLookPreview($previewURL)
        .alert("移到废纸篓？", isPresented: $showsTrashConfirmation, presenting: trashCandidate) { item in
            Button("取消", role: .cancel) { trashCandidate = nil }
            Button("移到废纸篓", role: .destructive) {
                trashCandidate = nil
                previewURL = nil
                model.trashInboxItem(item)
            }
        } message: { item in
            Text("只移走「\(item.name)」的本机副本，不影响微信里的原消息。")
        }
        .task(id: query) { [query] in
            let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if !normalized.isEmpty {
                do { try await Task.sleep(for: .milliseconds(120)) }
                catch { return }
            }
            guard !Task.isCancelled else { return }
            appliedQuery = normalized
        }
        .task(id: CopyCheck(savedIDs: model.inboxItems.filter(\.saved).map(\.id), generation: checkGeneration)) {
            await checkLocalCopies()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            checkGeneration += 1
        }
    }

    private func checkLocalCopies() async {
        let ids = await model.missingInboxCopies(in: model.inboxItems)
        if !Task.isCancelled { missingCopies = ids }
    }

    private var header: some View {
        PanelPageHeader(title: "微信收件箱", back: { model.showsInbox = false }) {
            StatusChip(kind: statusChipKind, text: statusChipText)
            Button(action: model.openInboxFolder) {
                Label("打开保存目录", systemImage: "folder")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(PanelActionStyle(role: .quiet, iconOnly: true))
            .help("打开保存目录")
            .accessibilityLabel("打开保存目录")
            PanelMoreMenu(model: model)
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("搜索文件名", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .accessibilityLabel("搜索文件名")
                .focused($searchFocused)
            if !query.isEmpty {
                Button {
                    query = ""
                    appliedQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索")
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(height: 34)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(searchFocused ? Brand.controlAccent : Brand.hairline,
                              lineWidth: searchFocused ? 1.25 : 0.7)
                .allowsHitTesting(false)
        }
    }

    private func searchControls(matchingCount: Int, counts: [Filter: Int]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            searchField
            HStack(spacing: 8) {
                Picker("按类型筛选", selection: $category) {
                    Text("全部类型").tag(Optional<InboxDisplayCategory>.none)
                    ForEach(InboxDisplayCategory.allCases, id: \.self) { type in
                        Label(type.rawValue, systemImage: type.symbol).tag(Optional(type))
                    }
                }
                .labelsHidden()
                .accessibilityLabel("按类型筛选")
                .pickerStyle(.menu)
                .controlSize(.small)
                .fixedSize()

                Picker("按状态筛选", selection: $filter) {
                    ForEach(Filter.allCases, id: \.self) { option in
                        let count = option == .all ? matchingCount : counts[option, default: 0]
                        Text(option == .all ? option.rawValue : "\(option.rawValue)（\(count)）")
                            .tag(option)
                    }
                }
                .labelsHidden()
                .accessibilityLabel("按状态筛选")
                .pickerStyle(.menu)
                .controlSize(.small)
                .fixedSize()

                Spacer(minLength: 4)
                if filter == .all, let count = counts[.failed], count > 0 {
                    Button("需处理 \(count)") { filter = .failed }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Brand.danger)
                        .help("只显示需要处理的附件")
                        .accessibilityLabel("查看 \(count) 个需要处理的附件")
                }
            }
        }
    }

    private func openSettings() {
        model.openSettings(.inbox)
    }

    private func emptyWithSettings(_ title: String, subtitle: String) -> some View {
        VStack(spacing: 12) {
            emptyState(title, subtitle: subtitle)
                .fixedSize(horizontal: false, vertical: true)
            Button("前往设置") {
                model.openSettings(model.weChatStatus.isOnline ? .inbox : .connection)
            }
                .buttonStyle(PanelActionStyle(role: .tonal))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func contentList(_ items: [WeChatInboxItem]) -> some View {
        if model.inboxItems.isEmpty {
            if !model.hasLoadedInbox {
                InlineActivity(label: "正在读取收件箱", showsLabel: true)
            } else if !model.weChatStatus.isOnline {
                emptyWithSettings("还未连接微信", subtitle: "在设置里扫码登录后，这里会显示发给 ClawBot 的附件。")
            } else if !model.inboxEnabled {
                emptyWithSettings("收件已暂停", subtitle: "可在「设置 → 收件箱」恢复接收新附件。")
            } else {
                emptyState("还没有收到附件", subtitle: "发给 ClawBot 的文件会保存在这台 Mac。")
            }
        } else if items.isEmpty {
            VStack(spacing: 10) {
                emptyState("没有符合条件的附件", subtitle: "可以调整关键词、类型或状态。", icon: "magnifyingglass")
                    .frame(maxHeight: 100)
                Button {
                    query = ""
                    appliedQuery = ""
                    category = nil
                    filter = .all
                } label: {
                    Label("清除筛选", systemImage: "line.3.horizontal.decrease")
                }
                .buttonStyle(PanelActionStyle(role: .tonal))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(WeChatInboxDay.groups(items)) { day in
                        Section {
                            ForEach(day.items) { item in
                                inboxRow(item)
                            }
                        } header: {
                            Text(day.title())
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .accessibilityAddTraits(.isHeader)
                                .padding(.horizontal, 2)
                                .padding(.top, 10)
                                .padding(.bottom, 5)
                        }
                    }
                }
                .padding(.horizontal, Brand.pageInset)
                .padding(.vertical, 4)
            }
            .background(CompactScrollViewConfigurator())
        }
    }

    private func emptyState(_ title: String, subtitle: String, icon: String = "tray") -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 22))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
            Text(subtitle)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func inboxRow(_ item: WeChatInboxItem) -> some View {
        let missing = missingCopies.contains(item.id)
        return HStack(spacing: 10) {
            Image(systemName: InboxDisplayCategory(item).symbol)
                .accessibilityHidden(true)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(item.failure != nil || missing ? Brand.danger : .secondary)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(item.name)

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.date, style: .time)
                        .monospacedDigit()
                        .fixedSize()
                        .foregroundStyle(.secondary)
                        .help(item.date.formatted(date: .long, time: .standard))
                        .accessibilityLabel("收件时间：\(item.date.formatted(date: .long, time: .shortened))")
                    Text(itemSubtitle(item, missing: missing))
                        .foregroundStyle(item.failure != nil || missing ? Brand.danger : .secondary)
                        .lineLimit(2)
                }
                .font(.system(size: 11))
            }

            Spacer(minLength: 6)

            if item.saved, !missing {
                savedActions(item)
            } else if item.failure != nil, item.reference != nil {
                Button {
                    model.retryInboxItem(item)
                } label: {
                    Label("重试", systemImage: "arrow.clockwise")
                }
                .buttonStyle(PanelActionStyle(role: .warning))
                .disabled(!model.inboxEnabled || !model.weChatStatus.isOnline)
            } else if model.inboxDownloadingID == item.id {
                Group {
                    if let fraction = model.inboxDownloadFraction {
                        ProgressView(value: fraction)
                            .progressViewStyle(.linear)
                            .accessibilityLabel("附件下载进度")
                    } else {
                        InlineActivity(label: "正在下载附件")
                    }
                }
                .frame(width: 64, alignment: .trailing)
            }
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) {
            Divider().padding(.leading, 38).allowsHitTesting(false)
        }
    }

    private func savedActions(_ item: WeChatInboxItem) -> some View {
        HStack(spacing: 6) {
            Button {
                previewURL = model.inboxFileForAction(item)
                if previewURL == nil { checkGeneration += 1 }
            } label: {
                Image(systemName: "eye")
            }
            .buttonStyle(PanelActionStyle(role: .quiet, iconOnly: true))
            .help("快速查看")
            .accessibilityLabel("快速查看附件")

            if model.shelfEnabled {
                Button {
                    model.addInboxItemToBasket(item)
                    checkGeneration += 1
                } label: {
                    Image(systemName: "tray.and.arrow.down")
                }
                .buttonStyle(PanelActionStyle(role: .tonal, iconOnly: true))
                .help("放进文件篮，不发送")
                .accessibilityLabel("放进文件篮")
            }

            Menu {
                Button {
                    model.revealInboxItem(item)
                    checkGeneration += 1
                } label: {
                    Label("在 Finder 中显示", systemImage: "folder")
                }
                Divider()
                Button(role: .destructive) {
                    trashCandidate = item
                    showsTrashConfirmation = true
                } label: {
                    Label("移到废纸篓…", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 29, height: 29)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("更多操作")
            .accessibilityLabel("附件更多操作")
        }
        .fixedSize()
    }

    private func footer(visibleCount: Int) -> some View {
        let savedCount = model.inboxItems.count { $0.saved && !missingCopies.contains($0.id) }
        let isFiltering = filter != .all || category != nil || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let summary = if model.inboxItems.isEmpty {
            "保存在本机"
        } else if isFiltering {
            "显示 \(visibleCount) / \(model.inboxItems.count) 项"
        } else {
            "已保存 \(savedCount) / \(model.inboxItems.count) 项"
        }
        return HStack {
            Text(summary)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            if let storage = model.inboxStorageStatus {
                Text("附件占用 \(formatBytes(storage.attachmentBytes))")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .help(storage.freeBytes.map { "目标磁盘剩余 \(formatBytes($0))" } ?? "保存目录不可用")
            }
        }
        .padding(.horizontal, Brand.pageInset)
        .frame(height: 38)
    }

    private var statusChipKind: StatusChip.Kind {
        if !model.hasLoadedInbox { return .checking }
        if !model.weChatStatus.isOnline { return .offline }
        if model.inboxEnabled, model.inboxConnectionNotice == nil, model.inboxStoragePause == nil { return .ready }
        return .checking
    }

    private var statusChipText: String {
        if !model.hasLoadedInbox { return "本机收件箱" }
        if !model.weChatStatus.isOnline { return "未登录" }
        if !model.inboxEnabled { return "已暂停" }
        if model.inboxStoragePause != nil { return "存储暂停" }
        if model.inboxDownloadingID != nil { return "下载中" }
        return model.inboxConnectionNotice == nil ? "接收已开启" : "等待连接"
    }

    private func itemSubtitle(_ item: WeChatInboxItem, missing: Bool) -> String {
        if missing { return "本机副本不存在，请重新发送附件" }
        if let failure = item.failure { return failure }
        var parts = [InboxDisplayCategory(item).rawValue]
        if let expectedSize = item.expectedSize, expectedSize > 0 {
            parts.append(formatBytes(Int64(expectedSize)))
        }
        if item.saved {
            parts.append("已保存")
        } else if !model.inboxEnabled {
            parts.append("已暂停")
        } else if model.inboxDownloadingID == item.id {
            if let fraction = model.inboxDownloadFraction {
                parts.append("下载中 \(Int(fraction * 100))%")
            } else {
                parts.append("下载中")
            }
        } else if let attempt = item.retryCount, item.retryAfter != nil {
            parts.append("等待自动重试（\(attempt)/3）")
        } else {
            parts.append("排队中")
        }
        return parts.joined(separator: " · ")
    }
}
