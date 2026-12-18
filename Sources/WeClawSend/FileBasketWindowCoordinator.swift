import AppKit
import OSLog

@MainActor
final class FileBasketWindowCoordinator {
    private static let logger = Logger(subsystem: Brand.bundleID, category: "FileBasket")

    private let model: AppModel
    private let chooseFiles: (UUID) -> Void
    private let sendAll: (UUID) -> FileBasketSendResult
    private var controllers: [UUID: ShelfWindowController] = [:]

    init(
        model: AppModel,
        chooseFiles: @escaping (UUID) -> Void,
        sendAll: @escaping (UUID) -> FileBasketSendResult
    ) {
        self.model = model
        self.chooseFiles = chooseFiles
        self.sendAll = sendAll
    }

    @discardableResult
    func createBasket(near point: CGPoint? = nil) -> UUID {
        createBasket(near: point, cascades: true, appearance: .standard)
    }

    @discardableResult
    func createShakeBasket(near point: CGPoint) -> UUID {
        createBasket(near: point, cascades: false, appearance: .shake)
    }

    private func createBasket(
        near point: CGPoint?,
        cascades: Bool,
        appearance: ShelfWindowAppearance
    ) -> UUID {
        let basket = model.fileBaskets.createBasket(temporary: appearance == .shake)
        let cascadeIndex = cascades ? (model.fileBaskets.baskets.count - 1) % 6 : 0
        let cascadedPoint = point.map {
            CGPoint(
                x: $0.x + CGFloat(cascadeIndex * 18),
                y: $0.y - CGFloat(cascadeIndex * 18)
            )
        }
        controller(for: basket).show(
            near: cascadedPoint,
            expanded: true,
            appearance: appearance
        )
        Self.logger.info("文件篮已创建，总数：\(self.model.fileBaskets.baskets.count, privacy: .public)")
        return basket.id
    }

    func show(id: UUID, near point: CGPoint? = nil, expanded: Bool = false) {
        guard let basket = model.fileBaskets.basket(id: id) else { return }
        controller(for: basket).show(
            near: point,
            expanded: expanded,
            appearance: .standard
        )
    }

    func showIncomingAPIItem(in id: UUID) {
        guard let basket = model.fileBaskets.basket(id: id) else { return }
        controller(for: basket).showIncomingAPIItem()
        model.fileBaskets.markRecent(id: id)
    }

    func discardHiddenEmptyBaskets() {
        let visibleIDs = Set(controllers.compactMap { id, controller in
            controller.isVisible ? id : nil
        })
        let ids = model.fileBaskets.disposableBasketIDs(excluding: visibleIDs.union(routedBasketIDs))
        guard !ids.isEmpty else { return }
        for id in ids {
            discardController(id: id)
        }
        // Pristine drafts carry no files. Do not use the file-cleanup deletion path.
        model.fileBaskets.removeBaskets(ids: ids)
    }

    private var routedBasketIDs: Set<UUID> {
        Set(model.folderWatchStore.rules.flatMap { rule in rule.routes.compactMap(\.basketID) })
    }

    func showAll() {
        discardHiddenEmptyBaskets()
        for basket in model.fileBaskets.baskets {
            controller(for: basket).show()
        }
    }

    func closeAll() {
        let visibleIDs = controllers.compactMap { id, controller in
            controller.isVisible ? id : nil
        }
        visibleIDs.forEach(close)
    }

