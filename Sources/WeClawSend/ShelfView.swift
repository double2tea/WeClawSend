import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

enum ShelfShareDestination {
    case airDrop
    case mail
    case messages

    var serviceName: NSSharingService.Name {
        switch self {
        case .airDrop: .sendViaAirDrop
        case .mail: .composeEmail
        case .messages: .composeMessage
        }
    }

    var title: String {
        switch self {
        case .airDrop: "隔空投送"
        case .mail: "邮件"
        case .messages: "信息"
        }
    }

    var systemImage: String {
        switch self {
        case .airDrop: "airdrop"
        case .mail: "envelope"
        case .messages: "message"
        }
    }
}

private struct ShelfUndoAction: Identifiable {
    let id = UUID()
    let items: [ShelfItem]
    let originalIndexes: [Int]
    let message: String
}

struct ShelfView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var model: AppModel
    @ObservedObject var shelf: ShelfModel
    @ObservedObject var session: ShelfSessionState
    @ObservedObject var conversion: BasketConversionController

    let chooseFiles: () -> Void
    let sendAll: () -> Void
    let scheduleAll: (Int) -> Void
    let close: () -> Void
    let deleteBasket: () -> Void
    let sendZIP: (String) -> Void
    let scheduleZIP: (String, Int) -> Void
    let copyFiles: ([ShelfItem]) -> Void
    let shareFiles: ([ShelfItem], ShelfShareDestination) -> Void
    let copyPaths: () -> Void
    let revealAll: () -> Void
    let toggleCollapsed: () -> Void
    let toggleAlwaysOnTop: () -> Void
    let pointerPresenceChanged: (Bool) -> Void
    let quickLook: (ShelfItem) -> Void
    let revealInFinder: (ShelfItem) -> Void
    let undoAvailabilityChanged: (Bool) -> Void
    let resetPresentationSize: () -> Void

    @State private var isDropTargeted = false
    @State private var showsDeleteConfirmation = false
    @State private var showsZIPNaming = false
    @State private var showsTimingPicker = false
    @State private var showsCustomDelayPicker = false
    @State private var showsAppearanceEditor = false
    @State private var pendingZIPScheduleDelaySeconds: Int?
    @State private var zipName = ""
    @State private var isTitleHovered = false
    @State private var isEditingTitle = false
    @State private var titleDraft = ""
    @FocusState private var isTitleFieldFocused: Bool
    @State private var isActionsMenuHovered = false
    @State private var collectionGeometry = ShelfCollectionGeometry()
    @State private var fileMetadata: [String: ShelfFileMetadata] = [:]
    @State private var marqueeRect: CGRect?
    @State private var marqueeBaseSelection: Set<UUID> = []
    @State private var ignoresMarqueeDrag = false
    @State private var pendingUndo: ShelfUndoAction?
    @State private var pendingNewTextClipItemID: UUID?
    @State private var hoveredReaderAction: String?
    @AppStorage(BasketConversionSettings.enabledKey) private var conversionEnabled = true
    @State private var showsConversion = false
    @State private var isConversionDropTargeted = false
    @State private var conversionDraggedURLs: [URL] = []
    @Namespace private var displayModeNamespace
    @State private var readerItemDirection: CGFloat = 1
    @State private var conversionBarHeight: CGFloat = 0
    @State private var rootHeight: CGFloat = 0
    @State private var conversionSession = 0

    private let cornerRadius: CGFloat = Brand.radiusWindow
    private let itemListCoordinateSpace = "ShelfItemList"

    var body: some View {
        shelfChrome
            .frame(
                width: fixedWindowWidth,
                height: fixedWindowHeight,
                alignment: .top
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(shelfBackground)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(shelfBorder)
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .dropDestination(for: URL.self, action: handleDrop, isTargeted: setDropTargeted)
            .onHover(perform: pointerPresenceChanged)
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(
                        key: ShelfRootHeightPreferenceKey.self,
                        value: geometry.size.height
                    )
                }
            }
            .onPreferenceChange(ShelfRootHeightPreferenceKey.self) { height in
                guard height > 0, abs(height - rootHeight) >= 0.5 else { return }
                rootHeight = height
            }
            .animation(
                reduceMotion ? nil : Brand.Motion.panel,
                value: session.statusMessage
            )
            .task(id: shelf.items) {
                let paths = Set(shelf.items.map(\.path))
                let probe = Task.detached(priority: .utility) {
                    var metadata: [String: ShelfFileMetadata] = [:]
                    for path in paths {
                        guard !Task.isCancelled else { break }
                        metadata[path] = ShelfFileMetadata.read(url: URL(fileURLWithPath: path))
                    }
                    return metadata
                }
                let snapshot = await withTaskCancellationHandler {
                    await probe.value
                } onCancel: {
                    probe.cancel()
                }
                if !Task.isCancelled { fileMetadata = snapshot }
            }
            .onChange(of: session.removalRequestGeneration) { _, _ in
                removeSelectedItems()
            }
            .onChange(of: showsConversion) { _, shown in
                session.setConversionPanelHeight(
                    shown ? ReaderWindowSizing.collectionConversionPanelHeight : 0
                )
                if shown {
                    conversionSession &+= 1
                }
            }
            .onDisappear {
                isConversionDropTargeted = false
                showsConversion = false
                session.setConversionPanelHeight(0)
                if discardPendingNewTextClip() {
                    session.returnToCollection(in: shelf.items)
                }
                finalizePendingUndo()
                pendingUndo = nil
                undoAvailabilityChanged(false)
            }
            .task(id: shouldActivateShakeConversion) {
                guard shouldActivateShakeConversion else { return }
                do {
                    try await Task.sleep(for: .milliseconds(500))
                } catch {
                    return
                }
                showsConversion = true
            }
            .task(id: pendingUndo?.id) {
                guard pendingUndo != nil else { return }
                do {
                    try await Task.sleep(for: .seconds(5))
                } catch {
                    return
                }
                finalizePendingUndo()
                pendingUndo = nil
                undoAvailabilityChanged(false)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(shelf.title)
            .help("拖入或按 ⌘V 粘贴；空篮单击空白处添加文件，有项目时双击空白处添加；空白处拖框或按 ⌘A 多选")
            .alert("删除\(shelf.title)？", isPresented: $showsDeleteConfirmation) {
                Button("删除", role: .destructive, action: deleteBasket)
                Button("取消", role: .cancel) {}
            } message: {
                Text("将移除篮内 \(shelf.items.count) 个项目引用。Finder 中的原文件不会删除；文本便笺和图片便笺会从本机删除。")
            }
            .alert(zipAlertTitle, isPresented: $showsZIPNaming) {
                TextField("压缩包名称", text: $zipName)
                Button(zipConfirmationTitle) {
                    if let delaySeconds = pendingZIPScheduleDelaySeconds {
                        scheduleZIP(zipName, delaySeconds)
                    } else {
                        sendZIP(zipName)
                    }
                    pendingZIPScheduleDelaySeconds = nil
                }
                .keyboardShortcut(.defaultAction)
                .disabled(FileBasketArchiver.normalizedArchiveName(zipName) == nil)
                Button("取消", role: .cancel) {
                    pendingZIPScheduleDelaySeconds = nil
                }
            } message: {
                Text(zipAlertMessage)
            }
            .sheet(isPresented: $showsTimingPicker) {
                ScheduledSendTimingPicker(
                    itemDescription: scheduledItemDescription,
                    previewURLs: shelf.urls,
                    canSendImmediately: model.isReady,
                    initialDelaySeconds: model.sendDefaultDelaySeconds,
                    cancel: { showsTimingPicker = false },
                    sendImmediately: sendCurrentItemsImmediately,
                    schedule: scheduleCurrentItems(afterDelay:)
                )
                .frame(width: 340)
            }
            .sheet(isPresented: $showsCustomDelayPicker) {
                ScheduledSendCustomDelayPicker(itemDescription: scheduledItemDescription) { seconds in
                    scheduleCurrentItems(afterDelay: seconds)
                }
            }
            .sheet(isPresented: $showsAppearanceEditor) {
                FileBasketAppearanceEditor(shelf: shelf)
            }
    }

    @ViewBuilder
    private var shelfChrome: some View {
        ZStack(alignment: .bottom) {
            switch session.presentationMode {
            case .collection:
                if session.isCollapsed {
                    collapsedChrome
                        .transition(.opacity)
                } else {
                    expandedChrome
                        .transition(.opacity)
                }
            case .reader:
                readerChrome
                    .transition(readerTransition)
            case .reminder:
                reminderChrome
                    .transition(readerTransition)
            }

            if session.presentationMode == .collection,
               session.isCollapsed,
               let status = session.statusMessage {
                toast(status)
                    .padding(.bottom, 8)
                    .transition(toastTransition)
            }
        }
        .animation(reduceMotion ? nil : Brand.Motion.panel, value: session.isCollapsed)
    }

    private var readerTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 8)),
            removal: .opacity
        )
    }

    private var fixedWindowWidth: CGFloat? {
        guard session.presentationMode == .collection else { return nil }
        return session.isCollapsed
            ? ReaderWindowSizing.collapsedSize.width
            : ReaderWindowSizing.collectionSize.width
    }

    private var fixedWindowHeight: CGFloat? {
        guard session.presentationMode == .collection, session.isCollapsed else { return nil }
        return ReaderWindowSizing.collapsedSize.height
    }

    private var shelfBackground: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Brand.panelSurface)
            .overlay {
                // Keep the existing preference as tint intensity, never as desktop bleed-through.
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(shelf.color.color.opacity((shelf.color == .graphite ? 0.04 : 0.13) * shelf.backgroundOpacity))
            }
    }

    private var shelfBorder: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .stroke(
                isDropTargeted ? Brand.accent.opacity(0.48) : shelf.color.color.opacity(0.18),
                lineWidth: isDropTargeted ? 1.2 : 0.8
            )
    }

    // MARK: - Collapsed

    private var collapsedChrome: some View {
        HStack(spacing: 10) {
            stackGlyph
                .frame(width: 34, height: 28)

            VStack(alignment: .leading, spacing: 1) {
                Text(collapsedTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(collapsedSubtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay {
                WindowDragHandle()
                    .accessibilityHidden(true)
            }

            Spacer(minLength: 2)

            chromeButton("展开", systemImage: "chevron.down", action: toggleCollapsed)
            chromeButton("关闭", systemImage: "xmark", action: close)
        }
        .padding(.horizontal, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WindowDragHandle())
        .accessibilityLabel(shelf.items.isEmpty ? "\(shelf.title)为空，点击展开" : "\(shelf.title)中有 \(shelf.items.count) 个项目，点击展开")
    }

    private var collapsedTitle: String {
        shelf.title
    }

    private var collapsedSubtitle: String {
        if isDropTargeted { return "松开以加入" }
        guard !shelf.items.isEmpty else { return "拖入或点击展开" }
        return "\(shelf.items.count) 个项目"
    }

    private var stackGlyph: some View {
        ZStack {
            if shelf.items.isEmpty {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.07))
                    .frame(width: 28, height: 22)
                Image(systemName: "tray")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isDropTargeted ? Brand.accent : Color.secondary)
            } else {
                ForEach(Array(shelf.items.prefix(3).enumerated()), id: \.element.id) { index, item in
                    FileThumbnailView(
                        url: item.url,
                        width: 28,
                        height: 22,
                        cornerRadius: 4
                    )
                    .rotationEffect(.degrees(stackRotation(at: index)))
                    .offset(x: stackOffset(at: index).x, y: stackOffset(at: index).y)
                    .shadow(color: .black.opacity(0.12), radius: 1.5, y: 1)
                }
            }
        }
    }

    private func stackRotation(at index: Int) -> Double {
        [-8, 6, 0][min(index, 2)]
    }

    private func stackOffset(at index: Int) -> CGPoint {
        [CGPoint(x: -4, y: 2), CGPoint(x: 4, y: 1), .zero][min(index, 2)]
    }

    // MARK: - Expanded

    private var selectedConversionURLs: [URL] {
        let selected = session.selectedItems(in: shelf.items).map(\.url)
        return selected.isEmpty ? shelf.urls : selected
    }

    private var expandedChrome: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.22)
            bodyContent
            conversionPanel
                .zIndex(1)
            Divider().opacity(0.22)
            footer
        }
    }

    private var conversionPanel: some View {
        VStack(spacing: 0) {
            Divider().opacity(0.22)
            BasketConversionBar(
                controller: conversion,
                selectedURLs: selectedConversionURLs,
                draggedURLs: isDropTargeted || isConversionDropTargeted ? conversionDraggedURLs : [],
                shelf: shelf,
                pointerPresenceChanged: pointerPresenceChanged,
                resetToken: conversionSession,
                close: {
                    withAnimation(reduceMotion ? nil : Brand.Motion.panel) {
                        showsConversion = false
                    }
                },
                selectResults: { urls in
                    let paths = Set(urls.map(\.path))
                    session.setSelection(
                        Set(shelf.items.filter { paths.contains($0.path) }.map(\.id)),
                        in: shelf.items
                    )
                    conversion.dismissStatus()
                    withAnimation(reduceMotion ? nil : Brand.Motion.panel) {
                        showsConversion = false
                    }
                }
            )
            .background(Color.primary.opacity(0.018))
            .fixedSize(horizontal: false, vertical: true)
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(
                        key: ConversionBarHeightPreferenceKey.self,
                        value: geometry.size.height
                    )
                }
            }
        }
        .frame(height: conversionPanelHeight, alignment: .top)
        .clipped()
        .opacity(conversionPanelHeight > 0 ? 1 : 0)
        .allowsHitTesting(conversionPanelHeight > 0)
        .accessibilityHidden(conversionPanelHeight == 0)
        .onPreferenceChange(ConversionBarHeightPreferenceKey.self) { height in
            guard height > 0, abs(height - conversionBarHeight) >= 0.5 else { return }
            conversionBarHeight = height
        }
    }

    private var conversionPanelHeight: CGFloat {
        guard conversionEnabled || conversion.isRunning else { return 0 }
        let grown = rootHeight - ReaderWindowSizing.collectionSize.height
        return min(conversionBarHeight, max(0, grown))
    }

    @ViewBuilder
    private var readerChrome: some View {
        if !session.isPresentationReady {
            BasketReaderLoadingView(title: "正在展开阅读…", systemImage: "doc.text.magnifyingglass")
        } else if let item = session.focusedItem(in: shelf.items) {
            VStack(spacing: 0) {
                readerNavigationHeader(item: item)
                Divider().opacity(0.3)
                ZStack {
                    readerContent(item: item)
                        .id(item.id)
                        .transition(readerItemTransition)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            } else {
            BasketReaderErrorView(
                title: "阅读项目不可用",
                message: "项目可能已被移除或移动。",
                actionTitle: "返回文件篮",
                action: returnToCollection
            )
        }
    }

    private var readerItemTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: readerItemDirection * 6)),
            removal: .opacity
        )
    }

    @ViewBuilder
    private var reminderChrome: some View {
        if !session.isPresentationReady {
            BasketReaderLoadingView(title: "正在打开提醒…", systemImage: "checklist")
        } else if let item = session.focusedItem(in: shelf.items), item.isTextDocument {
            BasketReminderView(
                title: item.fileName,
                url: item.url,
                isEditable: BasketTextClipStore.isManaged(item.url),
                basketColor: shelf.color,
                backgroundOpacity: shelf.backgroundOpacity,
                onEdit: { editTextClip(item) },
                onCopy: { copyFiles([item]) },
                onSend: { sendReminderItem(item) },
                onToggleTodo: { lineIndex in
                    toggleReminderTodo(item, lineIndex: lineIndex)
                },
                onReturnToReader: {
                    _ = session.enterReader(itemID: item.id, in: shelf.items)
                },
                onReturnToBasket: returnToCollection
            )
        } else {
            BasketReaderErrorView(
                title: "提醒内容不可用",
                message: "提醒栏只支持仍然有效的文本内容。",
                actionTitle: "返回文件篮",
                action: returnToCollection
            )
        }
    }

    private func readerNavigationHeader(item: ShelfItem) -> some View {
        let isNewTextDraft = pendingNewTextClipItemID == item.id
        return HStack(spacing: 8) {
            readerHeaderButton(
                "返回文件篮",
                systemImage: "chevron.left",
                showsLabel: true,
                action: returnToCollection
            )
            if !isNewTextDraft {
                readerHeaderButton("上一个", systemImage: "chevron.up") {
                    readerItemDirection = -1
                    _ = session.moveFocus(by: -1, in: readerFocusItems)
                }
                readerHeaderButton("下一个", systemImage: "chevron.down") {
                    readerItemDirection = 1
                    _ = session.moveFocus(by: 1, in: readerFocusItems)
                }
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(isNewTextDraft ? "新建文本便笺" : item.fileName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(shelf.title)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .overlay {
                WindowDragHandle()
                    .accessibilityHidden(true)
            }

            Spacer(minLength: 8)

            if item.isTextDocument, !isNewTextDraft {
                readerHeaderButton("提醒栏", systemImage: "pin.square") {
                    _ = session.enterReminder(itemID: item.id, in: shelf.items)
                }
            }
            if !isNewTextDraft {
                readerHeaderButton("在 Finder 中显示", systemImage: "folder") {
                    revealInFinder(item)
                }
            }
            readerHeaderButton("恢复默认大小", systemImage: "arrow.down.right.and.arrow.up.left") {
                resetPresentationSize()
            }
            readerHeaderButton("关闭文件篮", systemImage: "xmark", action: closeReader)
        }
        .padding(.horizontal, 12)
        .frame(height: 50)
        .background(WindowDragHandle().overlay(Color.primary.opacity(0.012)))
        .zIndex(10)
    }

    private func readerHeaderButton(
        _ title: String,
        systemImage: String,
        showsLabel: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 10.5, weight: .semibold))
                if showsLabel {
                    Text(title)
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, showsLabel ? 9 : 0)
            .frame(minWidth: 28, minHeight: 28)
            .background(
                Color.primary.opacity(hoveredReaderAction == title ? 0.1 : 0.055),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(alignment: .top) {
                if !showsLabel, hoveredReaderAction == title {
                    Text(title)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .fixedSize()
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Brand.floatingSurface, in: Capsule())
                        .offset(y: 32)
                        .allowsHitTesting(false)
                }
            }
        }
        .buttonStyle(ShelfPressButtonStyle())
        .onHover { hovering in
            hoveredReaderAction = hovering
                ? title
                : (hoveredReaderAction == title ? nil : hoveredReaderAction)
        }
        .help(title)
        .accessibilityLabel(title)
    }

    @ViewBuilder
    private func readerContent(item: ShelfItem) -> some View {
        switch BasketReaderRouter.route(
            for: item.url,
            isManagedText: BasketTextClipStore.isManaged(item.url)
        ) {
        case let .reader(kind):
            readerView(kind: kind, item: item)
        case let .failure(error):
            BasketReaderErrorView(
                title: "无法展开阅读",
                message: readerErrorMessage(error),
                actionTitle: "返回文件篮",
                action: returnToCollection
            )
        }
    }

    @ViewBuilder
    private func readerView(kind: BasketReaderKind, item: ShelfItem) -> some View {
        switch kind {
        case .managedText, .externalText:
            BasketTextReaderView(
                url: item.url,
                isManaged: kind == .managedText,
                title: item.fileName,
                showsTitle: false,
                startsEditing: session.requestedTextEditorItemID == item.id,
                onSave: { saveReaderText($0, item: item) },
                onCancelEditing: { cancelNewTextClip(item) },
                onCreateEditableCopy: { createEditableTextCopy($0) },
                onEditingStarted: {
                    session.consumeTextEditingRequest(for: item.id)
                },
                onError: { session.flash($0, duration: 3) }
            )
        case .pdf:
            BasketPDFReaderView(url: item.url)
        case .image:
            BasketImageReaderView(url: item.url)
        case .media:
            BasketMediaReaderView(url: item.url)
        case .quickLook:
            BasketQuickLookReaderView(url: item.url)
        case .fileInfo:
            BasketReaderErrorView(
                title: item.fileName,
                message: item.isDirectory ? "文件夹和包不能内嵌阅读。" : "此格式暂不支持内嵌阅读。",
                systemImage: "folder",
                actionTitle: "在 Finder 中显示",
                action: { revealInFinder(item) }
            )
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            chromeButton("关闭文件篮", systemImage: "xmark", action: close)
            titleControl
            Spacer(minLength: 12)

            HStack(spacing: 3) {
                displayModeControl
                chromeButton(
                    "展开阅读",
                    systemImage: "book.closed",
                    enabled: session.selectedItem(in: shelf.items) != nil,
                    action: openSelectedItemInReader
                )
                chromeButton(
                    session.isAlwaysOnTop ? "取消置顶" : "置顶",
                    systemImage: session.isAlwaysOnTop ? "pin.fill" : "pin",
                    emphasized: session.isAlwaysOnTop,
                    action: toggleAlwaysOnTop
                )
                basketActionsMenu
            }
        }
        .padding(.horizontal, 10)
        .frame(height: Brand.headerHeight)
        .background { WindowDragHandle() }
        .zIndex(10)
    }

    private var titleControl: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                if isEditingTitle {
                    TextField("文件篮名称", text: $titleDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .semibold))
                        .focused($isTitleFieldFocused)
                        .onSubmit(commitTitleEditing)
                        .onExitCommand(perform: cancelTitleEditing)
                        .onChange(of: isTitleFieldFocused) { _, focused in
                            if !focused {
                                commitTitleEditing()
                            }
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(
                            Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                        )
                        .accessibilityLabel("文件篮名称")
                } else {
                    Text(shelf.title)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2, perform: beginTitleEditing)
                        .help("双击更改名称")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint("双击更改名称")
                    Button(action: toggleCollapsed) {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 7.5, weight: .bold))
                            .foregroundStyle(isTitleHovered ? Color.secondary : Color.secondary.opacity(0.55))
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(ShelfPressButtonStyle())
                    .help("折叠文件篮")
                    .accessibilityLabel("折叠\(shelf.title)")
                    .onHover { hovering in
                        withAnimation(reduceMotion ? nil : Brand.Motion.hover) {
                            isTitleHovered = hovering
                        }
                    }
                }
            }
            Text(basketSummary)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .overlay {
                    WindowDragHandle()
                        .accessibilityHidden(true)
                }
        }
        .padding(.horizontal, 4)
        .frame(height: 34, alignment: .leading)
        .onChange(of: isEditingTitle) { _, editing in
            isTitleFieldFocused = editing
        }
    }

    private func beginTitleEditing() {
        titleDraft = shelf.title
        isEditingTitle = true
    }

    private func commitTitleEditing() {
        guard isEditingTitle else { return }
        isEditingTitle = false
        isTitleFieldFocused = false
        _ = shelf.rename(to: titleDraft)
    }

    private func cancelTitleEditing() {
        isEditingTitle = false
        isTitleFieldFocused = false
    }

    private var displayModeControl: some View {
        HStack(spacing: 0) {
            displayModeButton(.grid, title: "网格视图", systemImage: "square.grid.2x2")
            displayModeButton(.list, title: "列表视图", systemImage: "list.bullet")
        }
        .padding(2)
        .background(Color.primary.opacity(0.045), in: Capsule(style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("文件篮显示方式")
    }

    private func displayModeButton(
        _ mode: ShelfDisplayMode,
        title: String,
        systemImage: String
    ) -> some View {
        Button {
            guard session.displayMode != mode else { return }
            withAnimation(reduceMotion ? nil : Brand.Motion.page) {
                session.displayMode = mode
            }
            collectionGeometry.frames = [:]
            marqueeRect = nil
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(session.displayMode == mode ? Color.primary : Color.secondary)
                .frame(width: 25, height: 24)
                .background {
                    if session.displayMode == mode {
                        Capsule(style: .continuous)
                            .fill(Color.primary.opacity(0.09))
                            .matchedGeometryEffect(id: "displayModePill", in: displayModeNamespace)
                    }
                }
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(ShelfPressButtonStyle())
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(session.displayMode == mode ? .isSelected : [])
    }

    private var basketSummary: String {
        guard !shelf.items.isEmpty else { return isDropTargeted ? "松开以加入" : "0 个项目" }
        let fileBytes = shelf.items.reduce(Int64.zero) { total, item in
            total + (fileMetadata[item.path]?.byteCount ?? 0)
        }
        let count = "\(shelf.items.count) 个项目"
        return fileBytes > 0 ? "\(count) · \(formatBytes(fileBytes))" : count
    }

    private var basketActionsMenu: some View {
        Menu {
            Button {
                showsAppearanceEditor = true
            } label: {
                Label("名称与外观…", systemImage: "paintpalette")
            }
            Divider()
            Button(action: chooseFiles) {
                Label("添加文件或文件夹…", systemImage: "plus")
            }
            Button("展开所选项目", action: openSelectedItemInReader)
                .disabled(session.selectedItem(in: shelf.items) == nil)
            Button(action: beginCreatingTextClip) {
                Label("新建文本便笺…", systemImage: "note.text.badge.plus")
            }
            Divider()
            basketShareButton(.airDrop)
            basketShareButton(.mail)
            basketShareButton(.messages)
            Divider()
            Button {
                presentZIPNaming()
            } label: {
                Label("压缩为 ZIP 并发送", systemImage: "archivebox")
            }
            .disabled(shelf.items.isEmpty || !model.isReady)
            Button {
                copyFiles(shelf.items)
            } label: {
                Label("复制全部项目", systemImage: "doc.on.doc.fill")
            }
            .disabled(shelf.items.isEmpty)
            Button(action: copyPaths) {
                Label("复制全部项目路径", systemImage: "text.alignleft")
            }
            .disabled(shelf.items.isEmpty)
            Button(action: revealAll) {
                Label("在 Finder 中显示全部", systemImage: "folder")
            }
            .disabled(shelf.items.isEmpty)
            Divider()
            Button("清空内容", role: .destructive, action: clearBasket)
                .disabled(shelf.items.isEmpty)
            Divider()
            Button(shelf.items.isEmpty ? "删除文件篮" : "删除文件篮…", role: .destructive) {
                if shelf.items.isEmpty {
                    deleteBasket()
                } else {
                    showsDeleteConfirmation = true
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.secondary)
                .frame(width: 28, height: 28)
                .background(
                    Circle()
                        .fill(Color.primary.opacity(isActionsMenuHovered ? 0.075 : 0))
                )
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : Brand.Motion.hover) {
                isActionsMenuHovered = hovering
            }
        }
        .help("更多文件篮操作")
        .accessibilityLabel("更多文件篮操作")
    }

    @ViewBuilder
    private var bodyContent: some View {
        ZStack {
            if shelf.items.isEmpty {
                emptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            } else {
                itemList
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : Brand.Motion.page, value: shelf.items.isEmpty)
    }

    private var itemList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: collectionColumns, spacing: collectionSpacing) {
                    ForEach(shelf.items) { item in
                        trackedCollectionItem(item)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .coordinateSpace(name: itemListCoordinateSpace)
            .onPreferenceChange(ShelfItemFramePreferenceKey.self) { frames in
                collectionGeometry.frames = frames
            }
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { size in
                collectionGeometry.size = size
            }
            .overlay(alignment: .topLeading) {
                if let marqueeRect {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Brand.controlAccent.opacity(0.1))
                        .overlay {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .stroke(Brand.controlAccent.opacity(0.72), lineWidth: 1)
                        }
                        .frame(width: marqueeRect.width, height: marqueeRect.height)
                        .offset(x: marqueeRect.minX, y: marqueeRect.minY)
                        .allowsHitTesting(false)
                }
            }
            .clipped()
            .simultaneousGesture(marqueeSelectionGesture)
            .simultaneousGesture(addFilesFromEmptySpaceGesture)
            .onChange(of: session.selectedItemID) { _, newID in
                guard marqueeRect == nil, let newID else { return }
                if let frame = collectionGeometry.frames[newID],
                   CGRect(origin: .zero, size: collectionGeometry.size).contains(frame) { return }
                withAnimation(reduceMotion ? nil : Brand.Motion.panel) {
                    proxy.scrollTo(newID, anchor: .center)
                }
            }
        }
    }

    private var collectionColumns: [GridItem] {
        switch session.displayMode {
        case .grid:
            [GridItem(.adaptive(minimum: 92, maximum: 104), spacing: 8)]
        case .list:
            [GridItem(.flexible())]
        }
    }

    private var collectionSpacing: CGFloat {
        session.displayMode == .grid ? 8 : 3
    }

    private func trackedCollectionItem(_ item: ShelfItem) -> some View {
        collectionItem(item)
            .id(item.id)
            .background {
                if session.isPresentationReady {
                    GeometryReader { geometry in
                        Color.clear.preference(
                            key: ShelfItemFramePreferenceKey.self,
                            value: [
                                item.id: geometry.frame(
                                    in: .named(itemListCoordinateSpace)
                                ),
                            ]
                        )
                    }
                }
            }
    }

    @ViewBuilder
    private func collectionItem(_ item: ShelfItem) -> some View {
        let isSelected = session.selectedItemIDs.contains(item.id)
        if session.displayMode == .grid {
            ShelfItemTile(
                item: item,
                isSelected: isSelected,
                selectedCount: session.selectedItemIDs.count,
                metadata: fileMetadata[item.path],
                onSelect: { extending, toggling in select(item, extending: extending, toggling: toggling) },
                dragItems: { session.dragItems(startingAt: item.id, in: shelf.items) },
                onPreview: { preview(item) },
                onOpenReader: { openItemInReader(item) },
                onCopy: { copy(item) },
                onShare: { destination in share(item, via: destination) },
                conversionItems: conversionEnabled ? conversionItems(for: item) : [],
                conversionIsRunning: conversion.isRunning,
                onConvert: { action, includeSubfolders in convert(item, action: action, includeSubfolders: includeSubfolders) },
                onRemove: { remove(item) },
                onReveal: { revealInFinder(item) }
            )
            .transition(.opacity)
        } else {
            ShelfItemRow(
                item: item,
                isSelected: isSelected,
                selectedCount: session.selectedItemIDs.count,
                metadata: fileMetadata[item.path],
                onSelect: { extending, toggling in select(item, extending: extending, toggling: toggling) },
                dragItems: { session.dragItems(startingAt: item.id, in: shelf.items) },
                onPreview: { preview(item) },
                onOpenReader: { openItemInReader(item) },
                onCopy: { copy(item) },
                onShare: { destination in share(item, via: destination) },
                conversionItems: conversionEnabled ? conversionItems(for: item) : [],
                conversionIsRunning: conversion.isRunning,
                onConvert: { action, includeSubfolders in convert(item, action: action, includeSubfolders: includeSubfolders) },
                onRemove: { remove(item) },
                onReveal: { revealInFinder(item) }
            )
            .transition(.opacity)
        }
    }

    private func conversionItems(for item: ShelfItem) -> [ShelfItem] {
        session.selectedItemIDs.contains(item.id)
            ? session.selectedItems(in: shelf.items) : [item]
    }

    private func convert(_ item: ShelfItem, action: BasketConversionPreset, includeSubfolders: Bool) {
        let items = conversionItems(for: item)
        session.setSelection(Set(items.map(\.id)), in: shelf.items)
        showsConversion = true
        conversion.start(
            urls: items.map(\.url), preset: action, shelf: shelf, includeSubfolders: includeSubfolders
        )
    }

    private func select(_ item: ShelfItem, extending: Bool, toggling: Bool) {
        session.select(
            item.id,
            in: shelf.items,
            extending: extending,
            toggling: toggling
        )
    }

    private func preview(_ item: ShelfItem) {
        session.select(item.id)
        if BasketTextClipStore.isManaged(item.url) {
            editTextClip(item)
            return
        }
        quickLook(item)
    }

    private func editTextClip(_ item: ShelfItem) {
        guard BasketTextClipStore.isManaged(item.url) else { return }
        _ = session.requestTextEditing(itemID: item.id, in: shelf.items)
    }

    private func beginCreatingTextClip() {
        do {
            let url = try BasketTextClipStore.createDraft()
            guard shelf.add(urls: [url]) == 1, let item = shelf.items.last else {
                _ = BasketTextClipStore.deleteIfManaged(url)
                session.flash("无法加入文本便笺")
                return
            }
            pendingNewTextClipItemID = item.id
            session.select(item.id)
            guard session.requestTextEditing(itemID: item.id, in: shelf.items) else {
                discardPendingNewTextClip()
                session.flash("无法打开文本编辑器")
                return
            }
        } catch {
            session.flash(error.localizedDescription, duration: 3)
        }
    }

    private func copy(_ item: ShelfItem) {
        copyFiles(actionItems(for: item))
    }

    private func share(_ item: ShelfItem, via destination: ShelfShareDestination) {
        shareFiles(actionItems(for: item), destination)
    }

    private func basketShareButton(_ destination: ShelfShareDestination) -> some View {
        Button {
            shareFiles(session.selectedItems(in: shelf.items), destination)
        } label: {
            Label("\(destination.title)所选项目", systemImage: destination.systemImage)
        }
        .disabled(shelf.items.isEmpty || session.selectedItemIDs.isEmpty)
    }

    private func actionItems(for item: ShelfItem) -> [ShelfItem] {
        guard session.selectedItemIDs.contains(item.id) else {
            session.select(item.id)
            return [item]
        }
        return session.selectedItems(in: shelf.items)
    }

    private var marqueeSelectionGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(itemListCoordinateSpace))
            .onChanged(updateMarqueeSelection)
            .onEnded { _ in
                marqueeRect = nil
                marqueeBaseSelection = []
                ignoresMarqueeDrag = false
            }
    }

    private var addFilesFromEmptySpaceGesture: some Gesture {
        SpatialTapGesture(count: 2, coordinateSpace: .named(itemListCoordinateSpace))
            .onEnded { value in
                guard !collectionGeometry.frames.values.contains(where: { $0.contains(value.location) }) else {
                    return
                }
                chooseFiles()
            }
    }

    private func updateMarqueeSelection(_ value: DragGesture.Value) {
        if marqueeRect == nil {
            guard !collectionGeometry.frames.isEmpty else {
                ignoresMarqueeDrag = true
                return
            }
            if collectionGeometry.frames.values.contains(where: { $0.contains(value.startLocation) }) {
                ignoresMarqueeDrag = true
                return
            }
            let modifiers = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
            marqueeBaseSelection = modifiers.contains(.command) || modifiers.contains(.shift)
                ? session.selectedItemIDs
                : []
        }
        guard !ignoresMarqueeDrag else { return }

        let rect = CGRect(
            x: min(value.startLocation.x, value.location.x),
            y: min(value.startLocation.y, value.location.y),
            width: abs(value.location.x - value.startLocation.x),
            height: abs(value.location.y - value.startLocation.y)
        )
        marqueeRect = rect
        let enclosedIDs = ShelfMarqueeSelection.intersectingItemIDs(
            in: rect,
            itemFrames: collectionGeometry.frames
        )
        session.setSelection(marqueeBaseSelection.union(enclosedIDs), in: shelf.items)
    }

    private var emptyState: some View {
        Button(action: chooseFiles) {
            VStack(spacing: 8) {
                Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : "tray.and.arrow.down")
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(isDropTargeted ? Brand.accent : Color.secondary)
                    .symbolEffect(.pulse, isActive: isDropTargeted && !reduceMotion)

                VStack(spacing: 3) {
                    Text(isDropTargeted ? "松开以加入" : "单击或拖入文件，或按 ⌘V 粘贴")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("支持文件与纯文本 · 空格预览")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isDropTargeted ? Color.primary.opacity(0.04) : Color.clear)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isDropTargeted ? Brand.accent.opacity(0.4) : Color.primary.opacity(0.1),
                        style: StrokeStyle(lineWidth: 1, dash: isDropTargeted ? [] : [3.5, 2.5])
                    )
            }
            .padding(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .accessibilityLabel("选择、拖入或粘贴文件与文本加入\(shelf.title)")
    }

    private func toast(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Brand.floatingSurface, in: Capsule(style: .continuous))
            .overlay {
                Capsule(style: .continuous)
                    .stroke(Brand.hairline, lineWidth: 0.8)
            }
            .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
            .allowsHitTesting(false)
    }

    private var footer: some View {
        ZStack {
            if pendingUndo == nil, session.selectedItemIDs.count > 1 {
                selectionFooter
                    .transition(.opacity)
            } else {
                standardFooter
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : Brand.Motion.quick, value: showsSelectionFooter)
        .padding(.horizontal, 10)
        .frame(height: 42)
        .background {
            WindowDragHandle()
                .accessibilityHidden(true)
        }
    }

    private var showsSelectionFooter: Bool {
        pendingUndo == nil && session.selectedItemIDs.count > 1
    }

    private var standardFooter: some View {
        HStack(spacing: 8) {
            if let pendingUndo {
                Text(pendingUndo.message)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .overlay {
                        WindowDragHandle()
                            .accessibilityHidden(true)
                    }
                Button("撤销", action: undoLastRemoval)
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Brand.accent)
            } else if let status = session.statusMessage {
                Text(status)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .transition(.opacity)
                    .overlay {
                        WindowDragHandle()
                            .accessibilityHidden(true)
                    }
            } else {
                Button("清空") {
                    clearBasket()
                }
                .buttonStyle(PanelActionStyle(role: .quiet))
                .disabled(shelf.items.isEmpty)
                .allowsHitTesting(!shelf.items.isEmpty)
            }

            Spacer(minLength: 4)
                .overlay {
                    WindowDragHandle()
                        .accessibilityHidden(true)
                }

            conversionButton

            Button(action: sendCurrentItems) {
                Label(sendButtonTitle, systemImage: sendButtonSymbol)
                    .lineLimit(1)
            }
            .buttonStyle(PanelActionStyle(role: .primary))
            .disabled(!sendEnabled)
            .help(sendButtonHelp)

            Menu {
                if model.sendDefaultBehavior != .immediate {
                    Button("立即发送") {
                        sendCurrentItemsImmediately()
                    }
                    .disabled(!model.isReady)
                    Divider()
                }
                ForEach(ScheduledSendPreset.allCases) { preset in
                    Button(preset.title) {
                        scheduleCurrentItems(afterDelay: preset.rawValue)
                    }
                }
                Divider()
                Button("自定义分钟…") {
                    showsCustomDelayPicker = true
                }
            } label: {
                Image(systemName: "clock")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(shelf.items.isEmpty ? Color.secondary.opacity(0.45) : Brand.accent)
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.05), in: Circle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(shelf.items.isEmpty)
            .help("延时发送当前文件篮")
            .accessibilityLabel("延时发送当前文件篮")
        }
    }

    private var selectionFooter: some View {
        HStack(spacing: 9) {
            Text("已选 \(session.selectedItemIDs.count) 项")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .overlay {
                    WindowDragHandle()
                        .accessibilityHidden(true)
                }

            Spacer(minLength: 2)
                .overlay {
                    WindowDragHandle()
                        .accessibilityHidden(true)
                }

            conversionButton

            Menu {
                selectionShareButton(.airDrop)
                selectionShareButton(.mail)
                selectionShareButton(.messages)
            } label: {
                selectionFooterIcon("square.and.arrow.up")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 28, height: 28)
            .fixedSize()
            .help("分享所选项目")
            .accessibilityLabel("分享所选项目")

            Button {
                copyFiles(session.selectedItems(in: shelf.items))
            } label: {
                selectionFooterIcon("doc.on.doc")
            }
            .buttonStyle(.plain)
            .help("复制所选项目")
            .accessibilityLabel("复制所选项目")

            Button(role: .destructive, action: removeSelectedItems) {
                selectionFooterIcon("trash", color: Brand.danger)
            }
            .buttonStyle(.plain)
            .help("移除所选项目")
            .accessibilityLabel("移除所选项目")

            Button {
                session.select(nil)
            } label: {
                selectionFooterIcon("xmark")
            }
            .buttonStyle(.plain)
            .help("取消选择")
            .accessibilityLabel("取消多选")
        }
    }

    private var shouldActivateShakeConversion: Bool {
        session.isShakeConversionAvailable
            && isConversionDropTargeted
            && conversionEnabled
            && !session.isCollapsed
            && session.presentationMode == .collection
            && !showsConversion
    }

    @ViewBuilder
    private var conversionButton: some View {
        if conversionEnabled || conversion.isRunning {
            Button {
                withAnimation(reduceMotion ? nil : Brand.Motion.panel) {
                    showsConversion.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    if conversion.isRunning {
                        if conversion.progress == nil {
                            InlineActivity(label: "正在转换")
                        }
                        Text(conversion.isScanning || conversion.progress != nil || conversion.isCancelling
                             ? conversion.progressLabel : "转换中")
                            .monospacedDigit()
                    } else {
                        Label("转换", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
            }
            .buttonStyle(PanelActionStyle(role: showsConversion || isConversionDropTargeted ? .tonal : .quiet))
            .help(conversion.isRunning ? "\(conversion.status)；点击查看进度或取消" :
                (session.isShakeConversionAvailable
                    ? "拖着文件在此停留半秒展开转换；松开只加入文件篮"
                    : "转换所选文件；无选择时处理全篮"))
            .accessibilityLabel(conversion.isRunning ? "查看转换进度" : "快捷转换")
            .dropDestination(for: URL.self) { urls, location in
                showsConversion = true
                pointerPresenceChanged(true)
                let handled = handleDrop(urls, location)
                let selected = session.selectURLs(urls, in: shelf.items)
                return handled || selected
            } isTargeted: { targeted in
                isConversionDropTargeted = targeted
                if targeted {
                    conversionDraggedURLs = fileURLs(from: NSPasteboard(name: .drag))
                }
            }
        }
    }

    private func selectionFooterIcon(
        _ systemImage: String,
        color: Color = .secondary
    ) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: 28, height: 28)
            .background(Color.primary.opacity(0.05), in: Circle())
            .contentShape(Circle())
    }

    private func selectionShareButton(_ destination: ShelfShareDestination) -> some View {
        Button {
            shareFiles(session.selectedItems(in: shelf.items), destination)
        } label: {
            Label(destination.title, systemImage: destination.systemImage)
        }
    }

    private var sendEnabled: Bool {
        guard !shelf.items.isEmpty else { return false }
        return model.sendDefaultBehavior == .immediate ? model.isReady : true
    }

    private var sendButtonTitle: String {
        if shelf.items.isEmpty { return "发送" }
        switch model.sendDefaultBehavior {
        case .immediate:
            if !model.isReady { return "未登录" }
            return hasDirectories ? "压缩发送 \(shelf.items.count)" : "发送 \(shelf.items.count)"
        case .askEveryTime:
            return "选择方式 \(shelf.items.count)"
        case .fixedDelay:
            let delay = ScheduledSendDelay.compactTitle(seconds: model.sendDefaultDelaySeconds)
            return "\(delay)后发送"
        }
    }

    private var sendButtonSymbol: String {
        switch model.sendDefaultBehavior {
        case .immediate: hasDirectories ? "archivebox.fill" : "paperplane.fill"
        case .askEveryTime: "clock.badge.questionmark"
        case .fixedDelay: "timer"
        }
    }

    // MARK: - Controls

    private func openSelectedItemInReader() {
        guard let item = session.selectedItem(in: shelf.items) else {
            session.flash("请选择一个项目")
            return
        }
        switch BasketReaderRouter.route(
            for: item.url,
            isManagedText: BasketTextClipStore.isManaged(item.url)
        ) {
        case .reader:
            _ = session.enterReader(itemID: item.id, in: shelf.items)
        case let .failure(error):
            session.flash(readerErrorMessage(error), duration: 2.4)
        }
    }

    private func openItemInReader(_ item: ShelfItem) {
        session.select(item.id)
        switch BasketReaderRouter.route(
            for: item.url,
            isManagedText: BasketTextClipStore.isManaged(item.url)
        ) {
        case .reader:
            _ = session.enterReader(itemID: item.id, in: shelf.items)
        case let .failure(error):
            session.flash(readerErrorMessage(error), duration: 2.4)
        }
    }

    private var readerFocusItems: [ShelfItem] {
        if let item = session.focusedItem(in: shelf.items),
           BasketReaderRouter.isMediaFile(item.url) {
            return shelf.items.filter { BasketReaderRouter.isMediaFile($0.url) }
        }
        return shelf.items
    }

    private func returnToCollection() {
        discardPendingNewTextClip()
        session.returnToCollection(in: shelf.items)
    }

    private func closeReader() {
        if discardPendingNewTextClip() {
            session.returnToCollection(in: shelf.items)
        }
        close()
    }

    private func saveReaderText(_ text: String, item: ShelfItem) -> Bool {
        guard BasketTextClipStore.isManaged(item.url) else { return false }
        do {
            try BasketTextClipStore.update(text: text, at: item.url)
            ShelfItemPresentationCache.invalidateText(for: item.url)
            shelf.itemContentDidChange()
            if pendingNewTextClipItemID == item.id {
                pendingNewTextClipItemID = nil
            }
            session.flash("文本已保存")
            return true
        } catch {
            session.flash(error.localizedDescription, duration: 3)
            return false
        }
    }

    private func cancelNewTextClip(_ item: ShelfItem) {
        guard pendingNewTextClipItemID == item.id else { return }
        discardPendingNewTextClip()
        session.returnToCollection(in: shelf.items)
    }

    @discardableResult
    private func discardPendingNewTextClip() -> Bool {
        guard let itemID = pendingNewTextClipItemID else { return false }
        pendingNewTextClipItemID = nil
        guard let item = shelf.items.first(where: { $0.id == itemID }) else { return true }
        shelf.remove(id: itemID)
        _ = BasketTextClipStore.deleteIfManaged(item.url)
        return true
    }

    private func createEditableTextCopy(_ text: String) {
        do {
            let url = try BasketTextClipStore.create(text: text)
            guard shelf.add(urls: [url]) == 1, let item = shelf.items.last else {
                _ = BasketTextClipStore.deleteIfManaged(url)
                session.flash("无法创建文本副本")
                return
            }
            _ = session.enterReader(itemID: item.id, in: shelf.items)
            session.flash("已创建可编辑副本")
        } catch {
            session.flash(error.localizedDescription, duration: 3)
        }
    }

    private func toggleReminderTodo(_ item: ShelfItem, lineIndex: Int) -> String? {
        guard BasketTextClipStore.isManaged(item.url) else {
            session.flash("外部文本为只读")
            return nil
        }
        do {
            let currentText = try BasketTextClipStore.readText(at: item.url)
            let updatedText = BasketTextFormatting.toggleTodo(
                currentText,
                lineIndex: lineIndex,
                moveCompletedToEnd: true
            )
            guard updatedText != currentText else { return nil }
            try BasketTextClipStore.update(text: updatedText, at: item.url)
            ShelfItemPresentationCache.invalidateText(for: item.url)
            shelf.itemContentDidChange()
            return updatedText
        } catch {
            session.flash(error.localizedDescription, duration: 3)
            return nil
        }
    }

    private func sendReminderItem(_ item: ShelfItem) {
        guard model.isReady else {
            session.flash("请先在主面板登录微信")
            return
        }
        if model.send(urls: [item.url]) {
            session.flash("已加入发送队列")
        }
    }

    private func readerErrorMessage(_ error: BasketReaderRoutingError) -> String {
        switch error {
        case .nonFileURL: "只支持本地文件"
        case .missingPath: "文件已被移动或删除"
        case .symbolicLink: "不支持符号链接"
        case .unsupportedItem: "该项目暂不支持阅读"
        }
    }

    private func clearBasket() {
        let previousItems = shelf.items
        guard !previousItems.isEmpty else { return }
        beginUndo(
            items: previousItems,
            originalIndexes: Array(previousItems.indices),
            message: "已清空"
        )
        shelf.clear()
        session.select(nil)
    }

    private var hasDirectories: Bool {
        shelf.items.contains(where: \.isDirectory)
    }

    private var sendButtonHelp: String {
        switch model.sendDefaultBehavior {
        case .immediate:
            guard model.isReady else { return "请先登录微信" }
            return hasDirectories ? "文件夹将打包为 ZIP 后发送" : "立即发送当前文件篮内全部文件"
        case .askEveryTime:
            return "选择立即发送或延时发送"
        case .fixedDelay:
            return "按设置中的固定延时建立发送计划"
        }
    }

    private func sendCurrentItems() {
        switch model.sendDefaultBehavior {
        case .immediate:
            sendCurrentItemsImmediately()
        case .askEveryTime:
            showsTimingPicker = true
        case .fixedDelay:
            scheduleCurrentItems(afterDelay: model.sendDefaultDelaySeconds)
        }
    }

    private func sendCurrentItemsImmediately() {
        if hasDirectories {
            presentZIPNaming()
        } else {
            sendAll()
        }
    }

    private func scheduleCurrentItems(afterDelay seconds: Int) {
        if hasDirectories {
            presentZIPNaming(delaySeconds: seconds)
        } else {
            scheduleAll(seconds)
        }
    }

    private func presentZIPNaming(delaySeconds: Int? = nil) {
        pendingZIPScheduleDelaySeconds = delaySeconds
        zipName = "\(shelf.title).zip"
        showsZIPNaming = true
    }

    private var scheduledItemDescription: String {
        "\(shelf.title) · \(shelf.items.count) 个项目"
    }

    private var zipAlertTitle: String {
        pendingZIPScheduleDelaySeconds == nil ? "压缩并发送" : "压缩并加入待发送"
    }

    private var zipConfirmationTitle: String {
        pendingZIPScheduleDelaySeconds == nil ? "压缩并发送" : "压缩并加入待发送"
    }

    private var zipAlertMessage: String {
        if let delaySeconds = pendingZIPScheduleDelaySeconds {
            let delay = ScheduledSendDelay.compactTitle(seconds: delaySeconds)
            return "将先创建 ZIP，再于 \(delay)后发送；名称不能包含 / 或 :。"
        }
        return "确认后立即压缩并发送；名称不能包含 / 或 :，也不会清空当前文件篮。"
    }

    private func chromeButton(
        _ title: String,
        systemImage: String,
        emphasized: Bool = false,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
        }
        .buttonStyle(PanelActionStyle(role: emphasized ? .tonal : .quiet, iconOnly: true))
        .disabled(!enabled)
        .help(title)
        .accessibilityLabel(title)
    }

    private func remove(_ item: ShelfItem) {
        let items = shelf.items
        let index = items.firstIndex(where: { $0.id == item.id }) ?? 0
        let wasOnlySelection = session.selectedItemIDs == [item.id]
        beginUndo(items: [item], originalIndexes: [index], message: "已移除 1 项")
        shelf.remove(id: item.id)
        let remaining = shelf.items
        if wasOnlySelection, !remaining.isEmpty {
            session.select(remaining[min(index, remaining.count - 1)].id)
        } else {
            session.ensureSelection(in: remaining)
        }
    }

    private func removeSelectedItems() {
        let selectedIDs = session.selectedItemIDs
        guard !selectedIDs.isEmpty else { return }
        let previousItems = shelf.items
        let removedEntries = previousItems.enumerated().filter { selectedIDs.contains($0.element.id) }
        beginUndo(
            items: removedEntries.map(\.element),
            originalIndexes: removedEntries.map(\.offset),
            message: "已移除 \(removedEntries.count) 项"
        )
        shelf.remove(ids: selectedIDs)
        session.ensureSelection(in: shelf.items)
    }

    private func undoLastRemoval() {
        guard let pendingUndo else { return }
        session.clearPendingRemoval()
        shelf.restore(items: pendingUndo.items, at: pendingUndo.originalIndexes)
        session.ensureSelection(in: shelf.items)
        self.pendingUndo = nil
        undoAvailabilityChanged(false)
        session.flash("已恢复")
    }

    private func beginUndo(items: [ShelfItem], originalIndexes: [Int], message: String) {
        guard !items.isEmpty, items.count == originalIndexes.count else { return }
        finalizePendingUndo()
        undoAvailabilityChanged(true)
        session.markPendingRemoval(urls: items.map(\.url))
        pendingUndo = ShelfUndoAction(
            items: items,
            originalIndexes: originalIndexes,
            message: message
        )
    }

    private func finalizePendingUndo() {
        let urls = session.consumePendingRemovalURLs()
        guard !urls.isEmpty else { return }
        let retainedPaths = Set(shelf.items.map(\.path))
        for url in urls where !retainedPaths.contains(url.standardizedFileURL.path) {
            model.cleanupManagedBasketArtifactIfUnreferenced(url)
        }
    }

    private func setDropTargeted(_ targeted: Bool) {
        if targeted {
            conversionDraggedURLs = fileURLs(from: NSPasteboard(name: .drag))
        }
        withAnimation(reduceMotion ? nil : Brand.Motion.page) {
            isDropTargeted = targeted
        }
    }

    private var chromeTransition: AnyTransition {
        .opacity
    }

    private var toastTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .opacity.combined(with: .scale(scale: 0.98, anchor: .bottom))
    }

    @discardableResult
    private func handleDrop(_ urls: [URL], _: CGPoint) -> Bool {
        let supportedItems = urls.filter(ShelfModel.isSupportedItem)
        let added = shelf.add(urls: supportedItems)
        if added > 0 {
            if session.isCollapsed {
                toggleCollapsed()
            }
            if let last = shelf.items.last {
                session.select(last.id)
            }
            session.flash(added == 1 ? "已加入 1 个" : "已加入 \(added) 个")
            return true
        }
        if !supportedItems.isEmpty {
            session.flash("已在文件篮中")
        } else if !urls.isEmpty {
            session.flash("不支持此项目或符号链接")
        }
        return false
    }
}

