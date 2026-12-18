import Foundation
import ServiceManagement

enum SendSizeLimit: Int, CaseIterable, Identifiable, Sendable {
    case megabytes100 = 100
    case megabytes200 = 200
    case megabytes500 = 500
    case gigabyte1 = 1_024
    case gigabytes2 = 2_048

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .megabytes100: "100 MB"
        case .megabytes200: "200 MB"
        case .megabytes500: "500 MB"
        case .gigabyte1: "1 GB"
        case .gigabytes2: "2 GB"
        }
    }

    var byteCount: Int64 {
        Int64(rawValue) * 1_024 * 1_024
    }
}

enum ShelfShakeSensitivity: String, CaseIterable, Identifiable, Sendable {
    case low
    case medium
    case high

    var id: String { rawValue }

    var title: String {
        switch self {
        case .low: "低"
        case .medium: "中"
        case .high: "高"
        }
    }
}

enum SendDefaultBehavior: String, CaseIterable, Identifiable, Sendable {
    case immediate
    case askEveryTime = "ask_every_time"
    case fixedDelay = "fixed_delay"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .immediate: "立即发送"
        case .askEveryTime: "每次询问"
        case .fixedDelay: "固定延时"
        }
    }
}

enum LocalAPISendBehavior: String, CaseIterable, Identifiable, Sendable {
    case direct
    case fileBasket = "file_basket"

    var id: String { rawValue }
}

enum NotchDropBehavior: String, CaseIterable, Identifiable, Sendable {
    case choose
    case direct
    case fileBasket = "file_basket"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .choose: "每次选择"
        case .direct: "立即发送"
        case .fileBasket: "放入文件篮"
        }
    }
}

enum ScheduledSendPreset: Int, CaseIterable, Identifiable, Sendable {
    case tenSeconds = 10
    case fifteenSeconds = 15
    case thirtySeconds = 30
    case oneMinute = 60
    case twoMinutes = 120
    case threeMinutes = 180
    case fiveMinutes = 300
    case tenMinutes = 600

    var id: Int { rawValue }

    var compactTitle: String {
        switch self {
        case .tenSeconds: "10 秒"
        case .fifteenSeconds: "15 秒"
        case .thirtySeconds: "30 秒"
        case .oneMinute: "1 分钟"
        case .twoMinutes: "2 分钟"
        case .threeMinutes: "3 分钟"
        case .fiveMinutes: "5 分钟"
        case .tenMinutes: "10 分钟"
        }
    }

    var title: String { "\(compactTitle)后" }

    func scheduledAt(relativeTo now: Date = .now) -> Date {
        now.addingTimeInterval(TimeInterval(rawValue))
    }
}

enum ScheduledSendDelay {
    static let minimumSeconds = ScheduledSendPreset.tenSeconds.rawValue
    static let maximumCustomMinutes = 10_080
    static let defaultSeconds = ScheduledSendPreset.oneMinute.rawValue

    static func seconds(customMinutes: Int) -> Int? {
        guard (1...maximumCustomMinutes).contains(customMinutes) else { return nil }
        return customMinutes * 60
    }

    static func isValid(seconds: Int) -> Bool {
        (minimumSeconds...(maximumCustomMinutes * 60)).contains(seconds)
    }

    static func compactTitle(seconds: Int) -> String {
        if let preset = ScheduledSendPreset(rawValue: seconds) {
            return preset.compactTitle
        }
        if seconds.isMultiple(of: 60) {
            return "\(seconds / 60) 分钟"
        }
        return "\(seconds) 秒"
    }
}

enum AppSettings {
    static let autoRenameMP4Key = "AutoRenameMP4ToM4V"
    static let cdnUploadUsesSystemProxyKey = "CDNUsesSystemProxy"
    static let localAPIEnabledKey = "LocalAPIEnabled"
    static let localAPISendBehaviorKey = "LocalAPISendBehavior"
    static let sendResultNotificationsEnabledKey = "SendResultNotificationsEnabled"
    static let sendSizeLimitMegabytesKey = "SendSizeLimitMegabytes"
    static let sendDefaultBehaviorKey = "SendDefaultBehavior"
    static let sendDefaultDelaySecondsKey = "SendDefaultDelaySeconds"
    static let scheduledSendLaunchHintShownKey = "ScheduledSendLaunchHintShown"
    static let migrateLaunchAtLoginKey = "MigrateLaunchAtLogin"
    static let launchMigrationCompleteKey = "LaunchAtLoginMigrationComplete"
    static let portfolioSeenVersionKey = "PortfolioSeenVersion"
    static let appUpdateNoticeSeenVersionKey = "AppUpdateNoticeSeenVersion"
    static let appUpdateChannelKey = "AppUpdateChannel"
    static let updateCheckCountLastReportedAtKey = "UpdateCheckCountLastReportedAt"
    // Only an upgrade sentinel; never reads the retired provider's account files.
    private static let legacyCredentialSourceKey = "WeChatCredentialSource"
    static var requiresIndependentWeChatLogin: Bool {
        UserDefaults.standard.string(forKey: legacyCredentialSourceKey) == "openClaw"
    }
    static func completeIndependentWeChatLogin() {
        UserDefaults.standard.removeObject(forKey: legacyCredentialSourceKey)
        UserDefaults.standard.removeObject(forKey: "OpenClawAccountID")
    }

