import SwiftUI

struct WeChatInboxView: View {
    @ObservedObject var model: AppModel
    @State private var query = ""
    @State private var filter: Filter = .all
    @State private var category: InboxDisplayCategory?
    @FocusState private var searchFocused: Bool

    private enum Filter: String, CaseIterable {
        case all = "全部", saved = "已保存", pending = "待处理", failed = "失败"

        func includes(_ item: WeChatInboxItem) -> Bool {
            switch self {
            case .all: true
            case .saved: item.saved
            case .pending: !item.saved && item.failure == nil
            case .failed: item.failure != nil
            }
        }
    }

    private var visibleItems: [WeChatInboxItem] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.inboxItems.filter { item in
            filter.includes(item)
                && (category.map { $0 == InboxDisplayCategory(item) } ?? true)
                && (term.isEmpty || item.name.localizedStandardContains(term))
        }
    }

    var body: some View {
        let items = visibleItems
        return VStack(spacing: 0) {
            header
            Divider().opacity(0.4)
            controlCard
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 8)
            if !model.inboxItems.isEmpty {
                searchControls
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
            }
            contentList(items)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider().opacity(0.4)
            footer(visibleCount: items.count)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button {
                model.showsInbox = false
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(InboxActionStyle(role: .quiet, iconOnly: true))
            .help("返回发送")
            .accessibilityLabel("返回")

            VStack(alignment: .leading, spacing: 1) {
                Text("微信收件箱")
                    .font(.system(size: 13, weight: .semibold))
                Text(Brand.name)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            StatusChip(kind: statusChipKind, text: statusChipText)
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
    }

    private var controlCard: some View {
        SectionCard {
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
                        Text(model.inboxConnectionNotice ?? "接收发给 ClawBot 的文件、图片、视频和语音")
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
        }
    }

    private var searchControls: some View {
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
                    Text(option.rawValue).tag(option)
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
                .buttonStyle(InboxActionStyle(role: .tonal))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 6) {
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
                                .padding(.top, 5)
                        }
                    }
                }
                .padding(.horizontal, 14)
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
        HStack(spacing: 10) {
            Image(systemName: InboxDisplayCategory(item).symbol)
                .accessibilityHidden(true)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(item.failure != nil ? Brand.danger : .secondary)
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
                    Text(itemSubtitle(item))
                        .foregroundStyle(item.failure != nil ? Brand.danger : .secondary)
                        .lineLimit(2)
                }
                .font(.system(size: 11))
            }

            Spacer(minLength: 6)

            if item.saved {
                HStack(spacing: 3) {
                    Button {
                        model.revealInboxItem(item)
                    } label: {
                        Label("定位", systemImage: "folder")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(InboxActionStyle(role: .quiet, iconOnly: true))
                    .help("在 Finder 中显示附件")
                    .accessibilityLabel("在 Finder 中显示")

                    if model.shelfEnabled {
                        Button {
                            model.addInboxItemToBasket(item)
                        } label: {
                            Label("入篮", systemImage: "tray.and.arrow.down")
                        }
                        .buttonStyle(InboxActionStyle(role: .tonal))
                        .help("放入文件篮，不发送")
                        .accessibilityLabel("放入文件篮")
                    }
                }
            } else if item.failure != nil, item.reference != nil {
                Button {
                    model.retryInboxItem(item)
                } label: {
                    Label("重试", systemImage: "arrow.clockwise")
                }
                .buttonStyle(InboxActionStyle(role: .warning))
                .disabled(!model.inboxEnabled)
            } else if model.inboxDownloadingID == item.id {
                ProgressView()
                    .controlSize(.mini)
                    .accessibilityLabel("正在下载")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: Brand.radiusControl, style: .continuous)
                .fill(Brand.surface)
        )
        .overlay {
            RoundedRectangle(cornerRadius: Brand.radiusControl, style: .continuous)
                .stroke(Brand.hairline, lineWidth: 0.8)
        }
    }

    private func footer(visibleCount: Int) -> some View {
        let savedCount = model.inboxItems.filter(\.saved).count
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
            Text("不自动转发或打开")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
    }

    private var statusChipKind: StatusChip.Kind {
        if !model.weChatStatus.isOnline { return .offline }
        if model.inboxEnabled { return .ready }
        return .checking
    }

    private var statusChipText: String {
        if !model.weChatStatus.isOnline { return "未登录" }
        return model.inboxEnabled ? "收件中" : "已暂停"
    }

    private func itemSubtitle(_ item: WeChatInboxItem) -> String {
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


// Matches the toolbar's opaque chrome while preserving native Button keyboard and AX behavior.
private struct InboxActionStyle: ButtonStyle {
    enum Role { case quiet, tonal, warning }

    let role: Role
    var iconOnly = false

    func makeBody(configuration: Configuration) -> some View {
        Chrome(configuration: configuration, role: role, iconOnly: iconOnly)
    }

    private struct Chrome: View {
        let configuration: Configuration
        let role: Role
        let iconOnly: Bool
        @Environment(\.isEnabled) private var enabled
        @State private var hovered = false

        private var tone: Color {
            switch role {
            case .quiet: .primary
            case .tonal: Brand.controlAccent
            case .warning: Brand.warning
            }
        }

        private var fillOpacity: Double {
            if !enabled { return 0.065 }
            if configuration.isPressed { return 0.24 }
            if hovered { return 0.17 }
            return role == .quiet ? 0.04 : 0.12
        }

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 8)
            configuration.label
                .font(.system(size: 11, weight: .semibold))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(role == .warning ? Brand.warning : Color.primary)
                .padding(.horizontal, iconOnly ? 0 : 8)
                .frame(minWidth: 28, minHeight: 28)
                .background(tone.opacity(fillOpacity), in: shape)
                .overlay {
                    shape.strokeBorder(
                        role == .quiet ? Brand.hairline : tone.opacity(hovered ? 0.50 : 0.30),
                        lineWidth: 0.8
                    )
                    .allowsHitTesting(false)
                }
                .contentShape(shape)
                .opacity(enabled ? 1 : 0.48)
                .onHover { hovered = $0 }
        }
    }
}