private struct FileBasketAppearanceEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var shelf: ShelfModel
    @State private var title: String
    @State private var color: FileBasketColor
    @State private var backgroundOpacity: Double

    init(shelf: ShelfModel) {
        self.shelf = shelf
        _title = State(initialValue: shelf.title)
        _color = State(initialValue: shelf.color)
        _backgroundOpacity = State(initialValue: shelf.backgroundOpacity)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("名称与外观")
                .font(.system(size: 15, weight: .semibold))

            VStack(alignment: .leading, spacing: 6) {
                Text("名称")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("文件篮名称", text: $title)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("颜色")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                HStack(spacing: 11) {
                    ForEach(FileBasketColor.allCases) { option in
                        Button {
                            color = option
                        } label: {
                            Circle()
                                .fill(option.color.opacity(option == .graphite ? 0.7 : 0.9))
                                .frame(width: 24, height: 24)
                                .overlay {
                                    if color == option {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .help(option.title)
                        .accessibilityLabel(option.title)
                        .accessibilityAddTraits(color == option ? .isSelected : [])
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("背景色浓度")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Int(backgroundOpacity * 100))%")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Slider(value: $backgroundOpacity, in: 0.55...1, step: 0.05)
            }

            HStack {
                Spacer()
                Button("取消", role: .cancel) {
                    dismiss()
                }
                Button("保存") {
                    shelf.rename(to: title)
                    shelf.setAppearance(color: color, backgroundOpacity: backgroundOpacity)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(normalizedTitle.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 320)
    }

    private var normalizedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// Gesture hit-testing data, not rendered state. Scrolling must not rebuild the
// entire basket merely because the rows' viewport coordinates changed.
private final class ShelfCollectionGeometry {
    var frames: [UUID: CGRect] = [:]
    var size: CGSize = .zero
}

private struct ShelfFileMetadata: Sendable {
    let kind: ShelfItemKind?
    let byteCount: Int64

    static func read(url: URL) -> Self {
        let kind = ShelfItem.kind(for: url)
        let bytes = kind == .file ? (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 : 0
        return Self(kind: kind, byteCount: Int64(bytes))
    }

    func isTextDocument(url: URL) -> Bool {
        kind == .file && ["txt", "md", "markdown"].contains(url.pathExtension.lowercased())
    }
}

private struct ShelfItemFramePreferenceKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]

    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

private struct ShelfRootHeightPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct ConversionBarHeightPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct ShelfPressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var scale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .opacity(configuration.isPressed ? 0.72 : 1)
            .animation(
                reduceMotion ? nil : Brand.Motion.quick,
                value: configuration.isPressed
            )
    }
}

// MARK: - Grid Item

private struct ShelfItemTile: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: ShelfItem
    let isSelected: Bool
    let selectedCount: Int
    let metadata: ShelfFileMetadata?
    let onSelect: (_ extending: Bool, _ toggling: Bool) -> Void
    let dragItems: () -> [ShelfItem]
    let onPreview: () -> Void
    let onOpenReader: () -> Void
    let onCopy: () -> Void
    let onShare: (ShelfShareDestination) -> Void
    let conversionItems: [ShelfItem]
    let conversionIsRunning: Bool
    let onConvert: (BasketConversionPreset, Bool) -> Void
    let onRemove: () -> Void
    let onReveal: () -> Void

    @State private var isHovered = false
    @StateObject private var dragSource = ShelfItemDragSource()

    var body: some View {
        interactiveTile
            .help("\(item.path)\n方向键选择 · 拖出项目 · \(previewMenuTitle) · ⌘C 复制")
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(item.fileName)，\(detailText)")
            .accessibilityValue(accessibilitySelectionValue)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityAction(named: previewMenuTitle, onPreview)
            .accessibilityAction(named: "展开阅读", onOpenReader)
            .accessibilityAction(named: "复制项目", onCopy)
            .accessibilityAction(named: "隔空投送") { onShare(.airDrop) }
            .accessibilityAction(named: "在 Finder 中显示", onReveal)
            .accessibilityAction(named: "移除", onRemove)
    }

    private var interactiveTile: some View {
        tileContent
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .onHover { isHovered = $0 }
            .background {
                ShelfItemDragSourceAnchor(source: dragSource)
                    .allowsHitTesting(false)
            }
            .simultaneousGesture(selectionGesture)
            .simultaneousGesture(previewGesture)
            .simultaneousGesture(dragGesture)
            .contextMenu {
                Button(copyMenuTitle, action: onCopy)
                Button(previewMenuTitle, action: onPreview)
                Button("展开阅读", action: onOpenReader)
                Button("在 Finder 中显示", action: onReveal)
                BasketConversionMenu(items: conversionItems, isRunning: conversionIsRunning, start: onConvert)
                Divider()
                shareButtons
                Divider()
                Button("移除", role: .destructive, action: onRemove)
            }
    }

    @ViewBuilder
    private var shareButtons: some View {
        Button { onShare(.airDrop) } label: {
            Label("隔空投送", systemImage: "airdrop")
        }
        Button { onShare(.mail) } label: {
            Label("邮件", systemImage: "envelope")
        }
        Button { onShare(.messages) } label: {
            Label("信息", systemImage: "message")
        }
    }

    private var tileContent: some View {
        VStack(spacing: 6) {
            Group {
                if metadata?.isTextDocument(url: item.url) == true {
                    ShelfTextDocumentPreview(url: item.url, width: 84, height: 62, cornerRadius: 7)
                } else {
                    FileThumbnailView(
                        url: item.url,
                        width: 84,
                        height: 62,
                        cornerRadius: 7
                    )
                }
            }
            .overlay(alignment: .topTrailing) {
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color.white, Brand.controlAccent)
                        .font(.system(size: 15, weight: .semibold))
                        .padding(4)
                        .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                        .transition(.opacity)
                }
            }

            Text(item.fileName)
                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity)

            Text(detailText)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(7)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(backgroundColor)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(
                    isSelected ? Brand.controlAccent.opacity(0.58) : Color.primary.opacity(0.035),
                    lineWidth: isSelected ? 1.2 : 0.8
                )
        }
        .animation(reduceMotion ? nil : Brand.Motion.hover, value: isHovered)
        .animation(reduceMotion ? nil : Brand.Motion.quick, value: isSelected)
    }

    private var selectionGesture: some Gesture {
        TapGesture().onEnded {
            let modifiers = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
            onSelect(modifiers.contains(.shift), modifiers.contains(.command))
        }
    }

    private var previewGesture: some Gesture {
        TapGesture(count: 2).onEnded(onPreview)
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { _ in dragSource.beginDragging(items: dragItems()) }
            .onEnded { _ in dragSource.endGesture() }
    }

    private var copyMenuTitle: String {
        selectedCount > 1 && isSelected ? "复制所选 \(selectedCount) 个项目" : "复制项目"
    }

    private var previewMenuTitle: String {
        BasketTextClipStore.isManaged(item.url) ? "编辑文本" : "快速预览"
    }

    private var accessibilitySelectionValue: String {
        guard isSelected else { return "" }
        return selectedCount > 1 ? "已选中，共 \(selectedCount) 个项目" : "已选中"
    }

    private var backgroundColor: Color {
        if isSelected { return Brand.controlAccent.opacity(0.1) }
        if isHovered { return Color.primary.opacity(0.035) }
        return Color.primary.opacity(0.012)
    }

    private var detailText: String {
        if metadata?.isTextDocument(url: item.url) == true {
            return BasketTextClipStore.isManaged(item.url) ? "文本便笺" : "文本文件"
        }
        guard let metadata else { return "" }
        return switch metadata.kind {
        case .folder: "文件夹"
        case .package: "包"
        case .file: formatBytes(metadata.byteCount)
        case nil: "不可用"
        }
    }
}

