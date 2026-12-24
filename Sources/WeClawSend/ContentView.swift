import SwiftUI

struct FileBasketCommands {
    let create: () -> Void
    let toggleRecent: () -> Void
    let show: (UUID) -> Void
    let showAll: () -> Void
    let closeAll: () -> Void
    let delete: (UUID) -> Void
    let deleteAll: () -> Void
}

private enum FileBasketDeletionRequest: Equatable {
    case basket(UUID)
    case all
}

struct ContentView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var model: AppModel
    @ObservedObject private var fileBaskets: FileBasketStore
    let chooseFiles: () -> Void
    let chooseFilesForTiming: () -> Void
    let fileBasketCommands: FileBasketCommands
    @State private var isDropHovered = false
    @State private var isDataSafetyHovered = false
    @State private var pendingBasketDeletion: FileBasketDeletionRequest?
    @State private var pendingTransferDeletionIDs: Set<UUID> = []
    @State private var pendingUncertainDismissalID: UUID?
    @State private var isSelectingTransfers = false
    @State private var selectedTransferIDs: Set<UUID> = []
    private typealias TransferHistoryFilter = TransferQueuePresentation.Filter
    @State private var transferFilter: TransferHistoryFilter = .active
    @State private var hoveredTransferFilter: TransferHistoryFilter?

    init(
        model: AppModel,
        chooseFiles: @escaping () -> Void,
        chooseFilesForTiming: @escaping () -> Void,
        fileBasketCommands: FileBasketCommands
    ) {
        self.model = model
        _fileBaskets = ObservedObject(wrappedValue: model.fileBaskets)
        self.chooseFiles = chooseFiles
        self.chooseFilesForTiming = chooseFilesForTiming
        self.fileBasketCommands = fileBasketCommands
    }

    private enum Destination { case send, inbox, settings }

    private var destination: Destination {
        model.showsInbox ? .inbox : model.showsServices ? .settings : .send
    }

    var body: some View {
        ZStack {
            switch destination {
            case .inbox:
                WeChatInboxView(model: model).transition(.opacity)
            case .settings:
                ServicesView(model: model).transition(.opacity)
            case .send:
                sendView
                    .overlay {
                        if let selection = model.pendingSendSelection {
                            timingOverlay(selection)
                        }
                    }
                    .animation(reduceMotion ? nil : Brand.Motion.page, value: model.pendingSendSelection)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : Brand.Motion.page, value: destination)
        .onChange(of: destination) { _, _ in resetTransferSelection() }
        .frame(width: Brand.panelWidth, height: Brand.panelHeight)
        .background(Brand.popoverSurface)
        .overlay(alignment: .top) {
            if let notice = model.transientNotice {
                Label(notice, systemImage: "bell.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .matteChrome(in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Brand.hairline, lineWidth: 1)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            } else if let update = model.appUpdateNotice {
                AppUpdateNoticeCard(
                    notice: update,
                    dismiss: model.dismissAppUpdateNotice,
                    showDetails: model.showAppUpdateDetails
                )
                .padding(.horizontal, 18)
                .padding(.top, 62)
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : Brand.Motion.hover, value: model.transientNotice)
        .animation(reduceMotion ? nil : Brand.Motion.hover, value: model.appUpdateNotice)
        .alert(
            Brand.name,
            isPresented: Binding(
                get: { model.presentedError != nil },
                set: { if !$0 { model.presentedError = nil } }
            )
        ) {
            Button("好", role: .cancel) {}
        } message: {
            Text(model.presentedError ?? "")
        }
        .confirmationDialog(
            deletionDialogTitle,
            isPresented: Binding(
                get: { pendingBasketDeletion != nil },
                set: { if !$0 { pendingBasketDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(deletionButtonTitle, role: .destructive, action: confirmBasketDeletion)
            Button("取消", role: .cancel) {
                pendingBasketDeletion = nil
            }
        } message: {
            Text(pendingBasketDeletionMessage)
        }
        .confirmationDialog(
            "删除所选的 \(pendingTransferDeletionIDs.count) 条记录？",
            isPresented: Binding(
                get: { !pendingTransferDeletionIDs.isEmpty },
                set: { if !$0 { pendingTransferDeletionIDs = [] } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除记录", role: .destructive, action: confirmTransferDeletion)
            Button("取消", role: .cancel) {
                pendingTransferDeletionIDs = []
            }
        } message: {
            Text("只移除任务记录，不会删除 Finder 中的原文件；自动生成且不再使用的临时归档会一并清理。")
        }
        .confirmationDialog("已在微信核对发送结果？",
                            isPresented: Binding(
                                get: { pendingUncertainDismissalID != nil },
                                set: { if !$0 { pendingUncertainDismissalID = nil } }
                            ), titleVisibility: .visible) {
            Button("已核对，删除记录", role: .destructive) {
                if let id = pendingUncertainDismissalID {
                    model.clearTransfers(ids: [id], acknowledgingUncertainty: true)
                }
                pendingUncertainDismissalID = nil
            }
        } message: {
            Text("请先在微信中确认实际发送结果。此操作仅清除记录，不会重新发送任何文件。")
        }
    }

    private func timingOverlay(_ selection: PendingSendSelection) -> some View {
        ZStack {
            Rectangle()
                .fill(Color.black.opacity(0.16))
                .contentShape(Rectangle())
                .onTapGesture(perform: model.cancelPendingSendSelection)
                .transition(.opacity)

            ScheduledSendTimingPicker(
                itemDescription: selection.itemDescription,
                previewURLs: selection.urls,
                canSendImmediately: model.isReady,
                initialDelaySeconds: model.sendDefaultDelaySeconds,
                cancel: model.cancelPendingSendSelection,
                sendImmediately: { model.sendPendingSelectionNow(selection) },
                schedule: { model.schedulePendingSelection(selection, afterDelay: $0) }
            )
            .frame(width: 352)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: Brand.radiusWindow, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
            )
            .overlay {
                RoundedRectangle(cornerRadius: Brand.radiusWindow, style: .continuous)
                    .stroke(Brand.hairline, lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.16), radius: 18, y: 8)
            .transition(.opacity)
        }
    }

    private var sendView: some View {
        let queue = TransferQueuePresentation(transfers: model.recentTransfers, plans: model.displayedScheduledSends)
        return VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                dropZone
                Rectangle().fill(Brand.hairline)
                    .frame(width: 1, height: 26)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
                scheduleEntry
                    .padding(.horizontal, 5)
            }
            .background(Brand.surface, in: RoundedRectangle(cornerRadius: Brand.radiusCard))
            .overlay {
                RoundedRectangle(cornerRadius: Brand.radiusCard)
                    .strokeBorder(Brand.hairline, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, Brand.pageInset)
            .padding(.top, 12)
            transferSectionHeader(queue)
                .padding(.top, 14)
                .padding(.bottom, 6)
            transferList(queue)
                .frame(maxHeight: .infinity)
            footer
        }
        .overlay(alignment: .bottomTrailing) {
            if isDataSafetyHovered {
                DataSafetyHint.card
                    .padding(.trailing, 20)
                    .padding(.bottom, 42)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: - Header（仅一处小 Logo）

    private var header: some View {
        HStack(spacing: 8) {
            BrandMark(size: 21, cornerRadius: 5)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(Brand.name)
                    .font(.system(size: 15, weight: .semibold))
                HStack(spacing: 5) {
                    Circle().fill(headerStatusColor).frame(width: 5, height: 5)
                    Text(headerStatusText)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Button {
                    model.queueHoverSelection = nil
                    model.queueSelection = nil
                    model.showsInbox = true
                } label: {
                    toolbarIcon("tray")
                        .overlay(alignment: .topTrailing) {
                            if model.inboxUnreadCount > 0 {
                                InboxArrivalDot(animates: model.inboxPanelVisible && !reduceMotion)
                                    .offset(x: 0, y: 0)
                            } else if let indicatorColor = inboxIndicatorColor {
                                Circle()
                                    .fill(indicatorColor)
                                    .frame(width: 6, height: 6)
                                    .offset(x: -2, y: 2)
                                    .accessibilityHidden(true)
                            }
                        }
                }
                .buttonStyle(PanelActionStyle(role: .quiet, iconOnly: true))
                .help(inboxAccessibilityStatus.isEmpty ? "微信收件箱" : "微信收件箱 · " + inboxAccessibilityStatus)
                .accessibilityLabel("微信收件箱")
                .accessibilityValue(inboxAccessibilityStatus)
                if model.shelfEnabled {
                    Menu {
                        if fileBaskets.baskets.isEmpty {
                            Button {
                                fileBasketCommands.create()
                            } label: {
                                Label("新建文件篮", systemImage: "plus")
                            }
                        } else {
                            Button {
                                fileBasketCommands.toggleRecent()
                            } label: {
                                Label("显示或关闭最近文件篮", systemImage: "rectangle.stack")
                            }

                            Button {
                                fileBasketCommands.create()
                            } label: {
                                Label("新建文件篮", systemImage: "plus")
                            }
                        }

                        Divider()

                        if !fileBaskets.baskets.isEmpty {
                            Button(
                                "\(fileBaskets.baskets.count) 个文件篮 · 共 \(fileBaskets.totalItemCount) 个项目"
                            ) {}
                            .disabled(true)

                            ForEach(fileBaskets.baskets, id: \.id) { basket in
                                Button {
                                    fileBasketCommands.show(basket.id)
                                } label: {
                                    Label(
                                        "\(basket.title) · \(basket.items.count) 个项目",
                                        systemImage: basket.id == fileBaskets.recentBasketID
                                            ? "clock.arrow.circlepath"
                                            : "rectangle.stack"
                                    )
                                }
                            }

                            Divider()

                            Button("显示全部文件篮", action: fileBasketCommands.showAll)
                            Button("关闭全部文件篮", action: fileBasketCommands.closeAll)

                            Divider()

                            Menu("删除文件篮") {
                                ForEach(fileBaskets.baskets, id: \.id) { basket in
                                    Button("\(basket.title) · \(basket.items.count) 个项目", role: .destructive) {
                                        requestBasketDeletion(basket)
                                    }
                                }
                            }
                            Divider()
                            Button("删除全部文件篮…", role: .destructive) {
                                pendingBasketDeletion = .all
                            }
                        } else {
                            Button("还没有文件篮") {}
                                .disabled(true)
                        }

                        Divider()

                        Toggle(
                            "重启后恢复文件篮",
                            isOn: Binding(
                                get: { model.shelfRestoreOnLaunch },
                                set: { model.setShelfRestoreOnLaunch($0) }
                            )
                        )
                    } label: {
                        toolbarIcon(fileBaskets.baskets.isEmpty ? "rectangle.stack.badge.plus" : "rectangle.stack")
                            .overlay(alignment: .topTrailing) {
                                if !fileBaskets.baskets.isEmpty {
                                    Text(fileBaskets.baskets.count > 9 ? "9+" : String(fileBaskets.baskets.count))
                                        .font(.system(size: 8, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(.primary)
                                        .padding(.horizontal, fileBaskets.baskets.count > 9 ? 3 : 0)
                                        .frame(minWidth: 14, minHeight: 14)
                                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)))
                                        .offset(x: 3, y: -1)
                                }
                            }
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help(fileBaskets.baskets.isEmpty ? "新建和管理文件篮" : "查看和管理文件篮")
                    .accessibilityLabel("文件篮，当前有 \(fileBaskets.baskets.count) 个")
                }
                Button {
                    model.queueHoverSelection = nil
                    model.openSettings()
                } label: {
                    toolbarIcon("gearshape")
                        .overlay(alignment: .topTrailing) {
                            if model.hasAppUpdate {
                                Circle()
                                    .fill(Brand.danger)
                                    .frame(width: 6, height: 6)
                                    .offset(x: -2, y: 2)
                            }
                        }
                }
                .buttonStyle(PanelActionStyle(role: .quiet, iconOnly: true))
                .help("设置")
                .accessibilityLabel("设置")
                .keyboardShortcut(",", modifiers: .command)
                PanelMoreMenu(model: model)
            }
            .fixedSize()
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(Brand.surface, in: RoundedRectangle(cornerRadius: 9))
        }
        .padding(.horizontal, Brand.pageInset)
        .frame(height: Brand.headerHeight)
    }

    private func toolbarIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 28, height: 28)
            .contentShape(Circle())
    }

    private func requestBasketDeletion(_ basket: ShelfModel) {
        if basket.items.isEmpty {
            fileBasketCommands.delete(basket.id)
        } else {
            pendingBasketDeletion = .basket(basket.id)
        }
    }

    private func confirmBasketDeletion() {
        guard let request = pendingBasketDeletion else { return }
        pendingBasketDeletion = nil
        switch request {
        case let .basket(id):
            fileBasketCommands.delete(id)
        case .all:
            fileBasketCommands.deleteAll()
        }
    }

    private func confirmTransferDeletion() {
        let ids = pendingTransferDeletionIDs
        pendingTransferDeletionIDs = []
        model.clearTransfers(ids: ids)
        selectedTransferIDs.subtract(ids)
        if selectedTransferIDs.isEmpty { isSelectingTransfers = false }
    }

    private var deletionDialogTitle: String {
        pendingBasketDeletion == .all ? "删除全部文件篮？" : "删除文件篮？"
    }

    private var deletionButtonTitle: String {
        pendingBasketDeletion == .all ? "全部删除" : "删除"
    }

    private var pendingBasketDeletionMessage: String {
        guard let request = pendingBasketDeletion else {
            return "只会移除文件引用。Finder 中的原文件不会删除；文本便笺和图片便笺会从本机删除。"
        }
        if request == .all {
            return "将删除 \(fileBaskets.baskets.count) 个文件篮并移除 \(fileBaskets.totalItemCount) 个项目引用。Finder 中的原文件不会删除；文本便笺和图片便笺会从本机删除。"
        }
        guard
            case let .basket(id) = request,
            let basket = fileBaskets.basket(id: id)
        else { return "只会移除文件引用。Finder 中的原文件不会删除；文本便笺和图片便笺会从本机删除。" }
        return "将删除\(basket.title)并移除篮内 \(basket.items.count) 个项目引用。Finder 中的原文件不会删除；文本便笺和图片便笺会从本机删除。"
    }

    private var headerStatusText: String {
        if case .checking = model.weChatStatus { return "连接中" }
        return model.isReady ? "已连接" : "未登录"
    }

    private var headerStatusColor: Color {
        if case .checking = model.weChatStatus { return .secondary }
        return model.isReady ? Brand.success : Brand.danger
    }

    private var inboxAccessibilityStatus: String {
        var info: [String] = []
        if model.inboxUnreadCount > 0 { info.append("\(model.inboxUnreadCount) 个未查看附件") }
        if let notice = model.inboxStorageNotice { info.append(notice) }
        if model.inboxItems.contains(where: { $0.failure != nil }) { info.append("有附件下载失败") }
        return info.joined(separator: " · ")
    }

    private var inboxIndicatorColor: Color? {
        if model.inboxItems.contains(where: { $0.failure != nil }) { return Brand.danger }
        if model.inboxStorageNotice != nil { return Brand.warning }
        return nil
    }

    // MARK: - Drop zone（无大 Logo，极简线框）

    private var dropZone: some View {
        Button(action: selectFilesFromDropZone) {
            HStack(spacing: 9) {
                Image(systemName: dropZoneSymbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(model.isDropTargeted ? Color.primary : Color.secondary)
                    .frame(width: 21)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(dropZoneTitle)
                        .font(.system(size: 14, weight: .semibold))
                    Text(dropZoneSubtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(
                RoundedRectangle(cornerRadius: Brand.radiusCard, style: .continuous)
                    .fill(dropZoneIsHighlighted ? Brand.surfaceElevated : .clear)
            )
            .overlay {
                RoundedRectangle(cornerRadius: Brand.radiusCard, style: .continuous)
                    .strokeBorder(
                        model.isDropTargeted ? Brand.accent.opacity(0.55) : .clear,
                        style: StrokeStyle(
                            lineWidth: dropZoneIsHighlighted ? 1.25 : 1,
                            dash: model.isDropTargeted ? [4, 3] : []
                        )
                    )
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(cornerRadius: Brand.radiusCard, style: .continuous))
        .onHover { isDropHovered = $0 }
        .accessibilityLabel(dropZoneAccessibilityLabel)
        .animation(reduceMotion ? nil : Brand.Motion.page, value: dropZoneIsHighlighted)
        .dropDestination(for: URL.self) { urls, _ in
            model.send(urls: urls)
        } isTargeted: { isTargeted in
            model.isDropTargeted = isTargeted
        }
    }

    private var scheduleEntry: some View {
        Button(action: chooseFilesForTiming) {
            Label("定时发送", systemImage: "clock")
                .fixedSize(horizontal: true, vertical: false)
                .frame(minHeight: 38)
        }
        .buttonStyle(PanelActionStyle(role: .quiet))
        .help("选择文件并设置发送时间")
        .accessibilityLabel("定时发送")
        .accessibilityHint("先选择文件，再设置发送时间")
    }

    private var dropZoneSymbol: String {
        if model.hasActiveTransfers { return "plus.circle" }
        if !model.isReady { return "person.crop.circle" }
        return "square.and.arrow.up"
    }

    private func selectFilesFromDropZone() {
        if model.isReady || model.sendDefaultBehavior != .immediate {
            chooseFiles()
        } else {
            model.openSettings(.connection)
        }
    }

    private var dropZoneIsHighlighted: Bool {
        model.isDropTargeted || isDropHovered
    }

    private var dropZoneTitle: String {
        if model.isDropTargeted { return "松开后立即发送" }
        if model.hasActiveTransfers { return "继续添加文件" }
        if case .checking = model.weChatStatus { return "正在连接微信" }
        if !model.isReady, model.sendDefaultBehavior == .immediate {
            return "请先登录微信"
        }
        return "选择文件"
    }

    private var dropZoneSubtitle: String {
        if model.isDropTargeted { return "拖入不会使用默认延时" }
        if model.hasActiveTransfers { return "发送进度在下方查看" }
        if case .checking = model.weChatStatus { return "请稍候" }
        switch model.sendDefaultBehavior {
        case .immediate:
            return model.isReady ? "也可拖入文件立即发送" : "点击前往设置扫码"
        case .askEveryTime:
            return "点击后选择发送时间 · 拖入立即发送"
        case .fixedDelay:
            let delay = ScheduledSendDelay.compactTitle(seconds: model.sendDefaultDelaySeconds)
            return "点击后延时 \(delay) · 拖入立即发送"
        }
    }

    private var dropZoneAccessibilityLabel: String {
        if !model.isReady, model.sendDefaultBehavior == .immediate {
            return "打开设置登录微信"
        }
        return switch model.sendDefaultBehavior {
        case .immediate: "选择文件立即发送；拖入文件也会立即发送"
        case .askEveryTime: "选择文件后选择发送时间；拖入文件会立即发送"
        case .fixedDelay:
            "选择文件后按固定延时发送；拖入文件会立即发送"
        }
    }

    // MARK: - Transfers

    private func transferSectionHeader(_ queue: TransferQueuePresentation) -> some View {
        let historyIDs = clearableIDs(queue, groups: [.history])
        let failureIDs = clearableIDs(queue, groups: [.failed, .attention])
        let visibleIDs = clearableIDs(queue, groups: transferFilter.groups)
        let selection = selectedTransferIDs.intersection(visibleIDs)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("发送任务")
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if isSelectingTransfers {
                    Button("全选") { selectedTransferIDs = visibleIDs }
                        .disabled(visibleIDs.isEmpty || visibleIDs == selection)
                    Button("删除 \(selection.count)") { pendingTransferDeletionIDs = selection }
                        .disabled(selection.isEmpty)
                    Button("完成") { resetTransferSelection() }
                } else {
                    if transferFilter != .active {
                        Button("选择") {
                            model.queueSelection = nil
                            model.queueHoverSelection = nil
                            isSelectingTransfers = true
                        }
                        .disabled(visibleIDs.isEmpty)
                    }
                    Menu("清理…") {
                        Button("清除失败（\(failureIDs.count)）") { pendingTransferDeletionIDs = failureIDs }
                            .disabled(failureIDs.isEmpty)
                        Button("清除历史（\(historyIDs.count)）") { pendingTransferDeletionIDs = historyIDs }
                            .disabled(historyIDs.isEmpty)
                        Button("全部已结束（\(historyIDs.union(failureIDs).count)）") {
                            pendingTransferDeletionIDs = historyIDs.union(failureIDs)
                        }
                        .disabled(historyIDs.isEmpty && failureIDs.isEmpty)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("只清除已结束的普通记录；进行中、未完成计划和待核对记录不会清除")
                    .disabled(historyIDs.isEmpty && failureIDs.isEmpty)
                }
            }
            .font(.system(size: 11, weight: .medium))
            .buttonStyle(.plain)

            HStack(spacing: 2) {
                ForEach(TransferHistoryFilter.allCases) { filter in
                    historyFilterButton(filter, count: queue.count(for: filter))
                }
            }
            .padding(3)
            .background(Brand.tabPillFill.opacity(0.40), in: RoundedRectangle(cornerRadius: 9))
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .stroke(Brand.tabPillBorder, lineWidth: 0.8)
            }
            if transferFilter != .active, queue.count(for: .active) > 0 {
                Button {
                    resetTransferSelection()
                    model.queueSelection = nil
                    model.queueHoverSelection = nil
                    transferFilter = .active
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.circle")
                        Text("正在发送 \(queue.rows(in: .sending).count) · 等待 \(queue.rows(in: .waiting).count)")
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("查看进行中的任务")
            }
        }
        .padding(.horizontal, Brand.pageInset)
    }

    private func clearableIDs(_ queue: TransferQueuePresentation, groups: [TransferQueuePresentation.Group]) -> Set<UUID> {
        Set(groups.flatMap { queue.rows(in: $0) }.compactMap { row -> UUID? in
            guard case let .transfer(record) = row, model.canClearTransfer(record) else { return nil }
            return record.id
        })
    }

    private func resetTransferSelection() {
        selectedTransferIDs = []
        isSelectingTransfers = false
    }

    private func historyFilterButton(_ filter: TransferHistoryFilter, count: Int) -> some View {
        let isSelected = transferFilter == filter
        let isHovered = hoveredTransferFilter == filter
        return Button {
            guard transferFilter != filter else { return }
            resetTransferSelection()
            model.queueHoverSelection = nil
            model.queueSelection = nil
            withAnimation(reduceMotion ? nil : Brand.Motion.page) {
                transferFilter = filter
            }
        } label: {
            HStack(spacing: 5) {
                Text(filter.title).lineLimit(1)
                Text(count, format: .number)
                    .monospacedDigit()
                    .foregroundStyle(filter == .failed && count > 0 ? Brand.danger : .secondary)
            }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .frame(maxWidth: .infinity)
                .frame(height: 25)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                            .fill(Brand.tabPillFill)
                            .overlay {
                                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                    .stroke(Brand.tabPillBorder, lineWidth: 0.75)
                            }

                    } else if isHovered {
                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                            .fill(Color.primary.opacity(0.045))
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : Brand.Motion.hover) {
                hoveredTransferFilter = hovering
                    ? filter
                    : (hoveredTransferFilter == filter ? nil : hoveredTransferFilter)
            }
        }
        .accessibilityLabel(filter.title)
        .accessibilityValue("\(count) 项")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func transferList(_ queue: TransferQueuePresentation) -> some View {
        let entries = queue.listEntries(for: transferFilter)
        if entries.isEmpty {
            VStack(spacing: 6) {
                Text(transferEmptyTitle)
                    .font(.system(size: 13, weight: .medium))
                Text(transferEmptySubtitle)
                    .font(.system(size: 11.5))
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, 12)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(entries) { entry in
                        switch entry {
                        case let .header(group, isFirst):
                            listSubheader(group.title).padding(.top, isFirst ? 0 : 6)
                        case let .row(row, showsDivider):
                            VStack(spacing: 0) {
                                transferListRow(row)
                                if showsDivider {
                                    Divider().padding(.leading, 48).opacity(0.4)
                                }
                            }
                        }
                    }
                }
                .padding(.leading, 18)
                .padding(.trailing, 8)
                .padding(.bottom, 8)
            }
            .background(CompactScrollViewConfigurator())
            // Never inherit a scrolled-down history position when switching tabs.
            .id(transferFilter)
        }
    }

    @ViewBuilder
    private func transferListRow(_ row: TransferQueuePresentation.Row) -> some View {
        switch row {
        case let .transfer(transfer):
            transferItem(transfer)
        case let .plan(plan):
            ScheduledSendPlanView(
                plan: plan,
                isSelected: model.queueSelection == .scheduled(plan.id),
                onSelect: { model.queueSelection = .scheduled(plan.id) },
                onPreview: { model.previewQueueItem(.scheduled(plan.id)) },
                sendNow: { model.sendScheduledNow(plan) },
                reschedule: { model.rescheduleScheduled(plan, to: $0) },
                cancel: { model.cancelScheduled(plan) },
                onHoverChange: { if !isSelectingTransfers { updateQueueHoverSelection(.scheduled(plan.id), hovering: $0) } }
            )
            .disabled(isSelectingTransfers)
        }
    }

    private var transferEmptyTitle: String {
        switch transferFilter {
        case .active: "没有进行中的任务"
        case .failed: "没有失败或需要处理的任务"
        case .history: "暂无发送历史"
        }
    }

    private var transferEmptySubtitle: String {
        switch transferFilter {
        case .active: "上传、排队、等待微信和定时任务会在这里显示"
        case .failed: "未发送成功的任务及原因会在这里显示"
        case .history: "已完成和已取消的记录会在这里显示"
        }
    }

    private func listSubheader(_ title: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            Spacer()
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 5)
    }

    private func transferItem(_ transfer: TransferRecord) -> some View {
        HStack(alignment: .center, spacing: 9) {
            if isSelectingTransfers {
                Button {
                    if selectedTransferIDs.contains(transfer.id) { selectedTransferIDs.remove(transfer.id) }
                    else { selectedTransferIDs.insert(transfer.id) }
                } label: {
                    Image(systemName: selectedTransferIDs.contains(transfer.id) ? "checkmark.square.fill" : "square")
                }
                .buttonStyle(.plain)
                .disabled(!model.canClearTransfer(transfer))
                .accessibilityLabel("选择记录")
                .accessibilityValue(selectedTransferIDs.contains(transfer.id) ? "已选" : "未选")
            }
            FilePreviewHitTarget {
                if !isSelectingTransfers { model.previewQueueItem(.transfer(transfer.id)) }
            } content: {
                FileThumbnailView(
                    url: transfer.fileURL,
                    fileName: transfer.fileName,
                    width: 38,
                    height: 29,
                    cornerRadius: 7,
                    policy: .visualContentOnly
                )
            }

            Button {
                if isSelectingTransfers {
                    guard model.canClearTransfer(transfer) else { return }
                    if selectedTransferIDs.contains(transfer.id) { selectedTransferIDs.remove(transfer.id) }
                    else { selectedTransferIDs.insert(transfer.id) }
                } else { model.queueSelection = .transfer(transfer.id) }
            } label: {
                transferText(transfer)
            }
            .buttonStyle(.plain)
            .simultaneousGesture(
                TapGesture(count: 2).onEnded {
                    if !isSelectingTransfers { model.revealTransfer(transfer) }
                }
            )

            transferRowActions(transfer).disabled(isSelectingTransfers)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 6)
        .modifier(QueueRowHighlight(isSelected: model.queueSelection == .transfer(transfer.id)) {
            if !isSelectingTransfers { updateQueueHoverSelection(.transfer(transfer.id), hovering: $0) }
        })
        .contextMenu {
            if !isSelectingTransfers && model.canClearTransfer(transfer) {
                Button("删除记录…", role: .destructive) {
                    pendingTransferDeletionIDs = [transfer.id]
                }
            }
        }
        .help(
            displayedFailureMessage(transfer)
                ?? transfer.message
                ?? (model.canClearTransfer(transfer)
                    ? "点缩略图预览，连按文件名在 Finder 中显示；右键可删除记录"
                    : "点缩略图预览，连按文件名在 Finder 中显示")
        )
    }

    private func transferRowActions(_ transfer: TransferRecord) -> some View {
        HStack(spacing: 2) {
            Text(transferStatusText(transfer))
                .font(.system(size: 10.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(transferStatusColor(transfer))
                .fixedSize()
            if transfer.status == .queued || transfer.status == .sending {
                Button { model.cancel(transfer) } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(PanelActionStyle(role: .quiet, iconOnly: true))
                .help("取消发送")
                .accessibilityLabel("取消发送")
            } else if transfer.canRetry {
                let retried = model.wasRetried(transfer)
                Button { model.retry(transfer) } label: {
                    Image(systemName: retried ? "checkmark" : "arrow.clockwise")
                }
                .buttonStyle(PanelActionStyle(role: .quiet, iconOnly: true))
                .disabled(retried)
                .help(retried ? "已发起重试" : "重新发送")
                .accessibilityLabel(retried ? "已发起重试" : "重新发送")
            }
            if model.canClearTransfer(transfer) && !isSelectingTransfers {
                Button { pendingTransferDeletionIDs = [transfer.id] } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(PanelActionStyle(role: .quiet, iconOnly: true))
                .help("删除发送记录")
                .accessibilityLabel("删除发送记录")
            } else if transfer.uncertainDelivery == true && !isSelectingTransfers
                        && model.canClearTransfer(transfer, acknowledgingUncertainty: true) {
                Button { pendingUncertainDismissalID = transfer.id } label: {
                    Image(systemName: "checkmark.shield")
                }
                .buttonStyle(PanelActionStyle(role: .quiet, iconOnly: true))
                .help("在微信核对后移除记录")
                .accessibilityLabel("核对后删除记录")
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func updateQueueHoverSelection(_ selection: QueueSelection, hovering: Bool) {
        if hovering {
            model.queueHoverSelection = selection
        } else if model.queueHoverSelection == selection {
            model.queueHoverSelection = nil
        }
    }

    private func transferText(_ transfer: TransferRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(transfer.fileName)
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)

            if transfer.status == .sending {
                if let fraction = transfer.uploadFraction {
                    ProgressView(value: fraction)
                        .progressViewStyle(.linear)
                        .tint(Brand.accent)
                        .accessibilityLabel("上传进度")
                }
                Text(progressDetail(transfer))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if transfer.status == .queued {
                Text(formatBytes(transfer.byteCount))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 5) {
                    Text(formatBytes(transfer.byteCount))
                    Text("·")
                    Text(relativeTime(transfer.date))
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

                if let message = displayedFailureMessage(transfer) {
                    Text(message)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Brand.danger)
                        .lineLimit(2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func displayedFailureMessage(_ transfer: TransferRecord) -> String? {
        guard transfer.status == .failed,
              let message = transfer.message,
              !message.isEmpty else {
            return nil
        }
        if transfer.isCancelled { return nil }
        return message
    }

    private func transferStatusText(_ transfer: TransferRecord) -> String {
        switch transfer.status {
        case .queued: "排队中"
        case .sending:
            switch transfer.stage {
            case .waitingToSend: "等待提交"
            case .waitingForContext: "等待刷新"
            case .preparing: "准备中"
            case .encrypting: "加密中"
            case .sending: "提交中"
            case .finished: "完成"
            case .uploading, nil: transfer.uploadFraction.map { "\(Int($0 * 100))%" } ?? "发送中"
            }
        case .sent: "完成"
        case .failed: transfer.uncertainDelivery == true ? "待核对" : (transfer.isCancelled ? "已取消" : "失败")
        }
    }

    private func transferStatusColor(_ transfer: TransferRecord) -> Color {
        switch transfer.status {
        case .queued: .secondary
        case .sending: .primary
        case .sent: Brand.success
        case .failed: transfer.uncertainDelivery == true ? Brand.warning : (transfer.isCancelled ? .secondary : Brand.danger)
        }
    }

    private func progressDetail(_ transfer: TransferRecord) -> String {
        if transfer.stage == .waitingForContext {
            return "给 ClawBot 发一条消息即可继续"
        }
        if let sent = transfer.sentBytes, transfer.uploadFraction != nil {
            return "上传 · \(formatBytes(sent)) / \(formatBytes(transfer.byteCount))"
        }
        return formatBytes(transfer.byteCount)
    }

    private var footer: some View {
        HStack(spacing: 0) {
            if !model.isReady {
                Button("登录微信") {
                    model.openSettings(.connection)
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
            } else {
                Text(model.hasActiveTransfers ? "任务处理中" : "就绪")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: true, vertical: false)
            }
            Spacer(minLength: 12)
            HStack(spacing: 6) {
                DataSafetyHint(isHovered: $isDataSafetyHovered)
                SocialLinksView(appVersion: model.appVersion)
            }
            .fixedSize()
        }
        .padding(.horizontal, Brand.pageInset)
        .frame(height: 40)
    }
}

private struct InboxArrivalDot: View {
    let animates: Bool

    var body: some View {
        Group {
            if animates {
                TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { context in
                    let elapsed = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.6)
                    let phase = (1 - cos(elapsed / 2.6 * 2 * .pi)) / 2
                    dot(phase: phase)
                }
            } else {
                dot(phase: 0)
            }
        }
        .frame(width: 10, height: 10)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func dot(phase: Double) -> some View {
        ZStack {
            Circle()
                .fill(Brand.controlAccent.opacity(0.22 * phase))
                .frame(width: 7 + 3 * phase, height: 7 + 3 * phase)
            Circle()
                .fill(Brand.controlAccent)
                .frame(width: 6 + phase, height: 6 + phase)
        }
    }
}

struct PanelMoreMenu: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Menu {
            if !model.showsServices {
                Button("设置…", systemImage: "gearshape") {
                    model.queueHoverSelection = nil
                    model.openSettings()
                }
            }
            Link("帮助与反馈", destination: Brand.feedbackURL)
            Divider()
            Button("退出 WeClaw Send", systemImage: "power", action: model.quit)
                .keyboardShortcut("q", modifiers: .command)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 29, height: 29)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("更多操作与退出")
        .accessibilityLabel("更多操作与退出")
    }
}

private struct AppUpdateNoticeCard: View {
    let notice: AppUpdateNotice
    let dismiss: () -> Void
    let showDetails: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 19))
                    .foregroundStyle(Brand.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("发现新版本 v\(notice.version.description)")
                        .font(.system(size: 13, weight: .semibold))
                    Text("更新内容")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help("本版本不再提醒")
            }

            if notice.notes.isEmpty {
                Text("前往更新页面查看完整说明")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(notice.notes, id: \.self) { note in
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Circle()
                                .fill(Brand.accent)
                                .frame(width: 4, height: 4)
                            Text(note)
                                .font(.system(size: 11.5))
                                .lineLimit(2)
                        }
                    }
                }
            }

            HStack {
                Spacer()
                Button("知道了", action: dismiss)
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Button("查看并更新", action: showDetails)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(14)
        .matteChrome(in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(Brand.hairline, lineWidth: 1)
        }
    }
}

// Row-local state: trackpad scrolling moves rows beneath a stationary pointer.
struct QueueRowHighlight: ViewModifier {
    let isSelected: Bool
    let onHoverChange: (Bool) -> Void
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected || isHovered ? Brand.surfaceElevated : .clear)
            )
            .onHover { hovering in
                guard isHovered != hovering else { return }
                isHovered = hovering
                onHoverChange(hovering)
            }
            .onDisappear {
                if isHovered {
                    isHovered = false
                    onHoverChange(false)
                }
            }
    }
}

@MainActor
private let transferRelativeTimeFormatter: RelativeDateTimeFormatter = {
    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = .short
    formatter.locale = Locale(identifier: "zh_CN")
    return formatter
}()

@MainActor
private func relativeTime(_ date: Date) -> String {
    transferRelativeTimeFormatter.localizedString(for: date, relativeTo: Date())
}

func formatBytes(_ byteCount: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file)
}
