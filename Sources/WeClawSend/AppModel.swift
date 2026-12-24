import AppKit
import WeClawInboxPaths
import Foundation
import UserNotifications

enum ServiceStatus: Equatable {
    case checking
    case online(String?)
    case offline

    var isOnline: Bool {
        if case .online = self { true } else { false }
    }
}

enum WeChatLoginStep: Int, Equatable, Sendable {
    case scanAndConfirm = 1
    case bindConversation = 2
    case connected = 3
}

enum FileBasketSendResult: Equatable {
    case enqueued
    case empty
    case loginRequired
    case requiresArchive
    case unavailableFilesRemoved(Int)
}

enum FileBasketArchiveSendResult: Equatable {
    case enqueued(String)
    case empty
    case loginRequired
    case unavailableFilesRemoved(Int)
    case failed(String)
}

enum FileBasketScheduleResult: Equatable {
    case scheduled
    case empty
    case requiresArchive
    case unavailableFilesRemoved(Int)
    case failed(String)
}

enum FileBasketArchiveScheduleResult: Equatable {
    case scheduled(String)
    case empty
    case unavailableFilesRemoved(Int)
    case failed(String)
}

struct PendingSendSelection: Identifiable, Equatable {
    let id = UUID()
    let urls: [URL]

    var itemDescription: String {
        guard urls.count != 1 else { return urls[0].lastPathComponent }
        return "\(urls.count) 个文件"
    }
}

private final class AppRuntime: Sendable {
    let weChat: WeChatService
    let coordinator: SendCoordinator
    let server: EmbeddedBridgeServer
    let updateCheckReporter: UpdateCheckReporter
    let accountPresenceReporter: AccountPresenceReporter
    let fileIntakeArbiter = FileIntakeArbiter()

    init() {
        weChat = WeChatService()
        coordinator = SendCoordinator(weChat: weChat)
        server = EmbeddedBridgeServer(coordinator: coordinator)
        updateCheckReporter = UpdateCheckReporter()
        accountPresenceReporter = AccountPresenceReporter()
    }
}

@MainActor
final class AppModel: ObservableObject {
    static let maxHistoryPerOutcome = 20

    private enum ShortcutSlot {
        case shelf
        case finderSend
        case finderBasket

        var title: String {
            switch self {
            case .shelf: "显示最近文件篮"
            case .finderSend: "Finder 立即发送"
            case .finderBasket: "Finder 放入文件篮"
            }
        }
    }

    private static var bundledUpdateChannel: AppUpdateChannel {
        guard
            let value = Bundle.main.object(forInfoDictionaryKey: "WeClawReleaseChannel") as? String,
            let channel = AppUpdateChannel(rawValue: value)
        else {
            return .stable
        }
        return channel
    }

    private let weChatInbox = WeChatInboxStore()
    @Published private(set) var mcpAllowDirectSend = UserDefaults.standard.bool(forKey: AppSettings.mcpAllowDirectSendKey)
    @Published private(set) var mcpHTTPEnabled = UserDefaults.standard.bool(forKey: AppSettings.mcpHTTPEnabledKey)
    @Published private(set) var mcpHTTPNotice: String?
    @Published private(set) var mcpInstallNotice: String?
    @Published private(set) var isInstallingMCP = false
    @Published private(set) var inboxEnabled = UserDefaults.standard.bool(forKey: AppSettings.weChatInboxEnabledKey)
    @Published private(set) var inboxFileLimit = InboxFileLimit(
        rawValue: UserDefaults.standard.integer(forKey: AppSettings.weChatInboxFileLimitKey)
    ) ?? .defaultLimit
    @Published private(set) var inboxStorageStatus: InboxStorageStatus?
    @Published private(set) var inboxStoragePause: String?
    @Published private(set) var inboxItems: [WeChatInboxItem] = [] {
        didSet { refreshInboxUnread() }
    }
    @Published private(set) var inboxUnreadCount = 0
    @Published private(set) var inboxPanelVisible = false
    private var inboxReadState = InboxReadState(viewedIDs: Set(
        UserDefaults.standard.stringArray(forKey: AppSettings.weChatInboxViewedIDsKey) ?? []
    ))
    @Published private(set) var inboxConnectionNotice: String?
    @Published private(set) var hasLoadedInbox = false
    @Published private(set) var inboxDownloadFraction: Double?
    @Published private(set) var inboxDownloadingID: String? {
        didSet { if inboxDownloadFraction != nil { inboxDownloadFraction = nil } }
    }
    @Published var showsInbox = false {
        didSet { if showsInbox { refreshInboxUnread() } }
    }
    private var inboxPollTask: Task<Void, Never>?
    private var inboxDownloadTask: Task<Void, Never>?
    private var inboxStorageTask: Task<Void, Never>?
    private var inboxStorageGeneration = 0

    let fileBaskets = FileBasketStore()
    let folderWatchStore = FolderWatchStore()

    @Published var bridgeStatus: ServiceStatus = .checking
    @Published var weChatStatus: ServiceStatus = .checking
    @Published var recentTransfers: [TransferRecord] = []
    @Published private(set) var scheduledSends: [ScheduledSendPlan] = []
    @Published private(set) var hasLoadedScheduledSends = false
    @Published var queueSelection: QueueSelection?
    var queueHoverSelection: QueueSelection?
    @Published private(set) var pendingSendSelection: PendingSendSelection?
    @Published var isDropTargeted = false
    @Published var showsServices = false
    @Published var settingsPage: WeClawSettingsPage = .connection

    func openSettings(_ page: WeClawSettingsPage? = nil) {
        if let page { settingsPage = page }
        showsInbox = false
        showsServices = true
    }
    @Published var presentedError: String?
    @Published private(set) var transientNotice: String?
    @Published var loginQRCodeContent: String?
    @Published var loginMessage = ""
    @Published private(set) var loginStep: WeChatLoginStep?
    @Published var needsVerificationCode = false
    @Published var verificationCode = ""
    @Published var isLoggingIn = false
    @Published var autoRenameMP4ToM4V = UserDefaults.standard.bool(forKey: AppSettings.autoRenameMP4Key)
    @Published var cdnUploadUsesSystemProxy = AppSettings.cdnUploadUsesSystemProxy
    @Published var sendSizeLimit = AppSettings.sendSizeLimit
    @Published var sendDefaultBehavior = AppSettings.sendDefaultBehavior
    @Published var sendDefaultDelaySeconds = AppSettings.sendDefaultDelaySeconds
    @Published private(set) var cliInstallStatus: CLIInstallStatus = .unavailable
    @Published private(set) var isInstallingCLI = false
    @Published var localAPIEnabled = AppSettings.localAPIEnabled
    @Published var localAPISendBehavior = AppSettings.localAPISendBehavior
    @Published var folderWatchEnabled = AppSettings.folderWatchEnabled
    @Published private(set) var folderWatchStatusText = "已停用"
    @Published private(set) var unavailableFolderWatchRuleIDs: Set<UUID> = []
    @Published var sendResultNotificationsEnabled = AppSettings.sendResultNotificationsEnabled
    @Published var shelfEnabled = AppSettings.shelfEnabled
    @Published var notchDropZoneEnabled = AppSettings.notchDropZoneEnabled
    @Published var notchDropBehavior = AppSettings.notchDropBehavior
    @Published var shelfShakeToOpenEnabled = AppSettings.shelfShakeToOpenEnabled
    @Published var shelfShakeSensitivity = AppSettings.shelfShakeSensitivity
    @Published var shelfGlobalShortcutEnabled = AppSettings.shelfGlobalShortcutEnabled
    @Published var shelfGlobalShortcut = AppSettings.shelfGlobalShortcut
    @Published var finderSendShortcutEnabled = AppSettings.finderSendShortcutEnabled
    @Published var finderSendShortcut = AppSettings.finderSendShortcut
    @Published var finderBasketShortcutEnabled = AppSettings.finderBasketShortcutEnabled
    @Published var finderBasketShortcut = AppSettings.finderBasketShortcut
    @Published var shelfAlwaysOnTop = AppSettings.shelfAlwaysOnTop
    @Published var shelfKeepItemsOnClose = AppSettings.shelfKeepItemsOnClose
    @Published var shelfRestoreOnLaunch = AppSettings.shelfRestoreOnLaunch
    @Published var shelfClearAfterSend = AppSettings.shelfClearAfterSend
    @Published var launchAtLoginEnabled = LaunchAtLogin.isEnabled
    @Published var launchAtLoginRequiresApproval = LaunchAtLogin.requiresApproval
    @Published var isUpdatingApp = false
    @Published var isInstallingPremierePlugin = false
    @Published var isUninstallingPremierePlugin = false
    @Published var isInstallingDaVinciScripts = false
    @Published var isUninstallingDaVinciScripts = false
    @Published private(set) var isCheckingAppUpdate = false
    @Published private(set) var appUpdateAvailability: AppUpdateAvailability?
    @Published private(set) var appUpdateNotice: AppUpdateNotice?
    @Published private(set) var appUpdateChannel = AppSettings.appUpdateChannel(
        default: AppModel.bundledUpdateChannel
    )
    @Published private(set) var isCheckingPremierePlugin = false
    @Published private(set) var premierePluginUpdateState: PremierePluginUpdateState?
    @Published private(set) var isCheckingDaVinciScripts = false
    @Published private(set) var daVinciScriptsUpdateState: DaVinciScriptsUpdateState?
    @Published var updateMessage = ""
    @Published var premierePluginMessage = ""
    @Published var daVinciScriptsMessage = ""

    var onContextRefreshRequired: (() -> Void)?
    var onContextRefreshResolved: (() -> Void)?
    var onShelfPreferencesChanged: (() -> Void)?
    var onQuickLookRequested: (() -> Void)?
    var onLocalAPIFileAddedToBasket: ((UUID) -> Void)?
    var onFolderWatchFileAddedToBasket: ((UUID) -> Void)?

    private let runtime: AppRuntime
    private var startupTask: Task<Void, Never>?
    private var eventTask: Task<Void, Never>?
    private var scheduledEventTask: Task<Void, Never>?
    private var serverStateTask: Task<Void, Never>?
    private var serviceMonitorTask: Task<Void, Never>?
    private var loginTask: Task<Void, Never>?
    private var transientNoticeTask: Task<Void, Never>?
    private var diagnosticExportTask: Task<Void, Never>?
    private var sendResultNotificationTask: Task<Void, Never>?
    private var sendResultNotificationBatch = SendResultNotificationBatch()
    private let updateManager = UpdateManager()
    private let recentTransfersKey = "recentTransfers"
    private let legacyRecentTransferKey = "recentTransfer"
    private let sendResultNotificationIdentifier = "weclaw-send-result"
    private var contextRefreshTransfers: Set<UUID> = []
    private var retriedTransferIDs: Set<UUID> = []
    private var folderWatchConnectionRetryTask: Task<Void, Never>?
    private var folderWatchRetryingRecordIDs: Set<UUID> = []
    private lazy var folderWatchService = FolderWatchService(
        onFileReady: { [weak self] ruleID, url in
            Task { @MainActor [weak self] in
                await self?.handleWatchedFile(ruleID: ruleID, url: url)
            }
        },
        onStatus: { [weak self] status in
            Task { @MainActor [weak self] in
                self?.handleFolderWatchStatus(status)
            }
        }
    )

    init() {
        if AppSettings.requiresIndependentWeChatLogin {
            folderWatchEnabled = false
            UserDefaults.standard.set(false, forKey: AppSettings.folderWatchEnabledKey)
        }
        cliInstallStatus = CLIInstaller.installFromApplication()
        var shouldPersistLegacyTransfers = false
        if let data = UserDefaults.standard.data(forKey: recentTransfersKey) {
            recentTransfers = ((try? JSONDecoder().decode([TransferRecord].self, from: data)) ?? [])
                .filter(\.isTerminal)
        } else if let data = UserDefaults.standard.data(forKey: legacyRecentTransferKey),
                  let record = try? JSONDecoder().decode(TransferRecord.self, from: data) {
            recentTransfers = [record]
            UserDefaults.standard.removeObject(forKey: legacyRecentTransferKey)
            shouldPersistLegacyTransfers = true
        }
        let runtime = AppRuntime()
        self.runtime = runtime
        runtime.server.setSendHandler { [weak self] request in
            guard let self else { throw CancellationError() }
            return try await self.handleLocalAPIRequest(request)
        }
        if shouldPersistLegacyTransfers {
            persistTransfers()
        }
        observe(runtime)
        observeScheduledSends(runtime)
        if localAPIEnabled {
            configureMCPHTTP()
            runtime.server.start()
        } else {
            bridgeStatus = .offline
        }
        refreshFolderWatchService()
        startFolderWatchConnectionRetryIfNeeded()
        startupTask = Task { [weak self, runtime] in
            await runtime.weChat.bootstrapCredentials()
            guard let self else { return }
            if let startupError = await runtime.weChat.startupError() {
                presentedError = "无法读取微信凭据：\(startupError)"
            }
            do {
                try LaunchAtLogin.migrateIfRequested()
            } catch {
                presentedError = "迁移登录时启动设置失败：\(error.localizedDescription)"
            }
            refreshLaunchAtLogin()
            await refreshServices()
            restartInboxTasks()
        }
        Task { [weak self] in
            guard let self else { return }
            await refreshAllUpdateStatuses()
        }
    }