// MARK: - Row

private struct ShelfItemRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: ShelfItem
    let isSelected: Bool
    let selectedCount: Int
    let metadata: ShelfFileMetadata?
    let onSelect: (_ extending: Bool, _ toggling: Bool) -> Void
    let dragItems: () -> [ShelfItem]
    let onPreview: () -> Void
    let onOpenReader: () -> Void
    let onCopy: () -> Void
    let onShare: (ShelfShareDestination) -> Void
    let conversionItems: [ShelfItem]
    let conversionIsRunning: Bool
    let onConvert: (BasketConversionPreset, Bool) -> Void
    let onRemove: () -> Void
    let onReveal: () -> Void

    @State private var isHovered = false
    @StateObject private var dragSource = ShelfItemDragSource()

    var body: some View {
        rowContent
            .help("\(item.path)\n方向键选择 · 拖出项目 · ⌘C 复制 · 空格预览 · ⌫ 移除")
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(item.fileName)，\(detailText)")
            .accessibilityValue(
                isSelected
                    ? (selectedCount > 1 ? "已选中，共 \(selectedCount) 个项目" : "已选中")
                    : ""
            )
            .accessibilityHint("可快速预览、在 Finder 中显示、移除或拖出到其他应用")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityAction(named: previewMenuTitle, onPreview)
            .accessibilityAction(named: "展开阅读", onOpenReader)
            .accessibilityAction(named: "复制项目", onCopy)
            .accessibilityAction(named: "隔空投送") { onShare(.airDrop) }
            .accessibilityAction(named: "在 Finder 中显示", onReveal)
            .accessibilityAction(named: "移除", onRemove)
    }

    private var rowContent: some View {
        HStack(spacing: 6) {
            draggableContent
        }
        .overlay(alignment: .trailing) {
            if isHovered {
                rowActions
                    .padding(.leading, 10)
                    .padding(.vertical, 2)
                    .background(Brand.floatingSurface, in: Capsule(style: .continuous))
                    .padding(.trailing, 4)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : Brand.Motion.hover, value: isHovered)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(backgroundColor)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(
                    isSelected ? Brand.controlAccent.opacity(0.42) : Color.clear,
                    lineWidth: 1
                )
        }
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onHover { isHovered = $0 }
        .contextMenu {
            Button(selectedCount > 1 && isSelected ? "复制所选 \(selectedCount) 个项目" : "复制项目", action: onCopy)
            Button(previewMenuTitle, action: onPreview)
            Button("展开阅读", action: onOpenReader)
            Button("在 Finder 中显示", action: onReveal)
            BasketConversionMenu(items: conversionItems, isRunning: conversionIsRunning, start: onConvert)
            Divider()
            shareButtons
            Divider()
            Button("移除", role: .destructive, action: onRemove)
        }
    }

    @ViewBuilder
    private var shareButtons: some View {
        Button { onShare(.airDrop) } label: {
            Label("隔空投送", systemImage: "airdrop")
        }
        Button { onShare(.mail) } label: {
            Label("邮件", systemImage: "envelope")
        }
        Button { onShare(.messages) } label: {
            Label("信息", systemImage: "message")
        }
    }

    private var draggableContent: some View {
        HStack(spacing: 10) {
            Group {
                if metadata?.isTextDocument(url: item.url) == true {
                    ShelfTextDocumentPreview(url: item.url, width: 36, height: 36, cornerRadius: 6, compact: true)
                } else {
                    FileThumbnailView(
                        url: item.url,
                        width: 36,
                        height: 36,
                        cornerRadius: 6
                    )
                }
            }

            Text(item.fileName)
                .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 8)

            Text(detailText)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .opacity(isHovered ? 0 : 1)
                .animation(reduceMotion ? nil : Brand.Motion.hover, value: isHovered)
        }
        .contentShape(Rectangle())
        .background {
            ShelfItemDragSourceAnchor(source: dragSource)
                .allowsHitTesting(false)
        }
        .simultaneousGesture(
            TapGesture().onEnded {
                let modifiers = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
                onSelect(modifiers.contains(.shift), modifiers.contains(.command))
            }
        )
        .simultaneousGesture(
            TapGesture(count: 2).onEnded(onPreview)
        )
        .simultaneousGesture(
            DragGesture(minimumDistance: 4)
                .onChanged { _ in dragSource.beginDragging(items: dragItems()) }
                .onEnded { _ in dragSource.endGesture() }
        )
    }

    private var backgroundColor: Color {
        if isSelected { return Brand.controlAccent.opacity(0.11) }
        if isHovered { return Color.primary.opacity(0.04) }
        return .clear
    }

    private var detailText: String {
        if metadata?.isTextDocument(url: item.url) == true {
            return BasketTextClipStore.isManaged(item.url) ? "文本便笺" : "文本文件"
        }
        guard let metadata else { return "" }
        return switch metadata.kind {
        case .folder: "文件夹"
        case .package: "包"
        case .file: formatBytes(metadata.byteCount)
        case nil: "不可用"
        }
    }

    private var previewMenuTitle: String {
        BasketTextClipStore.isManaged(item.url) ? "编辑文本" : "快速预览"
    }

    private func rowAction(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(ShelfPressButtonStyle())
        .help(title)
        .accessibilityLabel(title)
    }

    private var rowActions: some View {
        HStack(spacing: 2) {
            rowAction("展开阅读", systemImage: "arrow.up.left.and.arrow.down.right", action: onOpenReader)
            rowAction(
                previewMenuTitle,
                systemImage: BasketTextClipStore.isManaged(item.url) ? "pencil" : "eye",
                action: onPreview
            )
            rowAction("复制项目", systemImage: "doc.on.doc", action: onCopy)
            rowAction("移除", systemImage: "xmark", action: onRemove)
        }
    }
}