    func close(id: UUID) {
        guard let basket = model.fileBaskets.basket(id: id) else { return }
        let isVisible = controllers[id]?.isVisible == true
        Self.logger.info(
            "请求关闭文件篮，可见：\(isVisible, privacy: .public)，为空：\(basket.items.isEmpty, privacy: .public)"
        )
        let completion: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            self.completeClose(id: id)
        }
        if let controller = controllers[id], controller.isVisible {
            controller.dismiss(completion: completion)
        } else {
            completion()
        }
    }

    private func completeClose(id: UUID) {
        guard let basket = model.fileBaskets.basket(id: id) else { return }
        switch FileBasketCloseAction.resolve(
            canDiscardTemporaryBasket: basket.isDisposableEmpty && !routedBasketIDs.contains(id)
        ) {
        case .hide:
            Self.logger.info("文件篮关闭完成：隐藏")
            controllers[id]?.hide()
        case .delete:
            Self.logger.info("文件篮关闭完成：删除")
            discardTemporaryBasketIfSafe(id: id)
        }
    }

    func delete(id: UUID) {
        delete(id: id, dismissal: .standard)
    }

    func deleteAll() {
        Self.logger.info("请求删除全部文件篮，数量：\(self.model.fileBaskets.baskets.count, privacy: .public)")
        model.fileBaskets.baskets.map(\.id).forEach(delete)
    }

    func discardEmptyShakeBasket(id: UUID, toward point: CGPoint) {
        guard controllers[id]?.containsScreenPoint(point) == true else {
            dismissShakeDraftIfSafe(id: id)
            return
        }
        // Mouse-up precedes delivery by SwiftUI. Give a valid drop time to arrive.
        Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            self?.dismissShakeDraftIfSafe(id: id)
        }
    }

    private func dismissShakeDraftIfSafe(id: UUID) {
        guard canDiscardTemporaryBasket(id: id) else { return }
        guard let controller = controllers[id], controller.isVisible else {
            discardTemporaryBasketIfSafe(id: id)
            return
        }
        controller.dismiss(style: .shake) { [weak self] in
            self?.discardTemporaryBasketIfSafe(id: id)
        }
    }

    private func canDiscardTemporaryBasket(id: UUID) -> Bool {
        model.fileBaskets.basket(id: id)?.isDisposableEmpty == true && !routedBasketIDs.contains(id)
    }

    private func discardTemporaryBasketIfSafe(id: UUID) {
        // A late drop or user action during dismissal can still save the basket.
        guard canDiscardTemporaryBasket(id: id) else { return }
        discardController(id: id)
        model.fileBaskets.removeBasket(id: id)
    }

    private func delete(
        id: UUID,
        dismissal: ShelfWindowDismissal
    ) {
        controllers[id]?.cancelConversion()
        guard let controller = controllers[id], controller.isVisible else {
            deleteImmediately(id: id)
            return
        }
        controller.dismiss(style: dismissal) { [weak self] in
            guard let self else { return }
            self.deleteImmediately(id: id)
        }
    }

    private func deleteImmediately(id: UUID) {
        discardController(id: id)
        model.removeFileBasket(id: id)
        Self.logger.info("文件篮已删除，剩余：\(self.model.fileBaskets.baskets.count, privacy: .public)")
    }

    private func discardController(id: UUID) {
        let controller = controllers.removeValue(forKey: id)
        controller?.cancelConversion()
        controller?.hide()
    }

    func toggleRecent() {
        guard let id = model.fileBaskets.recentBasketID else {
            createBasket(near: NSEvent.mouseLocation)
            return
        }
        guard let basket = model.fileBaskets.basket(id: id) else { return }
        let controller = controller(for: basket)
        if controller.isVisible {
            close(id: id)
        } else {
            controller.show(appearance: .standard)
        }
    }

    func applyPreferences() {
        controllers.values.forEach { $0.applyPreferences() }
    }

#if DEBUG
    func showReaderForDebug(url: URL, mode: String) {
        let basket = model.fileBaskets.createBasket()
        guard basket.add(urls: [url]) == 1 else { return }
        let controller = controller(for: basket)
        controller.show(expanded: true, appearance: .none)
        controller.enterReaderForDebug(mode: mode)
    }
#endif

    private func controller(for basket: ShelfModel) -> ShelfWindowController {
        if let controller = controllers[basket.id] {
            return controller
        }
        let id = basket.id
        let controller = ShelfWindowController(
            model: model,
            basket: basket,
            initialWindowState: model.fileBaskets.windowState(for: id),
            chooseFiles: { [weak self] in self?.chooseFiles(id) },
            sendAll: { [unowned self] in sendAll(id) },
            requestClose: { [weak self] in self?.close(id: id) },
            requestDelete: { [weak self] in self?.delete(id: id) },
            onActivate: { [weak self] in self?.model.fileBaskets.markRecent(id: id) },
            onWindowStateChange: { [weak self] state in
                self?.model.fileBaskets.updateWindowState(state, for: id)
            }
        )
        controllers[id] = controller
        return controller
    }
}