    /// 主界面“可用”只看微信登录；本地 HTTP 接口是可选能力。
    var isReady: Bool {
        weChatStatus.isOnline
    }

    var hasActiveTransfers: Bool {
        recentTransfers.contains { $0.status == .queued || $0.status == .sending }
    }

    var blocksPopoverAutoClose: Bool {
        isLoggingIn
            || needsVerificationCode
            || loginQRCodeContent != nil
            || isUpdateOperationInProgress
            || hasPendingContextRefresh
            || appUpdateNotice != nil
            || presentedError != nil
            || pendingSendSelection != nil
            || showsServices
            || showsInbox
    }

    func previewURLs(for selection: QueueSelection) -> [URL] {
        selection.previewURLs(plans: displayedScheduledSends, transfers: recentTransfers)
    }

    func previewQueueItem(_ selection: QueueSelection) {
        queueSelection = selection
        onQuickLookRequested?()
    }

    func pruneQueueSelection() {
        switch queueSelection {
        case let .scheduled(id):
            if !displayedScheduledSends.contains(where: { $0.id == id }) {
                queueSelection = nil
            }
        case let .transfer(id):
            if !recentTransfers.contains(where: { $0.id == id }) {
                queueSelection = nil
            }
        case nil:
            break
        }
    }

    var appVersion: String {
        currentAppBuildVersion?.description ?? "开发版"
    }

    var receivesBetaUpdates: Bool {
        appUpdateChannel == .beta
    }

    private var currentAppBuildVersion: AppBuildVersion? {
        guard
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        else {
            return nil
        }
        return AppBuildVersion(
            version: version,
            build: build,
            channel: Self.bundledUpdateChannel
        )
    }

    func exportDiagnostics() {
        guard diagnosticExportTask == nil else { return }
        showTransientNotice("正在生成诊断日志…")
        diagnosticExportTask = Task { [weak self] in
            guard let self else { return }
            do {
                let archiveURL = try await Task.detached(priority: .userInitiated) {
                    try DiagnosticExporter.export()
                }.value
                diagnosticExportTask = nil
                showTransientNotice("诊断日志已生成")
                NSWorkspace.shared.activateFileViewerSelecting([archiveURL])
            } catch {
                diagnosticExportTask = nil
                presentedError = error.localizedDescription
            }
        }
    }

    var isUpdateOperationInProgress: Bool {
        isUpdatingApp
            || isInstallingPremierePlugin
            || isUninstallingPremierePlugin
            || isInstallingDaVinciScripts
            || isUninstallingDaVinciScripts
    }

    var appUpdateSubtitle: String {
        if !updateMessage.isEmpty { return updateMessage }
        if isCheckingAppUpdate { return "正在检查新版本…" }
        guard let appUpdateAvailability else { return "无法获取最新版本，请重试" }
        switch appUpdateAvailability {
        case let .current(version):
            return "已是最新版本 v\(version)"
        case let .updateAvailable(version):
            return "发现新版本 v\(version)"
        }
    }

    var appUpdateButtonTitle: String {
        if isCheckingAppUpdate { return "检查中" }
        if case let .updateAvailable(version)? = appUpdateAvailability {
            return "更新到 v\(version)"
        }
        return appUpdateAvailability == nil ? "重试检查" : "重新检查"
    }

    var isAppUpdateBusy: Bool {
        isCheckingAppUpdate
            || isCheckingPremierePlugin
            || isCheckingDaVinciScripts
            || isUpdatingApp
    }

    var hasAppUpdate: Bool {
        if case .updateAvailable? = appUpdateAvailability { true } else { false }
    }

    var premierePluginSubtitle: String {
        if !premierePluginMessage.isEmpty { return premierePluginMessage }
        if isCheckingPremierePlugin { return "正在检查已安装版本…" }
        guard let premierePluginUpdateState else { return "无法获取插件版本，请重试" }
        switch premierePluginUpdateState {
        case let .notInstalled(latest):
            return "未安装 · 可安装 v\(latest)"
        case let .repairRequired(latest):
            return "本地插件无法识别 · 可修复为 v\(latest)"
        case let .updateAvailable(installed, latest):
            return "当前 v\(installed) · 可更新至 v\(latest)"
        case let .current(version):
            return "已是最新版本 v\(version)"
        case let .localNewer(installed, latest):
            return "本地 v\(installed) · 在线最新 v\(latest)，不会降级"
        }
    }

    var premierePluginButtonTitle: String {
        if isCheckingPremierePlugin { return "检查中" }
        guard let premierePluginUpdateState else { return "重试检查" }
        switch premierePluginUpdateState {
        case .notInstalled:
            return "安装"
        case .repairRequired:
            return "修复"
        case .updateAvailable:
            return "更新"
        case .current:
            return "重新安装"
        case .localNewer:
            return "本地版本较新"
        }
    }

    var isPremierePluginBusy: Bool {
        isCheckingPremierePlugin || isInstallingPremierePlugin || isUninstallingPremierePlugin
    }

    var canUninstallPremierePlugin: Bool {
        if isPremierePluginBusy || isUpdateOperationInProgress { return false }
        switch premierePluginUpdateState {
        case .current?, .updateAvailable?, .localNewer?, .repairRequired?:
            return true
        case .notInstalled?, nil:
            return false
        }
    }

    var isPremierePluginActionDisabled: Bool {
        if isUpdateOperationInProgress || isCheckingPremierePlugin { return true }
        if case .localNewer? = premierePluginUpdateState { return true }
        return false
    }

    var daVinciScriptsSubtitle: String {
        if !daVinciScriptsMessage.isEmpty { return daVinciScriptsMessage }
        if isCheckingDaVinciScripts { return "正在检查已安装版本…" }
        guard let daVinciScriptsUpdateState else { return "无法获取脚本版本，请重试" }
        switch daVinciScriptsUpdateState {
        case let .notInstalled(latest):
            return "未安装 · 可安装 v\(latest)"
        case let .repairRequired(latest):
            return "本地脚本无法识别 · 可修复为 v\(latest)"
        case let .updateAvailable(installed, latest):
            return "当前 v\(installed) · 可更新至 v\(latest)"
        case let .current(version):
            return "已是最新版本 v\(version)"
        case let .localNewer(installed, latest):
            return "本地 v\(installed) · 在线最新 v\(latest)，不会降级"
        }
    }

    var daVinciScriptsButtonTitle: String {
        if isCheckingDaVinciScripts { return "检查中" }
        guard let daVinciScriptsUpdateState else { return "重试检查" }
        switch daVinciScriptsUpdateState {
        case .notInstalled:
            return "安装"
        case .repairRequired:
            return "修复"
        case .updateAvailable:
            return "更新"
        case .current:
            return "重新安装"
        case .localNewer:
            return "本地版本较新"
        }
    }

    var isDaVinciScriptsBusy: Bool {
        isCheckingDaVinciScripts || isInstallingDaVinciScripts || isUninstallingDaVinciScripts
    }

    var canUninstallDaVinciScripts: Bool {
        if isDaVinciScriptsBusy || isUpdateOperationInProgress { return false }
        switch daVinciScriptsUpdateState {
        case .current?, .updateAvailable?, .localNewer?, .repairRequired?:
            return true
        case .notInstalled?, nil:
            return false
        }
    }

    var isDaVinciScriptsActionDisabled: Bool {
        if isUpdateOperationInProgress || isCheckingDaVinciScripts { return true }
        if case .localNewer? = daVinciScriptsUpdateState { return true }
        return false
    }

    var sendingTransferCount: Int {
        recentTransfers.count { $0.status == .sending && !$0.isWaitingToSend }
    }

    var queuedTransferCount: Int {
        recentTransfers.count { $0.isWaitingToSend }
    }

    var displayedScheduledSends: [ScheduledSendPlan] {
        scheduledSends
            .filter { $0.status == .scheduled || $0.status == .needsAttention }
            .sorted {
                if $0.status != $1.status {
                    return $0.status == .needsAttention
                }
                return $0.scheduledAt < $1.scheduledAt
            }
    }

    var scheduledSendCount: Int {
        displayedScheduledSends.count
    }

    var menuBarActivity: MenuBarActivity {
        MenuBarActivity.make(
            sendingProgresses: recentTransfers.filter { $0.status == .sending && !$0.isWaitingToSend }.map(\.uploadFraction),
            queuedCount: queuedTransferCount,
            scheduledCount: displayedScheduledSends.filter { $0.status == .scheduled }.count
        )
    }

    var hasPendingContextRefresh: Bool {
        !contextRefreshTransfers.isEmpty
    }

    func setAutoRenameMP4ToM4V(_ enabled: Bool) {
        autoRenameMP4ToM4V = enabled
        UserDefaults.standard.set(enabled, forKey: AppSettings.autoRenameMP4Key)
    }

    func setCDNUsesSystemProxy(_ enabled: Bool) {
        cdnUploadUsesSystemProxy = enabled
        UserDefaults.standard.set(enabled, forKey: AppSettings.cdnUploadUsesSystemProxyKey)
    }

    func setSendSizeLimit(_ limit: SendSizeLimit) {
        sendSizeLimit = limit
        UserDefaults.standard.set(limit.rawValue, forKey: AppSettings.sendSizeLimitMegabytesKey)
    }

    func setSendDefaultBehavior(_ behavior: SendDefaultBehavior) {
        sendDefaultBehavior = behavior
        UserDefaults.standard.set(behavior.rawValue, forKey: AppSettings.sendDefaultBehaviorKey)
    }

    func setSendDefaultDelaySeconds(_ seconds: Int) {
        guard ScheduledSendDelay.isValid(seconds: seconds) else { return }
        sendDefaultDelaySeconds = seconds
        UserDefaults.standard.set(seconds, forKey: AppSettings.sendDefaultDelaySecondsKey)
    }