@MainActor
private final class ShelfItemDragSource: NSObject, ObservableObject, NSDraggingSource {
    weak var sourceView: NSView?
    private weak var draggingSession: NSDraggingSession?
    private var temporaryCopies: [URL] = []
    private var preparationTask: Task<Void, Never>?
    private var didAttemptPreparation = false
    private var latestDragEvent: NSEvent?

    func beginDragging(items: [ShelfItem]) {
        guard let event = NSApp.currentEvent, event.type == .leftMouseDragged else { return }
        latestDragEvent = event
        guard draggingSession == nil, preparationTask == nil, !didAttemptPreparation,
              !items.isEmpty, let sourceView
        else { return }
        didAttemptPreparation = true
        let urls = items.map(\.url)
        preparationTask = Task {
            defer { preparationTask = nil }
            do {
                let worker = Task.detached(priority: .userInitiated) {
                    try FileExportURLs.prepare(urls)
                }
                let exportURLs = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                temporaryCopies = zip(urls, exportURLs).compactMap { original, exported in
                    original == exported ? nil : exported
                }
                guard !Task.isCancelled, didAttemptPreparation,
                      NSEvent.pressedMouseButtons & 1 != 0,
                      sourceView.window != nil, let event = latestDragEvent else {
                    let copies = temporaryCopies
                    temporaryCopies = []
                    do {
                        try await Task.detached(priority: .utility) {
                            try FileExportURLs.removeCopies(for: copies)
                        }.value
                    } catch {
                        NSApp.presentError(error)
                    }
                    return
                }
                startDragging(items: items, exportURLs: exportURLs, sourceView: sourceView, event: event)
            } catch {
                guard !Task.isCancelled else { return }
                let alert = NSAlert(error: error)
                alert.messageText = "无法准备拖出的文件"
                alert.informativeText = "无法读取或复制来源文件。请先从原应用将文件保存到普通文件夹，再加入文件篮。\n\n\(error.localizedDescription)"
                if let window = sourceView.window {
                    alert.beginSheetModal(for: window, completionHandler: nil)
                } else {
                    alert.runModal()
                }
            }
        }
    }