    static let mcpReviewBasketIDKey = "MCPReviewBasketID"
    static let mcpHTTPEnabledKey = "MCPHTTPEnabled"
    static let mcpAllowDirectSendKey = "MCPAllowDirectSend"
    static let weChatInboxEnabledKey = "WeChatInboxEnabled"
    static let weChatInboxViewedIDsKey = "WeChatInboxViewedIDs"
    static let weChatInboxFileLimitKey = "WeChatInboxFileLimitMiB"
    static let shelfEnabledKey = "ShelfEnabled"
    static let notchDropZoneEnabledKey = "NotchDropZoneEnabled"
    static let notchDropBehaviorKey = "NotchDropBehavior"
    static let shelfShakeToOpenEnabledKey = "ShelfShakeToOpenEnabled"
    static let shelfShakeSensitivityKey = "ShelfShakeSensitivity"
    static let shelfGlobalShortcutEnabledKey = "ShelfGlobalShortcutEnabled"
    static let shelfGlobalShortcutKeyCodeKey = "ShelfGlobalShortcutKeyCode"
    static let shelfGlobalShortcutModifiersKey = "ShelfGlobalShortcutModifiers"
    static let shelfGlobalShortcutLabelKey = "ShelfGlobalShortcutLabel"
    static let finderSendShortcutEnabledKey = "FinderSendShortcutEnabled"
    static let finderSendShortcutKeyCodeKey = "FinderSendShortcutKeyCode"
    static let finderSendShortcutModifiersKey = "FinderSendShortcutModifiers"
    static let finderSendShortcutLabelKey = "FinderSendShortcutLabel"
    static let finderBasketShortcutEnabledKey = "FinderBasketShortcutEnabled"
    static let finderBasketShortcutKeyCodeKey = "FinderBasketShortcutKeyCode"
    static let finderBasketShortcutModifiersKey = "FinderBasketShortcutModifiers"
    static let finderBasketShortcutLabelKey = "FinderBasketShortcutLabel"
    static let finderShortcutDefaultsVersionKey = "FinderShortcutDefaultsVersion"
    static let shelfAlwaysOnTopKey = "ShelfAlwaysOnTop"
    static let shelfKeepItemsOnCloseKey = "ShelfKeepItemsOnClose"
    static let shelfAutoNameKey = "ShelfAutoName"
    static let shelfRestoreOnLaunchKey = "ShelfRestoreOnLaunch"
    static let shelfClearAfterSendKey = "ShelfClearAfterSend"
    static let shelfStoredItemsKey = "ShelfStoredItems"
    static let shelfWindowOriginKey = "ShelfWindowOrigin"
    static let fileBasketArchiveKey = "FileBasketArchive"
    static let folderWatchEnabledKey = "FolderWatchEnabled"

    private static func bool(forKey key: String, default defaultValue: Bool) -> Bool {
        guard UserDefaults.standard.object(forKey: key) != nil else { return defaultValue }
        return UserDefaults.standard.bool(forKey: key)
    }

    static var localAPIEnabled: Bool {
        guard UserDefaults.standard.object(forKey: localAPIEnabledKey) != nil else { return false }
        return UserDefaults.standard.bool(forKey: localAPIEnabledKey)
    }

    static var localAPISendBehavior: LocalAPISendBehavior {
        guard let stored = UserDefaults.standard.string(forKey: localAPISendBehaviorKey) else {
            return .direct
        }
        return LocalAPISendBehavior(rawValue: stored) ?? .direct
    }

    static var folderWatchEnabled: Bool {
        bool(forKey: folderWatchEnabledKey, default: false)
    }

