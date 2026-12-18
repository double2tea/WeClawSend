import AppKit
import QuickLook
import SwiftUI

struct WeChatInboxView: View {
    @ObservedObject var model: AppModel
    @State private var query = ""
    @State private var filter: Filter = .all
    @State private var category: InboxDisplayCategory?
    @FocusState private var searchFocused: Bool
    @State private var missingCopies: Set<String> = []
    @State private var previewURL: URL?
    @State private var checkGeneration = 0

    private enum Filter: String, CaseIterable {
        case all = "全部", saved = "已保存", pending = "等待下载", failed = "需处理"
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
        Filters(query: query.trimmingCharacters(in: .whitespacesAndNewlines), filter: filter, category: category)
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
            controlCard
                .padding(.horizontal, Brand.pageInset)
                .padding(.top, 10)
                .padding(.bottom, 11)
            if !model.inboxItems.isEmpty {
                searchControls(matchingCount: matching.count, counts: groups.mapValues(\.count))
                    .padding(.horizontal, Brand.pageInset)
                    .padding(.bottom, 8)
            }
            contentList(items)
                .id(filters)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider().opacity(0.4)
            footer(visibleCount: items.count)
        }
        .quickLookPreview($previewURL)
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
        }
    }

    private var controlCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "tray")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.primary.opacity(0.05)))
                VStack(alignment: .leading, spacing: 1) {
                    Text("在本机收件")
                        .font(.system(size: 11.5, weight: .medium))
                    Text(model.inboxConnectionNotice ?? (model.inboxEnabled ? "附件直接保存在这台 Mac" : "暂停接收新附件，已保存附件仍保留"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: Binding(
                    get: { model.inboxEnabled },
                    set: { model.setInboxEnabled($0) }
                ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(Brand.controlAccent)
                    .accessibilityLabel("在本机收件")
            }

            if !model.weChatStatus.isOnline {
                Divider().opacity(0.35)
                HStack(spacing: 8) {
                    Text("需先扫码登录微信后才能收件")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 6)
                    Button("扫码登录") {
                        model.showsInbox = false
                        model.showsServices = true
                        model.beginWeChatLogin()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.controlAccent)
                    .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 3)
    }

    private func searchControls(matchingCount: Int, counts: [Filter: Int]) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    TextField("搜索文件名", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .accessibilityLabel("搜索文件名")
                        .focused($searchFocused)
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清空搜索")
                    }
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(Brand.surface, in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(searchFocused ? Brand.controlAccent : Brand.hairline,
                                      lineWidth: searchFocused ? 1.25 : 0.7)
                        .allowsHitTesting(false)
                }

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
            }
            Picker("按状态筛选", selection: $filter) {
                ForEach(Filter.allCases, id: \.self) { option in
                    let count = option == .all ? matchingCount : counts[option, default: 0]
                    Text("\(option.rawValue) \(count)").tag(option)
                }
            }
            .labelsHidden()
            .accessibilityLabel("按状态筛选")
            .pickerStyle(.segmented)
            .controlSize(.small)
        }
    }

    @ViewBuilder
    private func contentList(_ items: [WeChatInboxItem]) -> some View {
        if model.inboxItems.isEmpty {
            if !model.weChatStatus.isOnline {
                emptyState("还未连接微信", subtitle: "扫码登录后，发给 ClawBot 的附件会显示在这里。")
            } else if !model.inboxEnabled {
                emptyState("收件已暂停", subtitle: "打开「在本机收件」后开始接收新附件。")
            } else {
                emptyState("还没有收到附件", subtitle: "发给 ClawBot 的文件会保存在这台 Mac。")
            }
        } else if items.isEmpty {
            VStack(spacing: 10) {
                emptyState("没有符合条件的附件", subtitle: "可以调整关键词、类型或状态。", icon: "magnifyingglass")
                    .frame(maxHeight: 100)
                Button {
                    query = ""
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
                HStack(spacing: 2) {
                    Button {
                        previewURL = model.inboxFileForAction(item)
                        if previewURL == nil { checkGeneration += 1 }
                    } label: {
                        Image(systemName: "eye")
                    }
                    .buttonStyle(PanelActionStyle(role: .quiet, iconOnly: true))
                    .help("快速查看附件")
                    .accessibilityLabel("快速查看附件")

                    Button {
                        model.revealInboxItem(item)
                        checkGeneration += 1
                    } label: {
                        Label("定位", systemImage: "folder")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(PanelActionStyle(role: .quiet, iconOnly: true))
                    .help("在 Finder 中显示附件")
                    .accessibilityLabel("在 Finder 中显示")

                    if model.shelfEnabled {
                        Button {
                            model.addInboxItemToBasket(item)
                            checkGeneration += 1
                        } label: {
                            Label("入篮", systemImage: "tray.and.arrow.down")
                        }
                        .buttonStyle(PanelActionStyle(role: .tonal))
                        .help("放入最近的文件篮，不发送")
                        .accessibilityLabel("放入文件篮")
                    }
                }
            } else if item.failure != nil, item.reference != nil {
                Button {
                    model.retryInboxItem(item)
                } label: {
                    Label("重试", systemImage: "arrow.clockwise")
                }
                .buttonStyle(PanelActionStyle(role: .warning))
                .disabled(!model.inboxEnabled || !model.weChatStatus.isOnline)
            } else if model.inboxDownloadingID == item.id {
                ProgressView()
                    .controlSize(.mini)
                    .accessibilityLabel("正在下载")
            }
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) {
            Divider().padding(.leading, 38).allowsHitTesting(false)
        }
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
            Text("附件只保存在本机")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, Brand.pageInset)
        .frame(height: 38)
    }

    private var statusChipKind: StatusChip.Kind {
        if !model.weChatStatus.isOnline { return .offline }
        if model.inboxEnabled, model.inboxConnectionNotice == nil { return .ready }
        return .checking
    }

    private var statusChipText: String {
        if !model.weChatStatus.isOnline { return "未登录" }
        if !model.inboxEnabled { return "已暂停" }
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
            parts.append("下载中")
        } else if let attempt = item.retryCount, item.retryAfter != nil {
            parts.append("等待自动重试（\(attempt)/3）")
        } else {
            parts.append("排队中")
        }
        return parts.joined(separator: " · ")
    }
}