    func endGesture() {
        didAttemptPreparation = false
        latestDragEvent = nil
        preparationTask?.cancel()
    }

    private func startDragging(items: [ShelfItem], exportURLs: [URL], sourceView: NSView, event: NSEvent) {
        let cursor = sourceView.convert(event.locationInWindow, from: nil)
        let draggingItems = items.enumerated().map { index, item in
            let draggingItem = NSDraggingItem(pasteboardWriter: exportURLs[index] as NSURL)
            let image = NSWorkspace.shared.icon(forFile: item.path)
            image.size = NSSize(width: 32, height: 32)
            let offset = CGFloat(min(index, 4)) * 3
            draggingItem.setDraggingFrame(
                NSRect(x: cursor.x - 16 + offset, y: cursor.y - 16 - offset, width: 32, height: 32),
                contents: image
            )
            return draggingItem
        }
        FileExportURLs.activeDragURLs = exportURLs
        draggingSession = sourceView.beginDraggingSession(
            with: draggingItems,
            event: event,
            source: self
        )
    }

    func draggingSession(
        _: NSDraggingSession,
        sourceOperationMaskFor _: NSDraggingContext
    ) -> NSDragOperation {
        .copy
    }

    func draggingSession(
        _: NSDraggingSession,
        endedAt _: NSPoint,
        operation: NSDragOperation
    ) {
        draggingSession = nil
        endGesture()
        let urls = temporaryCopies
        temporaryCopies = []
        FileExportURLs.activeDragURLs = []
        if operation.isEmpty {
            Task {
                do {
                    try await Task.detached(priority: .utility) {
                        try FileExportURLs.removeCopies(for: urls)
                    }.value
                } catch {
                    NSApp.presentError(error)
                }
            }
        }
    }
}

struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        WindowDragView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class WindowDragView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
}

private struct ShelfItemDragSourceAnchor: NSViewRepresentable {
    let source: ShelfItemDragSource

    func makeNSView(context _: Context) -> NSView {
        let view = NSView()
        source.sourceView = view
        return view
    }

    func updateNSView(_ view: NSView, context _: Context) {
        source.sourceView = view
    }
}

struct FilePreviewHitTarget<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let preview: () -> Void
    @ViewBuilder var content: () -> Content
    @State private var isHovered = false

    var body: some View {
        content()
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.black.opacity(isHovered ? 0.28 : 0))
                if isHovered {
                    Image(systemName: "eye.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .scaleEffect(!reduceMotion && isHovered ? 1.04 : 1)
            .animation(reduceMotion ? nil : Brand.Motion.quick, value: isHovered)
            .onHover { isHovered = $0 }
            .onTapGesture(perform: preview)
            .help("预览")
    }
}

private struct ShelfTextDocumentPreview: View {
    let url: URL
    let width: CGFloat
    let height: CGFloat
    let cornerRadius: CGFloat
    var compact = false

    @State private var textGeneration = 0
    @State private var previewText = "文本"

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color.primary.opacity(0.055))
            Text(previewText)
                .font(.system(size: compact ? 5.5 : 8.5, weight: .medium, design: .rounded))
                .foregroundStyle(Color.primary.opacity(0.72))
                .lineSpacing(compact ? 0 : 1.5)
                .lineLimit(compact ? 5 : 4)
                .multilineTextAlignment(.leading)
                .padding(compact ? 4 : 7)
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(Color.primary.opacity(0.075), lineWidth: 0.7)
        }
        .task(id: textGeneration) {
            let text = await ShelfItemPresentationCache.text(
                for: url,
                maxCharacters: compact ? 80 : 220
            )
            guard !Task.isCancelled else { return }
            previewText = text
        }
        .onReceive(NotificationCenter.default.publisher(for: ShelfItemPresentationCache.textInvalidationNotification)) { notification in
            guard let path = notification.object as? String,
                  path == url.standardizedFileURL.path
            else { return }
            textGeneration += 1
        }
        .accessibilityHidden(true)
    }
}