    /// Default on: users can turn off system banners for send results.
    static var sendResultNotificationsEnabled: Bool {
        guard UserDefaults.standard.object(forKey: sendResultNotificationsEnabledKey) != nil else {
            return true
        }
        return UserDefaults.standard.bool(forKey: sendResultNotificationsEnabledKey)
    }

    static var sendSizeLimit: SendSizeLimit {
        let stored = UserDefaults.standard.integer(forKey: sendSizeLimitMegabytesKey)
        return SendSizeLimit(rawValue: stored) ?? .megabytes200
    }

    static var sendDefaultBehavior: SendDefaultBehavior {
        guard let stored = UserDefaults.standard.string(forKey: sendDefaultBehaviorKey) else {
            return .immediate
        }
        return SendDefaultBehavior(rawValue: stored) ?? .immediate
    }

    static var sendDefaultDelaySeconds: Int {
        let stored = UserDefaults.standard.integer(forKey: sendDefaultDelaySecondsKey)
        return ScheduledSendDelay.isValid(seconds: stored)
            ? stored
            : ScheduledSendDelay.defaultSeconds
    }

    static var maxSendBytes: Int64 {
        sendSizeLimit.byteCount
    }

    static func appUpdateChannel(default defaultChannel: AppUpdateChannel) -> AppUpdateChannel {
        guard let stored = UserDefaults.standard.string(forKey: appUpdateChannelKey) else {
            return defaultChannel
        }
        return AppUpdateChannel(rawValue: stored) ?? defaultChannel
    }

    static var shelfEnabled: Bool {
        bool(forKey: shelfEnabledKey, default: true)
    }

    static var notchDropZoneEnabled: Bool {
        bool(forKey: notchDropZoneEnabledKey, default: true)
    }

    static var notchDropBehavior: NotchDropBehavior {
        let behavior = UserDefaults.standard.string(forKey: notchDropBehaviorKey)
            .flatMap(NotchDropBehavior.init(rawValue:))
            ?? .choose
        return behavior == .fileBasket && !shelfEnabled ? .direct : behavior
    }

    static var shelfShakeToOpenEnabled: Bool {
        bool(forKey: shelfShakeToOpenEnabledKey, default: true)
    }

    static var shelfShakeSensitivity: ShelfShakeSensitivity {
        guard let stored = UserDefaults.standard.string(forKey: shelfShakeSensitivityKey) else {
            return .medium
        }
        return ShelfShakeSensitivity(rawValue: stored) ?? .medium
    }

    static var shelfGlobalShortcutEnabled: Bool {
        bool(forKey: shelfGlobalShortcutEnabledKey, default: true)
    }

    static var shelfGlobalShortcut: ShelfGlobalShortcut {
        globalShortcut(
            keyCodeKey: shelfGlobalShortcutKeyCodeKey,
            modifiersKey: shelfGlobalShortcutModifiersKey,
            labelKey: shelfGlobalShortcutLabelKey,
            default: .default
        )
    }

    static var finderSendShortcutEnabled: Bool {
        bool(forKey: finderSendShortcutEnabledKey, default: true)
    }

    static var finderSendShortcut: ShelfGlobalShortcut {
        migrateFinderShortcutDefaultsIfNeeded()
        return globalShortcut(
            keyCodeKey: finderSendShortcutKeyCodeKey,
            modifiersKey: finderSendShortcutModifiersKey,
            labelKey: finderSendShortcutLabelKey,
            default: .finderSendDefault
        )
    }

    static var finderBasketShortcutEnabled: Bool {
        bool(forKey: finderBasketShortcutEnabledKey, default: true)
    }

    static var finderBasketShortcut: ShelfGlobalShortcut {
        migrateFinderShortcutDefaultsIfNeeded()
        return globalShortcut(
            keyCodeKey: finderBasketShortcutKeyCodeKey,
            modifiersKey: finderBasketShortcutModifiersKey,
            labelKey: finderBasketShortcutLabelKey,
            default: .finderBasketDefault
        )
    }