    func setLocalAPIEnabled(_ enabled: Bool) {
        guard enabled != localAPIEnabled else { return }
        localAPIEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: AppSettings.localAPIEnabledKey)
        if enabled {
            bridgeStatus = .checking
            configureMCPHTTP()
            runtime.server.start()
        } else {
            bridgeStatus = .offline
            runtime.server.setMCPHTTPToken(nil)
            runtime.server.stop()
        }
    }

    func setLocalAPISendBehavior(_ behavior: LocalAPISendBehavior) {
        guard behavior != localAPISendBehavior else { return }
        localAPISendBehavior = behavior
        UserDefaults.standard.set(behavior.rawValue, forKey: AppSettings.localAPISendBehaviorKey)
    }

    func setFolderWatchEnabled(_ enabled: Bool) {
        guard folderWatchEnabled != enabled else { return }
        folderWatchEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: AppSettings.folderWatchEnabledKey)
        refreshFolderWatchService()
        if enabled {
            retryWaitingWatchedFilesIfPossible()
            startFolderWatchConnectionRetryIfNeeded()
        } else {
            folderWatchConnectionRetryTask?.cancel()
            folderWatchConnectionRetryTask = nil
        }
    }

    func addFolderWatchFolders(_ urls: [URL]) {
        var addedCount = 0
        for url in urls.map(\.standardizedFileURL) {
            guard let values = try? url.resourceValues(forKeys: [
                .isDirectoryKey,
                .isSymbolicLinkKey,
            ]), values.isDirectory == true, values.isSymbolicLink != true else {
                presentedError = "无法监控该路径：\(url.path)"
                continue
            }
            let rule = FolderWatchRule(
                folderPath: url.path,
                action: shelfEnabled ? .basket : .direct,
                basketID: shelfEnabled ? fileBaskets.recentBasketID : nil
            )
            do {
                try folderWatchStore.addRule(rule)
                addedCount += 1
            } catch {
                presentedError = error.localizedDescription
            }
        }
        guard addedCount > 0 else { return }
        refreshFolderWatchService()
        showTransientNotice("已添加 \(addedCount) 个监控文件夹")
    }

    func updateFolderWatchRule(_ rule: FolderWatchRule) {
        do {
            try folderWatchStore.updateRule(rule)
            refreshFolderWatchService()
            if rule.enabled {
                for record in folderWatchStore.records
                    where record.ruleID == rule.id && record.status == .waiting {
                    guard FileManager.default.fileExists(atPath: record.filePath) else {
                        folderWatchStore.updateRecord(
                            id: record.id,
                            status: .failed,
                            message: "等待期间文件已被移除"
                        )
                        continue
                    }
                    guard let route = rule.matchingRoute(for: record.fileURL) else {
                        folderWatchStore.updateRecord(
                            id: record.id,
                            status: .failed,
                            message: "文件不再匹配当前类型分流"
                        )
                        continue
                    }
                    if route.action == .basket || weChatStatus.isOnline {
                        guard folderWatchRetryingRecordIDs.insert(record.id).inserted else {
                            continue
                        }
                        Task { [weak self] in
                            guard let self else { return }
                            await processWatchedFile(record: record, rule: rule, route: route)
                            folderWatchRetryingRecordIDs.remove(record.id)
                        }
                    } else {
                        startFolderWatchConnectionRetryIfNeeded()
                    }
                }
            }
        } catch {
            presentedError = error.localizedDescription
        }
    }

    func removeFolderWatchRule(id: UUID) {
        folderWatchStore.removeRule(id: id)
        refreshFolderWatchService()
    }

    func stopFolderWatching() {
        folderWatchConnectionRetryTask?.cancel()
        folderWatchConnectionRetryTask = nil
        folderWatchService.stop()
    }

    func setSendResultNotificationsEnabled(_ enabled: Bool) {
        sendResultNotificationsEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: AppSettings.sendResultNotificationsEnabledKey)
        if enabled {
            Task {
                _ = try? await UNUserNotificationCenter.current()
                    .requestAuthorization(options: [.alert, .sound])
            }
        } else {
            sendResultNotificationTask?.cancel()
            sendResultNotificationTask = nil
            sendResultNotificationBatch = SendResultNotificationBatch()
            UNUserNotificationCenter.current()
                .removeDeliveredNotifications(withIdentifiers: [sendResultNotificationIdentifier])
            UNUserNotificationCenter.current()
                .removePendingNotificationRequests(withIdentifiers: [sendResultNotificationIdentifier])
        }
    }

    func setShelfEnabled(_ enabled: Bool) {
        shelfEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: AppSettings.shelfEnabledKey)
        if !enabled, notchDropBehavior == .fileBasket {
            notchDropBehavior = .direct
            UserDefaults.standard.set(
                NotchDropBehavior.direct.rawValue,
                forKey: AppSettings.notchDropBehaviorKey
            )
        }
        refreshFolderWatchService()
        onShelfPreferencesChanged?()
    }

    func setNotchDropZoneEnabled(_ enabled: Bool) {
        notchDropZoneEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: AppSettings.notchDropZoneEnabledKey)
        onShelfPreferencesChanged?()
    }

    func setNotchDropBehavior(_ behavior: NotchDropBehavior) {
        notchDropBehavior = behavior
        UserDefaults.standard.set(behavior.rawValue, forKey: AppSettings.notchDropBehaviorKey)
        onShelfPreferencesChanged?()
    }

    func setShelfShakeToOpenEnabled(_ enabled: Bool) {
        shelfShakeToOpenEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: AppSettings.shelfShakeToOpenEnabledKey)
        onShelfPreferencesChanged?()
    }

    func setShelfShakeSensitivity(_ sensitivity: ShelfShakeSensitivity) {
        shelfShakeSensitivity = sensitivity
        UserDefaults.standard.set(sensitivity.rawValue, forKey: AppSettings.shelfShakeSensitivityKey)
        onShelfPreferencesChanged?()
    }

    func setShelfGlobalShortcutEnabled(_ enabled: Bool) {
        if enabled, let conflict = shortcutConflict(for: shelfGlobalShortcut, excluding: .shelf) {
            presentedError = "快捷键 \(shelfGlobalShortcut.displayText) 已用于\(conflict.title)"
            return
        }
        shelfGlobalShortcutEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: AppSettings.shelfGlobalShortcutEnabledKey)
        onShelfPreferencesChanged?()
    }

    func setShelfGlobalShortcut(_ shortcut: ShelfGlobalShortcut) {
        guard shortcut != shelfGlobalShortcut else { return }
        if shelfGlobalShortcutEnabled,
           let conflict = shortcutConflict(for: shortcut, excluding: .shelf) {
            presentedError = "快捷键 \(shortcut.displayText) 已用于\(conflict.title)"
            return
        }
        shelfGlobalShortcut = shortcut
        storeShortcut(
            shortcut,
            keyCodeKey: AppSettings.shelfGlobalShortcutKeyCodeKey,
            modifiersKey: AppSettings.shelfGlobalShortcutModifiersKey,
            labelKey: AppSettings.shelfGlobalShortcutLabelKey
        )
        onShelfPreferencesChanged?()
    }

    func setFinderSendShortcutEnabled(_ enabled: Bool) {
        if enabled, let conflict = shortcutConflict(for: finderSendShortcut, excluding: .finderSend) {
            presentedError = "快捷键 \(finderSendShortcut.displayText) 已用于\(conflict.title)"
            return
        }
        finderSendShortcutEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: AppSettings.finderSendShortcutEnabledKey)
        onShelfPreferencesChanged?()
    }

    func setFinderSendShortcut(_ shortcut: ShelfGlobalShortcut) {
        guard shortcut != finderSendShortcut else { return }
        if finderSendShortcutEnabled,
           let conflict = shortcutConflict(for: shortcut, excluding: .finderSend) {
            presentedError = "快捷键 \(shortcut.displayText) 已用于\(conflict.title)"
            return
        }
        finderSendShortcut = shortcut
        storeShortcut(
            shortcut,
            keyCodeKey: AppSettings.finderSendShortcutKeyCodeKey,
            modifiersKey: AppSettings.finderSendShortcutModifiersKey,
            labelKey: AppSettings.finderSendShortcutLabelKey
        )
        onShelfPreferencesChanged?()
    }

    func setFinderBasketShortcutEnabled(_ enabled: Bool) {
        if enabled,
           let conflict = shortcutConflict(for: finderBasketShortcut, excluding: .finderBasket) {
            presentedError = "快捷键 \(finderBasketShortcut.displayText) 已用于\(conflict.title)"
            return
        }
        finderBasketShortcutEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: AppSettings.finderBasketShortcutEnabledKey)
        onShelfPreferencesChanged?()
    }

    func setFinderBasketShortcut(_ shortcut: ShelfGlobalShortcut) {
        guard shortcut != finderBasketShortcut else { return }
        if finderBasketShortcutEnabled,
           let conflict = shortcutConflict(for: shortcut, excluding: .finderBasket) {
            presentedError = "快捷键 \(shortcut.displayText) 已用于\(conflict.title)"
            return
        }
        finderBasketShortcut = shortcut
        storeShortcut(
            shortcut,
            keyCodeKey: AppSettings.finderBasketShortcutKeyCodeKey,
            modifiersKey: AppSettings.finderBasketShortcutModifiersKey,
            labelKey: AppSettings.finderBasketShortcutLabelKey
        )
        onShelfPreferencesChanged?()
    }

    func requestFinderAutomationPermission() {
        do {
            try FinderSelectionReader.requestAutomationPermission()
            showTransientNotice("Finder 自动化权限已就绪")
        } catch {
            presentedError = error.localizedDescription
        }
    }

    private func shortcutConflict(
        for shortcut: ShelfGlobalShortcut,
        excluding slot: ShortcutSlot
    ) -> ShortcutSlot? {
        let activeShortcuts: [(ShortcutSlot, Bool, ShelfGlobalShortcut)] = [
            (.shelf, shelfGlobalShortcutEnabled, shelfGlobalShortcut),
            (.finderSend, finderSendShortcutEnabled, finderSendShortcut),
            (.finderBasket, finderBasketShortcutEnabled, finderBasketShortcut),
        ]
        return activeShortcuts.first { entry in
            entry.0 != slot && entry.1 && entry.2 == shortcut
        }?.0
    }

    private func storeShortcut(
        _ shortcut: ShelfGlobalShortcut,
        keyCodeKey: String,
        modifiersKey: String,
        labelKey: String
    ) {
        let defaults = UserDefaults.standard
        defaults.set(Int(shortcut.keyCode), forKey: keyCodeKey)
        defaults.set(Int(shortcut.modifiers), forKey: modifiersKey)
        defaults.set(shortcut.keyLabel, forKey: labelKey)
    }

    func setShelfAlwaysOnTop(_ enabled: Bool) {
        shelfAlwaysOnTop = enabled
        UserDefaults.standard.set(enabled, forKey: AppSettings.shelfAlwaysOnTopKey)
        onShelfPreferencesChanged?()
    }

    func setShelfKeepItemsOnClose(_ enabled: Bool) {
        shelfKeepItemsOnClose = enabled
        UserDefaults.standard.set(enabled, forKey: AppSettings.shelfKeepItemsOnCloseKey)
    }

    func setShelfRestoreOnLaunch(_ enabled: Bool) {
        shelfRestoreOnLaunch = enabled
        fileBaskets.setRestoresItemsOnLaunch(enabled)
    }

    func setShelfClearAfterSend(_ enabled: Bool) {
        shelfClearAfterSend = enabled
        UserDefaults.standard.set(enabled, forKey: AppSettings.shelfClearAfterSendKey)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        if enabled, launchAtLoginRequiresApproval {
            LaunchAtLogin.openSystemSettings()
            return
        }
        do {
            try LaunchAtLogin.setEnabled(enabled)
            refreshLaunchAtLogin()
        } catch {
            refreshLaunchAtLogin()
            presentedError = "无法修改登录时启动：\(error.localizedDescription)"
        }
    }

    func setReceivesBetaUpdates(_ enabled: Bool) {
        guard !isUpdateOperationInProgress, !isAppUpdateBusy else { return }
        let channel: AppUpdateChannel = enabled ? .beta : .stable
        guard appUpdateChannel != channel else { return }
        appUpdateChannel = channel
        UserDefaults.standard.set(channel.rawValue, forKey: AppSettings.appUpdateChannelKey)
        appUpdateAvailability = nil
        appUpdateNotice = nil
        premierePluginUpdateState = nil
        daVinciScriptsUpdateState = nil
        updateMessage = ""
        premierePluginMessage = ""
        daVinciScriptsMessage = ""
        Task { [weak self] in
            await self?.refreshAllUpdateStatuses(forceRefresh: true)
        }
    }

    func refreshLaunchAtLogin() {
        launchAtLoginEnabled = LaunchAtLogin.isEnabled
        launchAtLoginRequiresApproval = LaunchAtLogin.requiresApproval
    }

    func openLoginItemsSettings() {
        LaunchAtLogin.openSystemSettings()
    }

    func updateApp() {
        guard
            !isUpdateOperationInProgress,
            !isCheckingAppUpdate,
            !isCheckingPremierePlugin,
            !isCheckingDaVinciScripts
        else { return }
        guard !hasActiveTransfers else {
            presentedError = "当前有正在处理的文件，请发送完成后再更新 App"
            return
        }
        guard let currentVersion = currentAppBuildVersion else {
            presentedError = "无法识别当前 App 版本：\(appVersion)"
            return
        }
        isUpdatingApp = true
        updateMessage = "正在检查更新…"
        Task { [weak self] in
            guard let self else { return }
            do {
                await updateManager.invalidateReleaseCache()
                let result = try await updateManager.prepareAppUpdate(
                    currentVersion: currentVersion,
                    appURL: Bundle.main.bundleURL,
                    currentProcessID: ProcessInfo.processInfo.processIdentifier,
                    channel: appUpdateChannel
                )
                switch result {
                case .alreadyCurrent:
                    appUpdateAvailability = .current(currentVersion)
                    updateMessage = "已是最新版本 v\(currentVersion)"
                    isUpdatingApp = false
                case let .replacementScheduled(release):
                    updateMessage = "已下载 \(release.tagName)，正在重启…"
                    runtime.server.stop()
                    NSApplication.shared.terminate(nil)
                }
            } catch {
                isUpdatingApp = false
                updateMessage = "更新失败"
                presentedError = "App 更新失败：\(error.localizedDescription)"
            }
        }
    }

    func dismissAppUpdateNotice() {
        guard let appUpdateNotice else { return }
        UserDefaults.standard.set(
            appUpdateNotice.version.identifier,
            forKey: AppSettings.appUpdateNoticeSeenVersionKey
        )
        self.appUpdateNotice = nil
    }

    func showAppUpdateDetails() {
        dismissAppUpdateNotice()
        openSettings(.application)
    }

    func refreshAllUpdateStatuses(forceRefresh: Bool = false) async {
        guard
            !isUpdateOperationInProgress,
            !isCheckingAppUpdate,
            !isCheckingPremierePlugin,
            !isCheckingDaVinciScripts
        else { return }
        if forceRefresh {
            await updateManager.invalidateReleaseCache()
        }
        async let appUpdate: Void = refreshAppUpdateStatus()
        async let premiere: Void = refreshPremierePluginStatus()
        async let daVinci: Void = refreshDaVinciScriptsStatus()
        _ = await (appUpdate, premiere, daVinci)
    }

    func refreshAppUpdateStatus() async {
        guard !isUpdatingApp else { return }
        guard let currentVersion = currentAppBuildVersion else {
            isCheckingAppUpdate = false
            updateMessage = "无法识别当前 App 版本"
            return
        }
        isCheckingAppUpdate = true
        updateMessage = ""
        do {
            appUpdateAvailability = try await updateManager.appUpdateAvailability(
                currentVersion: currentVersion,
                channel: appUpdateChannel
            )
            if case .updateAvailable = appUpdateAvailability {
                let release = try await updateManager.latestRelease(channel: appUpdateChannel)
                appUpdateNotice = AppUpdateNotice(
                    release: release,
                    currentVersion: currentVersion,
                    seenVersion: UserDefaults.standard.string(
                        forKey: AppSettings.appUpdateNoticeSeenVersionKey
                    ) ?? ""
                )
            } else {
                appUpdateNotice = nil
            }
            let reporter = runtime.updateCheckReporter
            Task { await reporter.reportIfNeeded() }
        } catch {
            appUpdateAvailability = nil
            appUpdateNotice = nil
            updateMessage = "无法检查更新：\(error.localizedDescription)"
        }
        isCheckingAppUpdate = false
    }

    func installCLI(replaceExisting: Bool = false) {
        guard !isInstallingCLI, let app = CLIInstaller.applicationURL() else { return }
        if cliInstallStatus == .conflict, !replaceExisting {
            let alert = NSAlert()
            alert.messageText = "覆盖现有 weclaw 命令？"
            alert.informativeText = "将替换 /usr/local/bin/weclaw，原命令将无法通过此路径使用。"
            alert.alertStyle = .warning
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "覆盖并安装")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
            installCLI(replaceExisting: true)
            return
        }
        isInstallingCLI = true
        Task { [weak self] in
            let status = await Task.detached {
                CLIInstaller.installWithAuthorization(appURL: app, binDirectory: CLIInstaller.binDirectory, replaceExisting: replaceExisting)
            }.value
            self?.cliInstallStatus = status
            self?.isInstallingCLI = false
        }
    }

    func installPremierePlugin() {
        guard !isUpdateOperationInProgress, !isCheckingPremierePlugin else { return }
        guard premierePluginUpdateState != nil else {
            Task { [weak self] in
                await self?.refreshPremierePluginStatus()
            }
            return
        }
        if case .localNewer? = premierePluginUpdateState { return }
        isInstallingPremierePlugin = true
        premierePluginMessage = "正在下载、校验并安装…"
        Task { [weak self] in
            guard let self else { return }
            do {
                let version = try await updateManager.installPremierePlugin(channel: appUpdateChannel)
                premierePluginUpdateState = .current(version)
                premierePluginMessage = "已安装 v\(version)，请重启 Premiere Pro"
                isInstallingPremierePlugin = false
            } catch {
                isInstallingPremierePlugin = false
                premierePluginMessage = "安装失败"
                presentedError = "Premiere 插件安装失败：\(error.localizedDescription)"
            }
        }
    }

    func uninstallPremierePlugin() {
        guard canUninstallPremierePlugin else { return }
        isUninstallingPremierePlugin = true
        premierePluginMessage = "正在卸载…"
        Task { [weak self] in
            guard let self else { return }
            do {
                try await updateManager.uninstallPremierePlugin()
                premierePluginMessage = "已卸载 Premiere 插件，请重启 Premiere Pro"
                await refreshPremierePluginStatus()
                isUninstallingPremierePlugin = false
            } catch {
                isUninstallingPremierePlugin = false
                premierePluginMessage = "卸载失败"
                presentedError = "Premiere 插件卸载失败：\(error.localizedDescription)"
            }
        }
    }

    func refreshPremierePluginStatus() async {
        guard !isInstallingPremierePlugin else { return }
        isCheckingPremierePlugin = true
        premierePluginMessage = ""
        do {
            premierePluginUpdateState = try await updateManager.premierePluginUpdateState(
                channel: appUpdateChannel
            )
        } catch {
            premierePluginUpdateState = nil
            premierePluginMessage = "无法检查插件版本：\(error.localizedDescription)"
        }
        isCheckingPremierePlugin = false
    }

    func installDaVinciScripts() {
        guard !isUpdateOperationInProgress, !isCheckingDaVinciScripts else { return }
        guard daVinciScriptsUpdateState != nil else {
            Task { [weak self] in
                await self?.refreshDaVinciScriptsStatus()
            }
            return
        }
        if case .localNewer? = daVinciScriptsUpdateState { return }
        isInstallingDaVinciScripts = true
        daVinciScriptsMessage = "正在下载、校验并安装…"
        Task { [weak self] in
            guard let self else { return }
            do {
                let version = try await updateManager.installDaVinciScripts(channel: appUpdateChannel)
                let directoryURL = await updateManager.daVinciScriptsDirectoryURL()
                let installedDirs = await updateManager.daVinciInstalledDirectoryURLs()
                let localAPIHint = localAPIEnabled
                    ? "本地接口已启用。"
                    : "请在设置中启用「本地接口」。"
                let systemInstalled = installedDirs.contains {
                    $0.path.hasPrefix("/Library/Application Support/")
                }
                let dualHint = systemInstalled ? "已安装到用户与系统 Deliver 目录。" : "已安装到用户 Deliver 目录。"
                daVinciScriptsUpdateState = .current(version)
                daVinciScriptsMessage =
                    "已安装 v\(version)：WeClawSend_Lua / WeClawSend_Python。\(dualHint)\(localAPIHint)请完全退出并重启 Resolve，在触发脚本中二选一。路径：\(Self.displayPath(directoryURL))"
                isInstallingDaVinciScripts = false
            } catch {
                isInstallingDaVinciScripts = false
                daVinciScriptsMessage = "安装失败"
                presentedError = "DaVinci 脚本安装失败：\(error.localizedDescription)"
            }
        }
    }

    func uninstallDaVinciScripts() {
        guard canUninstallDaVinciScripts else { return }
        isUninstallingDaVinciScripts = true
        daVinciScriptsMessage = "正在卸载…"
        Task { [weak self] in
            guard let self else { return }
            do {
                try await updateManager.uninstallDaVinciScripts()
                daVinciScriptsMessage = "已卸载 DaVinci 脚本，请重启 DaVinci Resolve"
                await refreshDaVinciScriptsStatus()
                isUninstallingDaVinciScripts = false
            } catch {
                isUninstallingDaVinciScripts = false
                daVinciScriptsMessage = "卸载失败"
                presentedError = "DaVinci 脚本卸载失败：\(error.localizedDescription)"
            }
        }
    }

    var canRevealDaVinciScripts: Bool {
        if isDaVinciScriptsBusy { return false }
        switch daVinciScriptsUpdateState {
        case .current?, .updateAvailable?, .localNewer?, .repairRequired?:
            return true
        case .notInstalled?, nil:
            return false
        }
    }

    func revealDaVinciScripts() {
        guard canRevealDaVinciScripts else { return }
        Task { [weak self] in
            guard let self else { return }
            let directoryURL = await updateManager.daVinciScriptsDirectoryURL()
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: directoryURL.path, isDirectory: &isDirectory),
                  isDirectory.boolValue
            else {
                presentedError = "未找到 DaVinci 脚本目录：\(Self.displayPath(directoryURL))"
                return
            }
            let scriptURLs = UpdateManager.daVinciScriptNames.map {
                directoryURL.appendingPathComponent($0)
            }.filter { FileManager.default.fileExists(atPath: $0.path) }
            if scriptURLs.isEmpty {
                NSWorkspace.shared.activateFileViewerSelecting([directoryURL])
            } else {
                NSWorkspace.shared.activateFileViewerSelecting(scriptURLs)
            }
        }
    }

    func refreshDaVinciScriptsStatus() async {
        guard !isInstallingDaVinciScripts else { return }
        isCheckingDaVinciScripts = true
        daVinciScriptsMessage = ""
        do {
            daVinciScriptsUpdateState = try await updateManager.daVinciScriptsUpdateState(
                channel: appUpdateChannel
            )
        } catch {
            daVinciScriptsUpdateState = nil
            daVinciScriptsMessage = "无法检查脚本版本：\(error.localizedDescription)"
        }
        isCheckingDaVinciScripts = false
    }

    func startMonitoringServices() {
        guard serviceMonitorTask == nil else { return }
        serviceMonitorTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                await refreshServices()
                do {
                    try await Task.sleep(for: .seconds(10))
                } catch {
                    return
                }
            }
        }
    }

    func stopMonitoringServices() {
        serviceMonitorTask?.cancel()
        serviceMonitorTask = nil
    }

    func refreshServices() async {
        let snapshot = await runtime.coordinator.snapshot()
        if bridgeStatus.isOnline {
            let newStatus = ServiceStatus.online(snapshot.queueDepth == 0 ? nil : "队列 \(snapshot.queueDepth)")
            if bridgeStatus != newStatus { bridgeStatus = newStatus }
        }

        do {
            try await runtime.weChat.validateCredentials()
            let newStatus = ServiceStatus.online(await runtime.weChat.accountID())
            if weChatStatus != newStatus { weChatStatus = newStatus }
            if let account = await runtime.weChat.accountPresenceIdentity() {
                Task { [reporter = runtime.accountPresenceReporter] in
                    await reporter.reportIfNeeded(userID: account.userID, source: account.source)
                }
            }
        } catch {
            if weChatStatus != .offline { weChatStatus = .offline }
        }
        retryWaitingWatchedFilesIfPossible()
    }

    func setInboxEnabled(_ enabled: Bool) {
        inboxEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: AppSettings.weChatInboxEnabledKey)
        restartInboxTasks()
    }

    func setInboxFileLimit(_ limit: InboxFileLimit) {
        inboxFileLimit = limit
        UserDefaults.standard.set(limit.rawValue, forKey: AppSettings.weChatInboxFileLimitKey)
    }

    var inboxStorageNotice: String? {
        if let inboxStoragePause { return inboxStoragePause }
        guard let status = inboxStorageStatus else { return nil }
        guard let free = status.freeBytes else { return InboxStoragePaths.Failure.unavailable.localizedDescription }
        if free < InboxStoragePaths.reserveBytes { return InboxStoragePaths.Failure.lowSpace.localizedDescription }
        if status.isWarning { return "保存磁盘剩余 \(formatBytes(free))，请留意空间。" }
        return nil
    }

    func setInboxDirectory(_ parent: URL?) {
        do {
            if let parent { try weChatInbox.paths.select(parent: parent) }
            else { try weChatInbox.paths.reset() }
            inboxStorageGeneration += 1
            inboxStoragePause = nil
            if let selected = try? weChatInbox.paths.current() {
                inboxStorageStatus = InboxStorageStatus(
                    directory: selected.directory, isCustom: selected.id != nil,
                    attachmentBytes: inboxStorageStatus?.attachmentBytes ?? 0,
                    freeBytes: weChatInbox.paths.freeBytes(in: selected)
                )
            }
            showTransientNotice("保存目录已更新，旧附件保留在原处")
        } catch {
            presentedError = "无法更改保存目录，请确认文件夹可写。"
        }
    }

    private func startInboxStorageMonitor() {
        guard inboxStorageTask == nil else { return }
        inboxStorageTask = Task { [weak self, store = weChatInbox] in
            while !Task.isCancelled {
                guard let generation = self?.inboxStorageGeneration,
                      let items = self?.inboxItems else { return }
                let status = await Task.detached(priority: .utility) { store.storageStatus(items: items) }.value
                if !Task.isCancelled, generation == self?.inboxStorageGeneration, self?.inboxStorageStatus != status {
                    self?.inboxStorageStatus = status
                }
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    private func restartInboxTasks() {
        inboxPollTask?.cancel()
        inboxDownloadTask?.cancel()
        let previousPoll = inboxPollTask
        let previousDownload = inboxDownloadTask
        inboxItems = weChatInbox.items()
        hasLoadedInbox = true
        inboxConnectionNotice = nil
        inboxStoragePause = nil
        inboxDownloadingID = nil
        startInboxStorageMonitor()
        guard inboxEnabled else { return }
        inboxPollTask = Task { [weak self, service = runtime.weChat] in
            await previousPoll?.value
            while !Task.isCancelled {
                do {
                    try await service.pollInbox()
                    guard !Task.isCancelled else { return }
                    self?.inboxConnectionNotice = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    if let error = error as? WeChatError, case .notLoggedIn = error {
                        self?.inboxConnectionNotice = "扫码连接后开始收件"
                    } else {
                        self?.inboxConnectionNotice = "微信收件暂时不可用，正在重试"
                    }
                    try? await Task.sleep(for: .seconds(5))
                }
            }
        }
        inboxDownloadTask = Task { [weak self, service = runtime.weChat, store = weChatInbox] in
            await previousDownload?.value
            while !Task.isCancelled {
                guard let generation = self?.inboxStorageGeneration else { return }
                let entries = await Task.detached(priority: .utility) { store.items() }.value
                guard !Task.isCancelled else { return }
                guard generation == self?.inboxStorageGeneration else { continue }
                if self?.inboxItems != entries { self?.inboxItems = entries }
                let account = await service.accountID()
                let now = Date()
                guard let item = entries.reversed().first(where: {
                    $0.isReadyToDownload(for: account, now: now)
                }) else {
                    try? await Task.sleep(for: .seconds(1))
                    continue
                }
                self?.inboxDownloadingID = item.id
                do {
                    _ = try await store.download(item, limit: self?.inboxFileLimit ?? .defaultLimit) { [weak self] fraction in
                        guard !Task.isCancelled, self?.inboxDownloadingID == item.id else { return }
                        self?.inboxDownloadFraction = fraction
                    }
                    if !Task.isCancelled { self?.inboxStoragePause = nil }
                } catch let error as InboxStoragePaths.Failure {
                    guard !Task.isCancelled else { return }
                    self?.inboxDownloadingID = nil
                    self?.inboxStoragePause = error.localizedDescription
                    try? await Task.sleep(for: .seconds(8))
                    continue
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.inboxStoragePause = nil
                    let cocoa = error as NSError
                    if cocoa.domain == NSCocoaErrorDomain && cocoa.code == NSFileWriteOutOfSpaceError {
                        self?.inboxDownloadingID = nil
                        self?.inboxStoragePause = InboxStoragePaths.Failure.lowSpace.localizedDescription
                        try? await Task.sleep(for: .seconds(8))
                        continue
                    }
                    if cocoa.domain == NSCocoaErrorDomain &&
                        [NSFileNoSuchFileError, NSFileWriteNoPermissionError, NSFileWriteVolumeReadOnlyError].contains(cocoa.code) {
                        self?.inboxDownloadingID = nil
                        self?.inboxStoragePause = InboxStoragePaths.Failure.unavailable.localizedDescription
                        try? await Task.sleep(for: .seconds(8))
                        continue
                    }
                    var failed = item
                    failed.recordDownloadFailure(error)
                    do { try store.write(failed) }
                    catch { try? await Task.sleep(for: .seconds(5)) }
                }
                guard !Task.isCancelled else { return }
                self?.inboxDownloadingID = nil
            }
        }
    }

    func setInboxPanelVisible(_ visible: Bool) {
        guard inboxPanelVisible != visible else { return }
        inboxPanelVisible = visible
        if visible { refreshInboxUnread() }
    }

    private func refreshInboxUnread() {
        if inboxPanelVisible, showsInbox, inboxReadState.markViewed(inboxItems) {
            UserDefaults.standard.set(inboxReadState.viewedIDs.sorted(), forKey: AppSettings.weChatInboxViewedIDsKey)
        }
        let count = inboxReadState.unreadCount(inboxItems)
        if inboxUnreadCount != count { inboxUnreadCount = count }
    }

    func missingInboxCopies(in items: [WeChatInboxItem]) async -> Set<String> {
        let store = weChatInbox
        return await Task.detached(priority: .utility) {
            Set(items.lazy.filter { $0.saved && store.availableFileURL($0) == nil }.map(\.id))
        }.value
    }

    func retryInboxItem(_ item: WeChatInboxItem) {
        Task { [weak self] in
            guard let self else { return }
            let account = await runtime.weChat.accountID()
            guard inboxEnabled, weChatStatus.isOnline else {
                showTransientNotice("请连接微信并恢复收件后再重试")
                return
            }
            guard item.account == account else {
                showTransientNotice("请使用收到该附件时的微信连接，或请对方重新发送")
                return
            }
            guard var pending = weChatInbox.item(id: item.id), !pending.saved,
                  pending.failure != nil, pending.reference != nil else { return }
            pending.resetDownloadRetry()
            do {
                try weChatInbox.write(pending)
                if let index = inboxItems.firstIndex(where: { $0.id == pending.id }) {
                    inboxItems[index] = pending
                }
            } catch {
                presentedError = "无法更新本机收件箱"
            }
        }
    }

    func inboxFileForAction(_ item: WeChatInboxItem) -> URL? {
        guard let url = weChatInbox.availableFileURL(item) else {
            presentedError = "本机副本已被移动或删除。如需恢复，请重新发送附件。"
            return nil
        }
        return url
    }

    func openInboxFolder() {
        do {
            let location = try weChatInbox.paths.current()
            if location.id == nil {
                try FileManager.default.createDirectory(at: location.directory, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            }
            guard (try? location.directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                  location.directory.resolvingSymlinksInPath().path == location.directory.path,
                  NSWorkspace.shared.open(location.directory) else {
                throw InboxStoragePaths.Failure.unavailable
            }
        } catch {
            presentedError = "保存目录不可用，请在设置中检查。"
        }
    }

    func revealInboxItem(_ item: WeChatInboxItem) {
        guard let url = inboxFileForAction(item) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func trashInboxItem(_ item: WeChatInboxItem) {
        guard hasLoadedScheduledSends else {
            presentedError = "正在读取待发任务，请稍后再试。"
            return
        }
        // Check references and move in the same main-actor turn so a new local
        // enqueue or basket edit cannot race between the check and the move.
        var protectedURLs = fileBaskets.baskets.flatMap(\.urls)
        protectedURLs += pendingSendSelection?.urls ?? []
        protectedURLs += pendingEnqueuePaths.keys.map { URL(fileURLWithPath: $0) }
        protectedURLs += recentTransfers.filter { $0.status == .queued || $0.status == .sending }.map(\.fileURL)
        for plan in scheduledSends where [.scheduled, .sending, .needsAttention].contains(plan.status) {
            protectedURLs += plan.remainingItems.map(\.fileURL)
        }

        do {
            try weChatInbox.trashAttachment(id: item.id, protectedURLs: protectedURLs)
            inboxStorageGeneration += 1
            inboxItems.removeAll { $0.id == item.id }
            let generation = inboxStorageGeneration
            let store = weChatInbox
            let items = inboxItems
            Task { [weak self] in
                let storage = await Task.detached(priority: .utility) { store.storageStatus(items: items) }.value
                if self?.inboxStorageGeneration == generation { self?.inboxStorageStatus = storage }
            }
            showTransientNotice("已移到废纸篓")
        } catch let error as WeChatInboxStore.TrashFailure {
            presentedError = error.localizedDescription
        } catch {
            presentedError = "无法移到废纸篓。本机副本未被永久删除。"
        }
    }

    func addInboxItemToBasket(_ item: WeChatInboxItem) {
        guard shelfEnabled, let url = inboxFileForAction(item) else { return }
        let basket = fileBaskets.recentBasketID.flatMap { fileBaskets.basket(id: $0) } ?? fileBaskets.createBasket()
        let count = basket.add(urls: [url])
        fileBaskets.markRecent(id: basket.id)
        showTransientNotice(count > 0 ? "已放进文件篮" : "文件已在文件篮中")
    }

    @discardableResult
    func send(urls: [URL]) -> Bool {
        let requests = urls.filter { url in
            (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
        .map { url in
            SendRequest(filePath: url.path, fileName: url.lastPathComponent)
        }
        guard !requests.isEmpty else { return false }

        if !weChatStatus.isOnline {
            openSettings(.connection)
            showTransientNotice("请先登录微信后再发送文件")
            return false
        }
        enqueue(requests)
        return true
    }

    func schedule(
        urls: [URL],
        at scheduledAt: Date,
        source: String = "app",
        idempotencyKey: String? = nil
    ) async throws -> ScheduledSendPlan {
        let requests = urls.filter { url in
            (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
        .map { url in
            SendRequest(filePath: url.path, fileName: url.lastPathComponent)
        }
        guard !requests.isEmpty else {
            throw ScheduledSendError.invalidRequest("没有可加入待发送的文件")
        }
        let paths = requests.map { URL(fileURLWithPath: $0.filePath).standardizedFileURL.path }
        paths.forEach { beginPendingSend($0) }
        defer { paths.forEach { finishPendingSend($0) } }
        let creation = try await runtime.coordinator.createScheduledSend(
            requests: requests,
            scheduledAt: scheduledAt,
            source: source,
            idempotencyKey: idempotencyKey
        )
        upsertScheduledSend(creation.plan)
        showTransientNotice(creation.created
            ? scheduledSendCreationNotice(for: creation.plan)
            : "该发送计划已存在")
        return creation.plan
    }

    func schedule(
        urls: [URL],
        afterDelay seconds: Int,
        source: String = "app"
    ) async throws -> ScheduledSendPlan {
        guard ScheduledSendDelay.isValid(seconds: seconds) else {
            throw ScheduledSendError.invalidRequest("延时时间无效")
        }
        return try await schedule(
            urls: urls,
            at: Date.now.addingTimeInterval(TimeInterval(seconds)),
            source: source
        )
    }

    func prepareSendTiming(urls: [URL]) {
        let files = urls.filter { url in
            (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
        guard !files.isEmpty else {
            presentedError = "没有可发送的文件"
            return
        }
        pendingSendSelection = PendingSendSelection(urls: files)
    }

    func cancelPendingSendSelection() {
        pendingSendSelection = nil
    }

    func sendPendingSelectionNow(_ selection: PendingSendSelection) {
        pendingSendSelection = nil
        send(urls: selection.urls)
    }

    func schedulePendingSelection(
        _ selection: PendingSendSelection,
        afterDelay seconds: Int
    ) {
        let paths = selection.urls.map { $0.standardizedFileURL.path }
        paths.forEach { beginPendingSend($0) }
        pendingSendSelection = nil
        Task { [weak self] in
            guard let self else { return }
            defer { paths.forEach { finishPendingSend($0) } }
            do {
                _ = try await schedule(urls: selection.urls, afterDelay: seconds)
            } catch {
                presentedError = error.localizedDescription
            }
        }
    }

    func sendScheduledNow(_ plan: ScheduledSendPlan) {
        Task { [weak self] in
            guard let self else { return }
            do {
                let updated = try await runtime.coordinator.sendScheduledNow(id: plan.id)
                if updated.status == .needsAttention {
                    showTransientNotice(updated.message ?? "发送计划需要处理")
                }
            } catch {
                presentedError = error.localizedDescription
            }
        }
    }

    func rescheduleScheduled(_ plan: ScheduledSendPlan, to scheduledAt: Date) {
        Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await runtime.coordinator.rescheduleScheduledSend(
                    id: plan.id,
                    to: scheduledAt
                )
                showTransientNotice("发送时间已更新")
            } catch {
                presentedError = error.localizedDescription
            }
        }
    }

    func cancelScheduled(_ plan: ScheduledSendPlan) {
        Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await runtime.coordinator.cancelScheduledSend(id: plan.id)
                showTransientNotice("已取消发送计划")
            } catch {
                presentedError = error.localizedDescription
            }
        }
    }

    @discardableResult
    func sendBasketItems(id: UUID) -> FileBasketSendResult {
        guard let basket = fileBaskets.basket(id: id) else { return .empty }
        let unavailableCount = basket.removeUnavailableItems()
        guard unavailableCount == 0 else {
            return .unavailableFilesRemoved(unavailableCount)
        }
        guard !basket.items.contains(where: \.isDirectory) else {
            return .requiresArchive
        }
        let didEnqueue = send(urls: basket.urls)
        if didEnqueue, shelfClearAfterSend {
            basket.clear()
        }
        if didEnqueue { return .enqueued }
        return isReady ? .empty : .loginRequired
    }

    func sendBasketArchive(id: UUID, archiveName: String) async -> FileBasketArchiveSendResult {
        guard let basket = fileBaskets.basket(id: id) else { return .empty }
        let unavailableCount = basket.removeUnavailableItems()
        guard unavailableCount == 0 else {
            return .unavailableFilesRemoved(unavailableCount)
        }
        guard !basket.items.isEmpty else { return .empty }
        guard weChatStatus.isOnline else { return .loginRequired }

        let urls = basket.urls
        archiveBuildCount += 1
        defer { archiveBuildCount -= 1 }
        let archive: FileBasketArchiveArtifact
        do {
            archive = try await Task.detached(priority: .userInitiated) {
                try FileBasketArchiver.createArchive(urls: urls, archiveName: archiveName)
            }.value
        } catch {
            return .failed(error.localizedDescription)
        }

        guard weChatStatus.isOnline else {
            FileBasketArchiver.cleanup(archive.fileURL)
            return .loginRequired
        }
        let byteCount = Int64(
            (try? archive.fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        )
        guard byteCount <= AppSettings.maxSendBytes else {
            FileBasketArchiver.cleanup(archive.fileURL)
            return .failed(
                "压缩包过大：\(formatBytes(byteCount)) > \(formatBytes(AppSettings.maxSendBytes))"
            )
        }
        guard send(urls: [archive.fileURL]) else {
            FileBasketArchiver.cleanup(archive.fileURL)
            return weChatStatus.isOnline ? .empty : .loginRequired
        }
        return .enqueued(archive.fileURL.lastPathComponent)
    }

    func scheduleBasketItems(id: UUID, afterDelay seconds: Int) async -> FileBasketScheduleResult {
        guard let basket = fileBaskets.basket(id: id) else { return .empty }
        let unavailableCount = basket.removeUnavailableItems()
        guard unavailableCount == 0 else {
            return .unavailableFilesRemoved(unavailableCount)
        }
        guard !basket.items.contains(where: \.isDirectory) else {
            return .requiresArchive
        }
        guard !basket.items.isEmpty else { return .empty }
        do {
            _ = try await schedule(
                urls: basket.urls,
                afterDelay: seconds,
                source: "file-basket"
            )
            return .scheduled
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    func scheduleBasketArchive(
        id: UUID,
        archiveName: String,
        afterDelay seconds: Int
    ) async -> FileBasketArchiveScheduleResult {
        guard let basket = fileBaskets.basket(id: id) else { return .empty }
        let unavailableCount = basket.removeUnavailableItems()
        guard unavailableCount == 0 else {
            return .unavailableFilesRemoved(unavailableCount)
        }
        guard !basket.items.isEmpty else { return .empty }

        archiveBuildCount += 1
        defer { archiveBuildCount -= 1 }
        let archive: FileBasketArchiveArtifact
        do {
            let urls = basket.urls
            archive = try await Task.detached(priority: .userInitiated) {
                try FileBasketArchiver.createArchive(urls: urls, archiveName: archiveName)
            }.value
        } catch {
            return .failed(error.localizedDescription)
        }

        do {
            _ = try await schedule(
                urls: [archive.fileURL],
                afterDelay: seconds,
                source: "file-basket"
            )
            return .scheduled(archive.fileURL.lastPathComponent)
        } catch {
            FileBasketArchiver.cleanup(archive.fileURL)
            return .failed(error.localizedDescription)
        }
    }

    func sendOpened(urls: [URL]) async {
        await startupTask?.value
        send(urls: urls)
    }

    private var pendingEnqueuePaths: [String: Int] = [:]
    private var pendingTransferPaths: [UUID: String] = [:]
    private var deferredArchiveCleanupPaths: Set<String> = []
    private var archiveBuildCount = 0

    private func beginPendingSend(_ path: String) {
        pendingEnqueuePaths[path, default: 0] += 1
    }

    private func finishPendingSend(_ path: String) {
        if let count = pendingEnqueuePaths[path], count > 1 {
            pendingEnqueuePaths[path] = count - 1
        } else {
            pendingEnqueuePaths.removeValue(forKey: path)
            if deferredArchiveCleanupPaths.remove(path) != nil {
                cleanupUnreferencedSendArchive(URL(fileURLWithPath: path))
            }
        }
    }

    private func trackSend(_ request: SendRequest) -> SendRequest {
        var tracked = request
        let id = UUID()
        let path = URL(fileURLWithPath: request.filePath).standardizedFileURL.path
        tracked.trackedTransferID = id
        pendingTransferPaths[id] = path
        beginPendingSend(path)
        return tracked
    }

    private func releaseTrackedSend(_ id: UUID) {
        if let path = pendingTransferPaths.removeValue(forKey: id) { finishPendingSend(path) }
    }

    private func submitTrackedSend(_ request: SendRequest) async throws -> SendResult {
        do {
            return try await runtime.coordinator.send(request)
        } catch {
            // A validation rejection occurs before any lifecycle event. Other errors
            // have a terminal event which owns the pending lease.
            if error is SendValidationError, let id = request.trackedTransferID {
                releaseTrackedSend(id)
            }
            throw error
        }
    }

    private func enqueue(_ requests: [SendRequest]) {
        for originalRequest in requests {
            let request = trackSend(originalRequest)
            Task { [weak self] in
                guard let self else { return }
                do {
                    _ = try await submitTrackedSend(request)
                } catch {
                    if error is SendValidationError, let parentID = request.retryParentID {
                        retriedTransferIDs.remove(parentID)
                        objectWillChange.send()
                    }
                    if !isSendCancellation(error) {
                        presentedError = sendFailureMessage(error)
                    }
                }
                await refreshServices()
            }
        }
    }

    func cancel(_ transfer: TransferRecord) {
        guard transfer.status == .queued || transfer.status == .sending else { return }
        Task {
            _ = await runtime.coordinator.cancel(transferID: transfer.id)
        }
    }

    func beginWeChatLogin() {
        guard loginTask == nil else { return }
        isLoggingIn = true
        loginStep = .scanAndConfirm
        weChatStatus = .checking
        needsVerificationCode = false
        verificationCode = ""
        loginQRCodeContent = nil
        loginMessage = "① 正在生成微信登录二维码…"
        loginTask = Task { [weak self] in
            guard let self else { return }
            do {
                loginQRCodeContent = try await runtime.weChat.startLogin()
                loginMessage = "① 使用微信扫码并在手机上确认"
                await pollLogin(runtime: runtime, verificationCode: nil)
            } catch {
                finishLogin(error: error)
            }
        }
    }

    func cancelWeChatLogin() {
        loginTask?.cancel()
        loginTask = nil
        isLoggingIn = false
        needsVerificationCode = false
        verificationCode = ""
        loginQRCodeContent = nil
        loginMessage = ""
        loginStep = nil
        Task { [weak self] in await self?.refreshServices() }
    }

    func submitVerificationCode() {
        guard loginTask == nil else { return }
        let code = verificationCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else {
            presentedError = "请输入手机微信显示的配对码"
            return
        }
        isLoggingIn = true
        needsVerificationCode = false
        loginMessage = "① 正在验证手机配对码…"
        loginTask = Task { [weak self] in
            guard let self else { return }
            await pollLogin(runtime: runtime, verificationCode: code)
        }
    }

    func revealTransfer(_ transfer: TransferRecord) {
        NSWorkspace.shared.activateFileViewerSelecting([transfer.fileURL])
    }

    private static func displayPath(_ url: URL) -> String {
        let homePath = FileManager.default.homeDirectoryForCurrentUser.path
        let path = url.path
        if path == homePath { return "~" }
        if path.hasPrefix(homePath + "/") {
            return "~" + path.dropFirst(homePath.count)
        }
        return path
    }

    func retry(_ transfer: TransferRecord) {
        guard transfer.canRetry, recentTransfers.contains(where: { $0.id == transfer.id }) else { return }
        guard weChatStatus.isOnline else {
            openSettings(.connection)
            showTransientNotice("请先登录微信后再重新发送")
            return
        }
        guard retriedTransferIDs.insert(transfer.id).inserted else { return }
        objectWillChange.send()
        enqueue([SendRequest(filePath: transfer.path, fileName: transfer.fileName, retryParentID: transfer.id)])
    }

    func wasRetried(_ transfer: TransferRecord) -> Bool {
        retriedTransferIDs.contains(transfer.id)
    }

    func canClearTransfer(_ record: TransferRecord, acknowledgingUncertainty: Bool = false) -> Bool {
        let activePlanIDs = Set(scheduledSends.filter {
            [.scheduled, .sending, .needsAttention].contains($0.status)
        }.map(\.id))
        return record.canClear(pendingRetryIDs: retriedTransferIDs, activePlanIDs: activePlanIDs,
                               plansLoaded: hasLoadedScheduledSends, acknowledgingUncertainty: acknowledgingUncertainty)
    }

    func clearTransfers(ids: Set<UUID>, acknowledgingUncertainty: Bool = false) {
        guard !ids.isEmpty else { return }
        let removedRecords = recentTransfers.filter { ids.contains($0.id) && canClearTransfer($0, acknowledgingUncertainty: acknowledgingUncertainty) }
        let removedIDs = Set(removedRecords.map(\.id))
        recentTransfers.removeAll { removedIDs.contains($0.id) }
        removedRecords.forEach {
            cleanupUnreferencedSendArchive($0.fileURL)
            cleanupManagedBasketArtifactIfUnreferenced($0.fileURL)
        }
        retriedTransferIDs.subtract(removedIDs)
        pruneQueueSelection()
        persistTransfers()
    }

    func removeFileBasket(id: UUID) {
        removeFileBaskets(ids: [id])
    }

    func removeFileBaskets(ids: [UUID]) {
        let uniqueIDs = ids.filter { fileBaskets.basket(id: $0) != nil }
        guard !uniqueIDs.isEmpty else { return }
        var artifacts: [URL] = []
        for id in uniqueIDs {
            guard let basket = fileBaskets.basket(id: id) else { continue }
            artifacts.append(contentsOf: basket.items.map(\.url))
            for var rule in folderWatchStore.rules where rule.routes.contains(where: { $0.basketID == id }) {
                for index in rule.routes.indices where rule.routes[index].basketID == id {
                    rule.routes[index].basketID = nil
                }
                _ = try? folderWatchStore.updateRule(rule)
            }
        }
        fileBaskets.removeBaskets(ids: Set(uniqueIDs))
        refreshFolderWatchService()
        artifacts.forEach { cleanupManagedBasketArtifactIfUnreferenced($0) }
    }

    private func refreshFolderWatchService() {
        guard folderWatchEnabled else {
            folderWatchStatusText = "已停用"
            folderWatchService.stop()
            return
        }
        unavailableFolderWatchRuleIDs.formIntersection(Set(folderWatchStore.rules.map(\.id)))
        let effectiveRules = folderWatchStore.rules.map { rule -> FolderWatchRule in
            guard !shelfEnabled else { return rule }
            var pausedRule = rule
            pausedRule.routes.removeAll { $0.action == .basket }
            pausedRule.enabled = pausedRule.enabled && !pausedRule.routes.isEmpty
            return pausedRule
        }
        let enabledCount = effectiveRules.filter(\.enabled).count
        let pausedBasketCount = folderWatchStore.rules.reduce(0) { count, rule in
            count + rule.routes.count { $0.action == .basket && rule.enabled && !shelfEnabled }
        }
        if pausedBasketCount > 0 {
            folderWatchStatusText = "\(pausedBasketCount) 条文件篮规则已暂停"
        } else {
            folderWatchStatusText = enabledCount == 0 ? "尚无启用规则" : "正在启动…"
        }
        folderWatchService.update(rules: effectiveRules)
    }

    private func handleWatchedFile(ruleID: UUID, url: URL) async {
        guard folderWatchEnabled,
              let rule = folderWatchStore.rule(id: ruleID),
              rule.enabled,
              let route = rule.matchingRoute(for: url) else { return }
        if route.action == .direct {
            let activeCount = folderWatchStore.records.count {
                $0.status == .waiting || $0.status == .processing || $0.status == .discovered
            }
            guard activeCount < FolderWatchStore.maximumActiveRecords else {
                folderWatchStore.appendRecord(FolderWatchRecord(
                    filePath: url.path,
                    ruleID: ruleID,
                    status: .failed,
                    message: "自动发送待处理已达 20 个，请处理后再添加文件"
                ))
                return
            }
        }
        let record = FolderWatchRecord(
            filePath: url.path,
            ruleID: ruleID,
            status: .discovered,
            message: "文件写入已完成，正在检查入口"
        )
        folderWatchStore.appendRecord(record)

        if route.action == .direct, !weChatStatus.isOnline {
            let waitingCount = folderWatchStore.records.count {
                $0.ruleID == ruleID && $0.status == .waiting
            }
            guard waitingCount < 20 else {
                folderWatchStore.updateRecord(
                    id: record.id,
                    status: .failed,
                    message: "等待发送已达 20 个，请连接微信后再添加文件"
                )
                return
            }
            folderWatchStore.updateRecord(
                id: record.id,
                status: .waiting,
                message: "等待微信连接"
            )
            startFolderWatchConnectionRetryIfNeeded()
            return
        }
        await processWatchedFile(record: record, rule: rule, route: route)
    }

    private func processWatchedFile(
        record: FolderWatchRecord,
        rule: FolderWatchRule,
        route: FolderWatchRoute
    ) async {
        let decision = await runtime.fileIntakeArbiter.claim(
            fileURL: record.fileURL,
            source: .folderWatch
        )
        guard case let .granted(claim) = decision else {
            if case let .denied(existingSource) = decision {
                folderWatchStore.updateRecord(
                    id: record.id,
                    status: .ignored,
                    message: "已由\(existingSource.displayName)接管，监控已跳过"
                )
            }
            return
        }

        do {
            try await Task.sleep(for: .milliseconds(200))
        } catch {
            await runtime.fileIntakeArbiter.release(claim)
            return
        }
        guard await runtime.fileIntakeArbiter.commit(claim) else {
            folderWatchStore.updateRecord(
                id: record.id,
                status: .ignored,
                message: "本地 API 已优先接管，监控已跳过"
            )
            return
        }
        guard folderWatchEnabled,
              let currentRule = folderWatchStore.rule(id: rule.id),
              currentRule.enabled,
              currentRule.matchingRoute(for: record.fileURL) == route else {
            folderWatchStore.updateRecord(
                id: record.id,
                status: .ignored,
                message: "监控规则已变更，本次处理已跳过"
            )
            await runtime.fileIntakeArbiter.release(claim)
            return
        }

        folderWatchStore.updateRecord(
            id: record.id,
            status: .processing,
            message: "已由文件夹监控接管"
        )
        switch route.action {
        case .direct:
            deliverWatchedFile(record: record, route: route, claim: claim)
        case .basket:
            if addWatchedFileToBasket(record: record, rule: rule, route: route) {
                await runtime.fileIntakeArbiter.complete(claim)
            } else {
                await runtime.fileIntakeArbiter.release(claim)
            }
        }
    }

    private func deliverWatchedFile(
        record: FolderWatchRecord,
        route: FolderWatchRoute,
        claim: FileIntakeClaim
    ) {
        guard route.action == .direct else { return }
        folderWatchStore.updateRecord(id: record.id, status: .processing, message: "已加入发送队列")
        let request = SendRequest(
            filePath: record.filePath,
            fileName: AppSettings.outgoingFileName(record.fileName)
        )
        let trackedRequest = trackSend(request)
        Task { [weak self, runtime] in
            guard let self else {
                await runtime.fileIntakeArbiter.release(claim)
                return
            }
            do {
                _ = try await submitTrackedSend(trackedRequest)
                folderWatchStore.updateRecord(id: record.id, status: .sent, message: "发送完成")
                await runtime.fileIntakeArbiter.complete(claim)
            } catch {
                folderWatchStore.updateRecord(
                    id: record.id,
                    status: .failed,
                    message: sendFailureMessage(error)
                )
                await runtime.fileIntakeArbiter.release(claim)
            }
            await refreshServices()
        }
    }

    private func retryWaitingWatchedFilesIfPossible() {
        guard folderWatchEnabled, weChatStatus.isOnline else { return }
        let waiting = folderWatchStore.records.filter { $0.status == .waiting }
        for record in waiting {
            guard folderWatchRetryingRecordIDs.insert(record.id).inserted else { continue }
            guard let rule = folderWatchStore.rule(id: record.ruleID),
                  rule.enabled,
                  let route = rule.matchingRoute(for: record.fileURL),
                  route.action == .direct else {
                folderWatchRetryingRecordIDs.remove(record.id)
                continue
            }
            guard FileManager.default.fileExists(atPath: record.filePath) else {
                folderWatchStore.updateRecord(
                    id: record.id,
                    status: .failed,
                    message: "等待期间文件已被移除"
                )
                folderWatchRetryingRecordIDs.remove(record.id)
                continue
            }
            Task { [weak self] in
                guard let self else { return }
                await processWatchedFile(record: record, rule: rule, route: route)
                folderWatchRetryingRecordIDs.remove(record.id)
            }
        }
    }

    private func startFolderWatchConnectionRetryIfNeeded() {
        guard folderWatchEnabled,
              folderWatchConnectionRetryTask == nil,
              folderWatchStore.records.contains(where: { $0.status == .waiting }) else {
            return
        }
        folderWatchConnectionRetryTask = Task { [weak self] in
            defer {
                self?.folderWatchConnectionRetryTask = nil
            }
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(15))
                } catch {
                    return
                }
                guard let self,
                      folderWatchEnabled,
                      folderWatchStore.records.contains(where: { $0.status == .waiting }) else {
                    return
                }
                await refreshServices()
                if weChatStatus.isOnline {
                    return
                }
            }
        }
    }

    private func addWatchedFileToBasket(
        record: FolderWatchRecord,
        rule: FolderWatchRule,
        route: FolderWatchRoute
    ) -> Bool {
        guard shelfEnabled else {
            folderWatchStore.updateRecord(
                id: record.id,
                status: .failed,
                message: "文件篮功能未启用"
            )
            return false
        }

        let basket: ShelfModel
        if let basketID = route.basketID {
            guard let selectedBasket = fileBaskets.basket(id: basketID) else {
                folderWatchStore.updateRecord(
                    id: record.id,
                    status: .failed,
                    message: "目标文件篮已不存在"
                )
                return false
            }
            basket = selectedBasket
        } else if let recentID = fileBaskets.recentBasketID,
                  let recentBasket = fileBaskets.basket(id: recentID) {
            basket = recentBasket
        } else {
            basket = fileBaskets.createBasket()
            _ = basket.rename(to: "\(rule.folderURL.lastPathComponent)监控")
        }

        if basket.items.contains(where: {
            FolderWatchRule.normalizePath($0.path) == record.filePath
        }) {
            folderWatchStore.updateRecord(
                id: record.id,
                status: .ignored,
                message: "文件已在\(basket.title)中"
            )
            return true
        }
        guard basket.add(urls: [record.fileURL]) == 1 else {
            folderWatchStore.updateRecord(
                id: record.id,
                status: .failed,
                message: "无法加入\(basket.title)"
            )
            return false
        }
        fileBaskets.markRecent(id: basket.id)
        folderWatchStore.updateRecord(
            id: record.id,
            status: .addedToBasket,
            message: "已加入\(basket.title)"
        )
        onFolderWatchFileAddedToBasket?(basket.id)
        return true
    }

    private func handleFolderWatchStatus(_ status: FolderWatchServiceStatus) {
        switch status {
        case .monitoring:
            let pausedBasketCount = folderWatchStore.rules.reduce(0) { count, rule in
                count + rule.routes.count { $0.action == .basket && rule.enabled && !shelfEnabled }
            }
            let count = folderWatchStore.rules.count {
                $0.enabled && ($0.routes.contains(where: { $0.action == .direct }) || shelfEnabled)
            }
            folderWatchStatusText = pausedBasketCount > 0
                ? "\(pausedBasketCount) 条文件篮规则已暂停"
                : (count == 0 ? "尚无启用规则" : "正在监控 \(count) 个文件夹")
        case .stopped:
            folderWatchStatusText = "已停用"
        case let .rootUnavailable(ruleID, path):
            unavailableFolderWatchRuleIDs.insert(ruleID)
            folderWatchStatusText = "部分路径不可用"
            folderWatchStore.appendRecord(FolderWatchRecord(
                filePath: path,
                ruleID: ruleID,
                status: .failed,
                message: "监控文件夹不可用"
            ))
        case let .rootAvailable(ruleID, path):
            unavailableFolderWatchRuleIDs.remove(ruleID)
            folderWatchStatusText = "监控已恢复：\(URL(fileURLWithPath: path).lastPathComponent)"
        case .eventsLost:
            folderWatchStatusText = "文件事件过多，请检查监控结果"
            showTransientNotice(folderWatchStatusText)
        case let .batchLimitExceeded(ruleID, count):
            folderWatchStatusText = "单批文件过多"
            if let rule = folderWatchStore.rule(id: ruleID) {
                folderWatchStore.appendRecord(FolderWatchRecord(
                    filePath: rule.folderPath,
                    ruleID: ruleID,
                    status: .failed,
                    message: "单批超过 20 个文件（至少 \(count) 个），超出部分未自动处理"
                ))
            }
            showTransientNotice("监控文件单批超过 20 个，已停止处理超出部分")
        case .streamCreationFailed:
            folderWatchStatusText = "监控启动失败"
            presentedError = "无法启动文件夹监控"
        }
    }

    func setMCPHTTPEnabled(_ enabled: Bool) {
        mcpHTTPEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: AppSettings.mcpHTTPEnabledKey)
        configureMCPHTTP()
    }

    private func configureMCPHTTP() {
        guard mcpHTTPEnabled, localAPIEnabled else {
            runtime.server.setMCPHTTPToken(nil)
            mcpHTTPNotice = mcpHTTPEnabled ? "先开启本地接口，HTTP MCP 才会监听。" : nil
            return
        }
        do {
            runtime.server.setMCPHTTPToken(try MCPHTTPTokenStore.token())
            mcpHTTPNotice = nil
        } catch {
            runtime.server.setMCPHTTPToken(nil)
            mcpHTTPEnabled = false
            UserDefaults.standard.set(false, forKey: AppSettings.mcpHTTPEnabledKey)
            mcpHTTPNotice = error.localizedDescription
        }
    }

    func copyMCPHTTPAddress() {
        let clipboard = NSPasteboard.general
        clipboard.clearContents()
        mcpHTTPNotice = clipboard.setString("http://127.0.0.1:\(EmbeddedBridgeServer.port)/mcp", forType: .string)
            ? "已复制本机地址。" : "无法复制本机地址。"
    }

    func copyMCPHTTPToken() {
        guard mcpHTTPEnabled, localAPIEnabled else { return }
        do {
            let secret = try MCPHTTPTokenStore.token()
            runtime.server.setMCPHTTPToken(secret)
            let clipboard = NSPasteboard.general
            let item = NSPasteboardItem()
            item.setString(secret, forType: .string)
            item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
            item.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
            clipboard.clearContents()
            guard clipboard.writeObjects([item]) else {
                mcpHTTPNotice = "无法复制令牌。"
                return
            }
            let count = clipboard.changeCount
            mcpHTTPNotice = "已复制令牌，45 秒后清除。不要贴到聊天里。"
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(45))
                if NSPasteboard.general.changeCount == count { NSPasteboard.general.clearContents() }
            }
        } catch {
            mcpHTTPNotice = error.localizedDescription
        }
    }

    func rotateMCPHTTPToken() {
        guard mcpHTTPEnabled, localAPIEnabled else { return }
        do {
            runtime.server.setMCPHTTPToken(try MCPHTTPTokenStore.token(rotate: true))
            mcpHTTPNotice = "旧令牌已失效，请重新复制。"
        } catch {
            mcpHTTPNotice = error.localizedDescription
        }
    }

    func setMCPAllowDirectSend(_ enabled: Bool) {
        mcpAllowDirectSend = enabled
        UserDefaults.standard.set(enabled, forKey: AppSettings.mcpAllowDirectSendKey)
    }

    func copyMCPConfig() {
        let clipboard = NSPasteboard.general
        clipboard.clearContents()
        mcpInstallNotice = clipboard.setString(AgentMCPInstaller.configSnippet(), forType: .string)
            ? "已复制 MCP 配置。可在其它本机 Agent 手动添加"
            : "未能写入剪贴板，请重试"
    }

    func copyMCPInstallPrompt() {
        let clipboard = NSPasteboard.general
        clipboard.clearContents()
        mcpInstallNotice = clipboard.setString(AgentMCPInstaller.installationPrompt(), forType: .string)
            ? "安装提示词已复制，粘贴到你要配置的本机 Agent 会话。"
            : "无法复制安装提示词"
    }

    func installMCP(for host: WeClawMCPHost) {
        guard !isInstallingMCP else { return }
        isInstallingMCP = true
        Task { [weak self] in
            let message = await Task.detached(priority: .utility) {
                do { return try AgentMCPInstaller.install(host) }
                catch let error as AgentInstallError { return error.localizedDescription }
                catch { return "无法写入配置，请检查权限或使用手动配置" }
            }.value
            self?.isInstallingMCP = false
            self?.mcpInstallNotice = message
        }
    }

    private func handleLocalAPIRequest(_ request: SendRequest) async throws -> LocalAPISendOutcome {
        if request.mcpMode == .direct {
            guard mcpAllowDirectSend else {
                throw BackendError.rejected("MCP 直发已关闭。可先放进文件篮，或在设置中开启直发。")
            }
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
            let file = URL(fileURLWithPath: request.filePath).standardizedFileURL
            guard (try? file.resourceValues(forKeys: keys)).map({
                $0.isRegularFile == true && $0.isSymbolicLink != true
            }) == true else { throw BackendError.rejected("请选择一个本机普通文件") }
        }
        let fileURL = URL(fileURLWithPath: request.filePath).standardizedFileURL
        beginPendingSend(fileURL.path)
        defer { finishPendingSend(fileURL.path) }
        let decision = await runtime.fileIntakeArbiter.claim(
            fileURL: fileURL,
            source: .localAPI
        )
        guard case let .granted(claim) = decision else {
            if case let .denied(existingSource) = decision {
                throw FileIntakeConflictError(existingSource: existingSource)
            }
            throw CancellationError()
        }
        guard await runtime.fileIntakeArbiter.commit(claim) else {
            throw FileIntakeConflictError(existingSource: .folderWatch)
        }

        do {
            let outcome: LocalAPISendOutcome
            let shouldSend = request.mcpMode == .direct
                || (request.mcpMode == nil && AppSettings.localAPISendBehavior == .direct)
            if shouldSend {
                if request.mcpMode == .direct, !mcpAllowDirectSend {
                    throw BackendError.rejected("MCP 直发已关闭")
                }
                outcome = .sent(try await submitTrackedSend(trackSend(request)))
            } else {
                outcome = try addLocalAPIFileToBasket(request)
            }
            await runtime.fileIntakeArbiter.complete(claim)
            return outcome
        } catch {
            await runtime.fileIntakeArbiter.release(claim)
            throw error
        }
    }

    private func addLocalAPIFileToBasket(_ request: SendRequest) throws -> LocalAPISendOutcome {
        guard shelfEnabled else {
            throw BackendError.rejected("文件篮功能未启用")
        }
        let fileURL = URL(fileURLWithPath: request.filePath).standardizedFileURL
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw BackendError.rejected("文件不存在：\(fileURL.path)")
        }
        let values = try fileURL.resourceValues(
            forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        )
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw BackendError.rejected("不是普通文件：\(fileURL.path)")
        }
        let byteCount = Int64(values.fileSize ?? 0)
        let maxSendBytes = SendCoordinator.maxSendBytes
        guard byteCount <= maxSendBytes else {
            throw BackendError.rejected(
                "文件过大：\(formatBytes(byteCount)) > \(formatBytes(maxSendBytes))"
            )
        }

        let basket: ShelfModel
        if request.mcpMode == .basket {
            let existingID = UserDefaults.standard.string(forKey: AppSettings.mcpReviewBasketIDKey)
                .flatMap { UUID(uuidString: $0) }
            if let existingID, let existing = fileBaskets.basket(id: existingID) {
                basket = existing
            } else {
                let created = fileBaskets.createBasket()
                created.rename(to: "MCP 待确认")
                UserDefaults.standard.set(created.id.uuidString, forKey: AppSettings.mcpReviewBasketIDKey)
                basket = created
            }
        } else {
            basket = fileBaskets.recentBasketID.flatMap { fileBaskets.basket(id: $0) }
                ?? fileBaskets.createBasket()
        }
        let alreadyPresent = basket.items.contains { $0.path == fileURL.path }
        if !alreadyPresent, basket.add(urls: [fileURL]) != 1 {
            throw BackendError.rejected("无法加入文件篮：\(fileURL.lastPathComponent)")
        }
        fileBaskets.markRecent(id: basket.id)
        onLocalAPIFileAddedToBasket?(basket.id)
        showTransientNotice(
            alreadyPresent
                ? "文件已在\(basket.title)中"
                : "已通过本地接口加入\(basket.title)"
        )

        let requestedName: String
        if let fileName = request.fileName, !fileName.isEmpty {
            requestedName = fileName
        } else {
            requestedName = fileURL.lastPathComponent
        }
        return .addedToBasket(
            LocalAPIBasketResult(
                status: alreadyPresent ? "already_in_basket" : "added_to_basket",
                filePath: fileURL.path,
                fileName: AppSettings.outgoingFileName(requestedName),
                size: byteCount,
                basketID: basket.id,
                basketTitle: basket.title
            )
        )
    }

    func quit() {
        inboxPollTask?.cancel()
        inboxDownloadTask?.cancel()
        inboxStorageTask?.cancel()
        runtime.server.stop()
        NSApplication.shared.terminate(nil)
    }

    private func observe(_ runtime: AppRuntime) {
        eventTask = Task { [weak self, events = runtime.coordinator.events] in
            for await event in events {
                guard let self else { return }
                switch event {
                case let .started(record):
                    insertTransfer(record)
                case let .updated(record):
                    updateTransfer(record)
                    if record.stage == .waitingForContext,
                       contextRefreshTransfers.insert(record.id).inserted {
                        showTransientNotice("请给 ClawBot 发送任意消息，收到后会自动继续发送")
                        onContextRefreshRequired?()
                    }
                case let .completed(record):
                    insertTransfer(record)
                    retireRetryParent(for: record)
                    let path = record.fileURL.standardizedFileURL.path
                    releaseTrackedSend(record.id)
                    if pendingEnqueuePaths[path] != nil {
                        deferredArchiveCleanupPaths.insert(path)
                    } else {
                        cleanupUnreferencedSendArchive(record.fileURL)
                    }
                    persistTransfers()
                    if resolveContextRefresh(for: record.id) {
                        showTransientNotice("微信会话已刷新，文件已自动重新发送")
                    }
                    noteSendResultForNotification(success: true, record: record)
                case let .failed(record):
                    insertTransfer(record)
                    retireRetryParent(for: record)
                    releaseTrackedSend(record.id)
                    persistTransfers()
                    resolveContextRefresh(for: record.id)
                    if !record.isCancelled { noteSendResultForNotification(success: false, record: record) }
                }
            }
        }

        serverStateTask = Task { [weak self, states = runtime.server.states] in
            for await state in states {
                guard let self else { return }
                switch state {
                case .starting:
                    if localAPIEnabled {
                        bridgeStatus = .checking
                    }
                case .ready:
                    if localAPIEnabled {
                        bridgeStatus = .online(nil)
                    }
                case .stopped:
                    bridgeStatus = .offline
                case let .failed(message):
                    bridgeStatus = .offline
                    if localAPIEnabled, !message.isEmpty {
                        presentedError = "本地接口：\(message)"
                    }
                }
            }
        }
    }

    private func observeScheduledSends(_ runtime: AppRuntime) {
        scheduledEventTask = Task { [weak self, coordinator = runtime.coordinator] in
            let plans = await coordinator.scheduledPlans()
            guard let self else { return }
            scheduledSends = plans
            pruneQueueSelection()
            if let error = await coordinator.scheduledPersistenceFailure() {
                hasLoadedScheduledSends = false
                presentedError = "无法读取发送计划：\(error)"
            } else {
                hasLoadedScheduledSends = true
                let preservedArchives = recentTransfers
                    .filter { $0.status != .sent }
                    .map(\.fileURL)
                    + pendingEnqueuePaths.keys.map { URL(fileURLWithPath: $0) }
                    + (pendingSendSelection?.urls ?? [])
                    + fileBaskets.baskets.flatMap { $0.items.map { URL(fileURLWithPath: $0.path) } }
                    + scheduledSends.filter { $0.status != .sent && $0.status != .cancelled }
                        .flatMap { $0.items.map(\.fileURL) }
                if archiveBuildCount == 0 {
                    FileBasketArchiver.cleanupOrphans(preserving: preservedArchives)
                }
            }

            for await event in coordinator.scheduledEvents {
                guard !Task.isCancelled else { return }
                switch event {
                case let .updated(plan):
                    upsertScheduledSend(plan)
                    if plan.status == .sent || plan.status == .cancelled {
                        plan.items.forEach { item in
                            cleanupUnreferencedSendArchive(item.fileURL)
                            cleanupManagedBasketArtifactIfUnreferenced(item.fileURL)
                        }
                    }
                }
            }
        }
    }

    private func upsertScheduledSend(_ plan: ScheduledSendPlan) {
        scheduledSends.removeAll { $0.id == plan.id }
        scheduledSends.append(plan)
        pruneQueueSelection()
    }

    @discardableResult
    private func resolveContextRefresh(for transferID: UUID) -> Bool {
        guard contextRefreshTransfers.remove(transferID) != nil else { return false }
        if contextRefreshTransfers.isEmpty {
            onContextRefreshResolved?()
        }
        return true
    }

    private func retireRetryParent(for record: TransferRecord) {
        guard let parentID = record.retryParentID else { return }
        recentTransfers.removeAll { record.supersedesFailure($0) }
        retriedTransferIDs.remove(parentID)
        pruneQueueSelection()
    }

    private func insertTransfer(_ record: TransferRecord) {
        recentTransfers.removeAll { $0.id == record.id }
        recentTransfers.insert(record, at: 0)
        let retainedIDs = Set(TransferRecord.retainedHistory(recentTransfers, limitPerOutcome: Self.maxHistoryPerOutcome, protectedFailureIDs: retriedTransferIDs).map(\.id))
        var removedArtifactURLs: [URL] = []
        recentTransfers.removeAll { transfer in
            guard transfer.isTerminal, !retainedIDs.contains(transfer.id) else { return false }
            removedArtifactURLs.append(transfer.fileURL)
            return true
        }
        removedArtifactURLs.forEach {
            cleanupUnreferencedSendArchive($0)
            cleanupManagedBasketArtifactIfUnreferenced($0)
        }
        retriedTransferIDs.formIntersection(recentTransfers.map(\.id))
    }

    private func updateTransfer(_ record: TransferRecord) {
        if let index = recentTransfers.firstIndex(where: { $0.id == record.id }) {
            recentTransfers[index] = record
        } else {
            insertTransfer(record)
        }
    }

    private func showTransientNotice(_ message: String) {
        transientNoticeTask?.cancel()
        transientNotice = message
        transientNoticeTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(3))
            } catch {
                return
            }
            guard let self, transientNotice == message else { return }
            transientNotice = nil
            transientNoticeTask = nil
        }
    }

    private func scheduledSendCreationNotice(for plan: ScheduledSendPlan) -> String {
        let base = "已加入待发送：\(scheduledSendTimeText(plan.scheduledAt)) · 需保持 App 运行"
        guard !launchAtLoginEnabled,
              !UserDefaults.standard.bool(forKey: AppSettings.scheduledSendLaunchHintShownKey)
        else { return base }
        UserDefaults.standard.set(true, forKey: AppSettings.scheduledSendLaunchHintShownKey)
        return base + "；建议开启登录时自动启动"
    }

    private func noteSendResultForNotification(success: Bool, record: TransferRecord) {
        guard sendResultNotificationsEnabled else { return }
        if !success, record.message == "发送已取消" { return }

        if success {
            sendResultNotificationBatch.recordSuccess(fileName: record.fileName)
        } else {
            sendResultNotificationBatch.recordFailure(
                fileName: record.fileName,
                message: record.message
            )
        }
        scheduleSendResultNotificationFlush()
    }

    private func scheduleSendResultNotificationFlush() {
        sendResultNotificationTask?.cancel()
        sendResultNotificationTask = Task { [weak self] in
            // Coalesce rapid multi-file completions into one stacked banner.
            do {
                try await Task.sleep(for: .milliseconds(1_200))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }

            var idleWaitRounds = 0
            while hasActiveTransfers, idleWaitRounds < 40, !Task.isCancelled {
                do {
                    try await Task.sleep(for: .milliseconds(250))
                } catch {
                    return
                }
                idleWaitRounds += 1
            }
            guard !Task.isCancelled else { return }
            do {
                try await Task.sleep(for: .milliseconds(350))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await flushSendResultNotification()
        }
    }

    private func flushSendResultNotification() async {
        let batch = sendResultNotificationBatch
        guard !batch.isEmpty else { return }
        sendResultNotificationBatch = SendResultNotificationBatch()
        sendResultNotificationTask = nil

        let center = UNUserNotificationCenter.current()
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            guard granted, sendResultNotificationsEnabled else { return }
            // Same identifier replaces the previous banner (stack / coalesce).
            center.removeDeliveredNotifications(withIdentifiers: [sendResultNotificationIdentifier])
            let content = UNMutableNotificationContent()
            content.title = Brand.name
            content.body = batch.body
            content.sound = .default
            try await center.add(
                UNNotificationRequest(
                    identifier: sendResultNotificationIdentifier,
                    content: content,
                    trigger: nil
                )
            )
        } catch {
            // Notification delivery is best-effort; transfer list remains source of truth.
        }
    }

    private func persistTransfers() {
        let finished = TransferRecord.retainedHistory(recentTransfers, limitPerOutcome: Self.maxHistoryPerOutcome, protectedFailureIDs: retriedTransferIDs)
        guard let data = try? JSONEncoder().encode(finished) else { return }
        UserDefaults.standard.set(data, forKey: recentTransfersKey)
        UserDefaults.standard.removeObject(forKey: legacyRecentTransferKey)
    }

    private func cleanupUnreferencedSendArchive(_ url: URL) {
        let path = url.standardizedFileURL.path
        guard hasLoadedScheduledSends, pendingEnqueuePaths[path] == nil,
              !(pendingSendSelection?.urls.contains { $0.standardizedFileURL.path == path } ?? false),
              !recentTransfers.contains(where: { $0.status != .sent && $0.fileURL.standardizedFileURL.path == path }),
              !fileBaskets.baskets.contains(where: { basket in basket.items.contains { URL(fileURLWithPath: $0.path).standardizedFileURL.path == path } }),
              !scheduledSends.contains(where: { plan in
                  plan.status != .sent && plan.status != .cancelled
                      && plan.items.contains { $0.fileURL.standardizedFileURL.path == path }
              }) else { return }
        FileBasketArchiver.cleanup(url)
    }

    func cleanupManagedBasketArtifactIfUnreferenced(_ url: URL) {
        let isManagedText = BasketTextClipStore.isManaged(url)
        let isManagedImage = BasketImageClipStore.isManaged(url)
        guard isManagedText || isManagedImage else { return }
        let path = url.standardizedFileURL.path
        let isInBasket = fileBaskets.baskets.contains { basket in
            basket.items.contains { URL(fileURLWithPath: $0.path).standardizedFileURL.path == path }
        }
        let isScheduled = scheduledSends.contains { plan in
            switch plan.status {
            case .scheduled, .sending, .needsAttention, .failed:
                plan.items.contains { $0.fileURL.standardizedFileURL.path == path }
            case .sent, .cancelled:
                false
            }
        }
        let isInTransferHistory = recentTransfers.contains { $0.fileURL.standardizedFileURL.path == path }
        guard hasLoadedScheduledSends, pendingEnqueuePaths[path] == nil,
              !(pendingSendSelection?.urls.contains { $0.standardizedFileURL.path == path } ?? false), !isInBasket, !isScheduled, !isInTransferHistory else { return }
        if isManagedText {
            _ = BasketTextClipStore.deleteIfManaged(url)
        } else {
            _ = BasketImageClipStore.deleteIfManaged(url)
        }
    }

    private func pollLogin(runtime: AppRuntime, verificationCode: String?) async {
        var code = verificationCode
        let startedAt = Date()
        var hasScanned = false
        do {
            while !Task.isCancelled {
                if WeChatLoginPollingPolicy.hasTimedOut(startedAt: startedAt) {
                    throw WeChatError.login(
                        WeChatLoginPollingPolicy.timeoutMessage(hasScanned: hasScanned)
                    )
                }
                let update = try await runtime.weChat.pollLogin(verificationCode: code)
                switch update {
                case .waiting:
                    loginMessage = hasScanned
                        ? "① 已扫码，等待手机确认"
                        : "① 等待微信扫码并确认"
                case .scanned:
                    hasScanned = true
                    code = nil
                    loginMessage = "① 已扫码，请在手机上确认"
                case .needsVerification:
                    needsVerificationCode = true
                    loginMessage = "请输入手机微信显示的配对码"
                    isLoggingIn = false
                    loginTask = nil
                    return
                case let .confirmed(credentials):
                    loginQRCodeContent = nil
                    loginStep = .bindConversation
                    loginMessage = "② 打开 ClawBot，发送任意一条消息完成会话绑定"
                    weChatStatus = .checking
                    needsVerificationCode = false
                    try await runtime.weChat.waitForLoginBinding(credentials: credentials)
                    loginStep = .connected
                    loginMessage = "③ 会话绑定完成"
                    isLoggingIn = false
                    loginTask = nil
                    await refreshServices()
                    return
                }
                try await Task.sleep(for: .seconds(1))
            }
        } catch is CancellationError {
            // cancelled by user
        } catch let error as URLError where error.code == .cancelled && Task.isCancelled {
            // URLSession can surface task cancellation as URLError.cancelled.
        } catch {
            finishLogin(error: error)
        }
    }

    private func finishLogin(error: Error) {
        isLoggingIn = false
        loginTask = nil
        loginQRCodeContent = nil
        loginMessage = ""
        loginStep = nil
        needsVerificationCode = false
        presentedError = error.localizedDescription
        Task { [weak self] in await self?.refreshServices() }
    }
}