struct FileThumbnailView: View {
    let url: URL
    var fileName: String? = nil
    let width: CGFloat
    let height: CGFloat
    let cornerRadius: CGFloat
    var policy: FilePreviewPolicy = .always

    @State private var thumbnail: NSImage?

    private var kind: FilePreviewKind {
        FilePreviewKind(fileName: fileName ?? url.lastPathComponent)
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color.primary.opacity(0.045))

            if let thumbnail, kind.hasVisualContent {
                Image(nsImage: thumbnail)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: width, height: height)
                    .clipped()
            } else if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .padding(3)
            } else if policy == .always {
                FilePreviewIcon(url: url, size: min(width, height) * 0.56)
            } else {
                Image(systemName: kind.symbol)
                    .font(.system(size: min(width, height) * 0.42, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 0.7)
        }
        .task(id: cacheKey) {
            let key = cacheKey
            if let cached = ShelfItemPresentationCache.thumbnail(forKey: key) {
                thumbnail = cached
                return
            }
            thumbnail = nil
            guard policy == .always || kind.hasVisualContent,
                  !ShelfItemPresentationCache.hasRecentThumbnailMiss(forKey: key)
            else { return }
            // History often references files moved off disk or on a sleeping
            // external volume. Never probe filesystem existence on the UI thread.
            let path = url.path
            let check = Task.detached(priority: .utility) {
                !Task.isCancelled && FileManager.default.fileExists(atPath: path)
            }
            let exists = await withTaskCancellationHandler {
                await check.value
            } onCancel: {
                check.cancel()
            }
            guard !Task.isCancelled else { return }
            guard exists else {
                ShelfItemPresentationCache.storeThumbnailMiss(forKey: key)
                return
            }
            await loadThumbnail(forKey: key)
        }
        .accessibilityHidden(true)
    }

    private var cacheKey: String {
        ShelfItemPresentationCache.thumbnailKey(
            for: url,
            width: width,
            height: height
        ) + "#\(policy == .visualContentOnly ? "visual" : "always")"
    }

    @MainActor
    private func loadThumbnail(forKey key: String) async {
        if let cached = ShelfItemPresentationCache.thumbnail(forKey: key) {
            thumbnail = cached
            return
        }
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: width, height: height),
            scale: NSScreen.main?.backingScaleFactor ?? 2,
            representationTypes: .thumbnail
        )
        let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
        guard !Task.isCancelled else { return }
        guard let representation else {
            ShelfItemPresentationCache.storeThumbnailMiss(forKey: key)
            return
        }
        let image = representation.nsImage
        ShelfItemPresentationCache.storeThumbnail(image, forKey: key)
        thumbnail = image
    }
}