    private static func globalShortcut(
        keyCodeKey: String,
        modifiersKey: String,
        labelKey: String,
        default defaultShortcut: ShelfGlobalShortcut
    ) -> ShelfGlobalShortcut {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: keyCodeKey) != nil,
              defaults.object(forKey: modifiersKey) != nil,
              let shortcut = ShelfGlobalShortcut(
                  keyCode: UInt32(defaults.integer(forKey: keyCodeKey)),
                  modifiers: UInt32(defaults.integer(forKey: modifiersKey)),
                  keyLabel: defaults.string(forKey: labelKey)
              )
        else {
            return defaultShortcut
        }
        return shortcut
    }

    private static func migrateFinderShortcutDefaultsIfNeeded() {
        let defaults = UserDefaults.standard
        guard defaults.integer(forKey: finderShortcutDefaultsVersionKey) < 2 else { return }
        migrateStoredShortcut(
            legacy: .legacyFinderSendDefault,
            keyCodeKey: finderSendShortcutKeyCodeKey,
            modifiersKey: finderSendShortcutModifiersKey,
            labelKey: finderSendShortcutLabelKey,
            defaults: defaults
        )
        migrateStoredShortcut(
            legacy: .legacyFinderBasketDefault,
            keyCodeKey: finderBasketShortcutKeyCodeKey,
            modifiersKey: finderBasketShortcutModifiersKey,
            labelKey: finderBasketShortcutLabelKey,
            defaults: defaults
        )
        defaults.set(2, forKey: finderShortcutDefaultsVersionKey)
    }

    private static func migrateStoredShortcut(
        legacy: ShelfGlobalShortcut,
        keyCodeKey: String,
        modifiersKey: String,
        labelKey: String,
        defaults: UserDefaults
    ) {
        guard defaults.object(forKey: keyCodeKey) != nil,
              defaults.object(forKey: modifiersKey) != nil,
              ShelfGlobalShortcut(
                  keyCode: UInt32(defaults.integer(forKey: keyCodeKey)),
                  modifiers: UInt32(defaults.integer(forKey: modifiersKey)),
                  keyLabel: defaults.string(forKey: labelKey)
              ) == legacy
        else { return }
        defaults.removeObject(forKey: keyCodeKey)
        defaults.removeObject(forKey: modifiersKey)
        defaults.removeObject(forKey: labelKey)
    }

    static var shelfAlwaysOnTop: Bool {
        bool(forKey: shelfAlwaysOnTopKey, default: true)
    }

    static var shelfKeepItemsOnClose: Bool {
        bool(forKey: shelfKeepItemsOnCloseKey, default: true)
    }

    static var shelfRestoreOnLaunch: Bool {
        shelfRestoreOnLaunch(in: .standard)
    }

    static func shelfRestoreOnLaunch(in defaults: UserDefaults) -> Bool {
        guard defaults.object(forKey: shelfRestoreOnLaunchKey) != nil else { return true }
        return defaults.bool(forKey: shelfRestoreOnLaunchKey)
    }

    static var shelfClearAfterSend: Bool {
        bool(forKey: shelfClearAfterSendKey, default: true)
    }

    /// 默认关闭：CDN 上传默认直连，不经过 macOS 系统代理。
    static var cdnUploadUsesSystemProxy: Bool {
        bool(forKey: cdnUploadUsesSystemProxyKey, default: false)
    }

    static func outgoingFileName(_ fileName: String) -> String {
        guard
            UserDefaults.standard.bool(forKey: autoRenameMP4Key),
            (fileName as NSString).pathExtension.caseInsensitiveCompare("mp4") == .orderedSame
        else {
            return fileName
        }
        return (fileName as NSString).deletingPathExtension + ".m4v"
    }
}

@MainActor
enum LaunchAtLogin {
    enum Transition: Equatable {
        case none
        case register
        case unregister
        case unsupported
    }

    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static var requiresApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    static func setEnabled(_ enabled: Bool) throws {
        let service = SMAppService.mainApp
        switch transition(for: service.status, enabled: enabled) {
        case .register:
            try service.register()
        case .unregister:
            try service.unregister()
        case .none:
            break
        case .unsupported:
            throw CocoaError(.featureUnsupported)
        }
    }

    nonisolated static func transition(for status: SMAppService.Status, enabled: Bool) -> Transition {
        if enabled {
            switch status {
            case .notRegistered, .notFound: .register
            case .enabled, .requiresApproval: .none
            @unknown default: .unsupported
            }
        } else {
            switch status {
            case .enabled, .requiresApproval: .unregister
            case .notRegistered, .notFound: .none
            @unknown default: .unsupported
            }
        }
    }

    static func migrateIfRequested() throws {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: AppSettings.migrateLaunchAtLoginKey) else { return }
        defer { defaults.removeObject(forKey: AppSettings.migrateLaunchAtLoginKey) }
        try setEnabled(true)
        guard isEnabled else {
            throw CocoaError(.featureUnsupported)
        }
        defaults.set(true, forKey: AppSettings.launchMigrationCompleteKey)
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