private struct FilePreviewIcon: View {
    let url: URL
    var size: CGFloat = 24

    var body: some View {
        Image(nsImage: icon)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private var icon: NSImage {
        ShelfItemPresentationCache.icon(for: url, size: size)
    }
}

@MainActor
private enum ShelfItemPresentationCache {
    static let textInvalidationNotification = Notification.Name("WeClawSend.shelfTextInvalidated")

    private final class TextInvalidationToken {}

    private static let icons = NSCache<NSString, NSImage>()
    private static let thumbnails = NSCache<NSString, NSImage>()
    private static let thumbnailMisses: NSCache<NSString, NSDate> = {
        let cache = NSCache<NSString, NSDate>()
        cache.countLimit = 256
        return cache
    }()
    private static let texts = NSCache<NSString, NSString>()
    private static let textInvalidationTokens = NSCache<NSString, TextInvalidationToken>()

    static func icon(for url: URL, size: CGFloat) -> NSImage {
        // A type icon is available without touching the file's volume.
        let type = UTType(filenameExtension: url.pathExtension) ?? .item
        let key = "\(type.identifier)#\(size)" as NSString
        if let cached = icons.object(forKey: key) {
            return cached
        }
        let image = NSWorkspace.shared.icon(for: type)
        image.size = NSSize(width: size, height: size)
        icons.setObject(image, forKey: key)
        return image
    }

    static func thumbnailKey(
        for url: URL,
        width: CGFloat,
        height: CGFloat
    ) -> String {
        "\(url.path)#\(Int(width.rounded()))x\(Int(height.rounded()))"
    }

    static func thumbnail(forKey key: String) -> NSImage? {
        thumbnails.object(forKey: key as NSString)
    }

    static func hasRecentThumbnailMiss(forKey key: String) -> Bool {
        guard let expiry = thumbnailMisses.object(forKey: key as NSString) else { return false }
        return expiry.timeIntervalSinceNow > 0
    }

    static func storeThumbnailMiss(forKey key: String) {
        thumbnailMisses.setObject(Date(timeIntervalSinceNow: 15) as NSDate, forKey: key as NSString)
    }

    static func storeThumbnail(_ image: NSImage, forKey key: String) {
        thumbnails.setObject(image, forKey: key as NSString)
    }

    static func text(for url: URL, maxCharacters: Int) async -> String {
        guard maxCharacters > 0 else { return "文本" }
        let key = url.standardizedFileURL.path as NSString
        if let cached = texts.object(forKey: key) {
            return String((cached as String).prefix(maxCharacters))
        }
        let token = textInvalidationTokens.object(forKey: key) ?? {
            let token = TextInvalidationToken()
            textInvalidationTokens.setObject(token, forKey: key)
            return token
        }()
        let text = await Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]),
                  data.count <= BasketTextClipStore.maximumTextBytes,
                  let text = String(data: data, encoding: .utf8)
            else { return nil as String? }
            return text
        }.value
        guard !Task.isCancelled, let text else { return "文本" }
        guard textInvalidationTokens.object(forKey: key) === token else { return "文本" }
        texts.setObject(text as NSString, forKey: key)
        return String(text.prefix(maxCharacters))
    }

    static func invalidateText(for url: URL) {
        let path = url.standardizedFileURL.path
        texts.removeObject(forKey: path as NSString)
        textInvalidationTokens.removeObject(forKey: path as NSString)
        NotificationCenter.default.post(name: textInvalidationNotification, object: path)
    }
}
