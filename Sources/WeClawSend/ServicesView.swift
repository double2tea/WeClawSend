import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

struct ServicesView: View {
    @ObservedObject var model: AppModel
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsDefaultDelayPicker = false
    @State private var hoveredPage: WeClawSettingsPage?
    private static let qrContext = CIContext()

    private var page: WeClawSettingsPage {
#if DEBUG
        if let raw = ProcessInfo.processInfo.environment["WECLAW_SETTINGS_QA_PAGE"],
           let debugPage = WeClawSettingsPage(rawValue: raw) { return debugPage }
#endif
        return model.settingsPage
    }

    var body: some View {
        VStack(spacing: 0) {
            PanelPageHeader(title: "设置", back: { model.showsServices = false }) { EmptyView() }
            Divider().opacity(0.45)
            HStack(spacing: 0) {
                sidebar
                Divider().opacity(0.55)
                VStack(spacing: 0) {
                    detailHeader
                    settingsContent
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }
        }
        .onAppear {
            model.refreshLaunchAtLogin()
        }
        .sheet(isPresented: $showsDefaultDelayPicker) {
            ScheduledSendCustomDelayPicker(
                title: "固定延时",
                itemDescription: "主界面点击选择与文件篮主按钮将使用这个延时",
                initialMinutes: max(1, model.sendDefaultDelaySeconds / 60)
            ) { seconds in
                model.setSendDefaultDelaySeconds(seconds)
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 13) {
            ForEach(WeClawSettingsPage.Group.allCases) { group in
                VStack(alignment: .leading, spacing: 3) {
                    Text(group.rawValue)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 9)
                        .padding(.bottom, 2)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(group.pages) { option in
                        sidebarButton(option)
                    }
                }
            }
            Spacer(minLength: 4)
            footer
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 14)
        .frame(width: 112)
        .frame(maxHeight: .infinity)
        .background(Brand.surface.opacity(0.50))
    }

    private func sidebarButton(_ option: WeClawSettingsPage) -> some View {
        let selected = page == option
        return Button {
            model.settingsPage = option
        } label: {
            HStack(spacing: 8) {
                Image(systemName: option.systemImage)
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 15)
                    .accessibilityHidden(true)
                Text(option.title)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                Spacer(minLength: 1)
            }
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .padding(.horizontal, 9)
            .frame(height: 31, alignment: .leading)
            .background {
                if selected || hoveredPage == option {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(selected ? Brand.tabPillFill : Color.primary.opacity(0.05))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { hoveredPage = option }
            else if hoveredPage == option { hoveredPage = nil }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var detailHeader: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text(page.title)
                    .font(.system(size: 20, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(page.subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if page == .connection || page == .integrations || page == .application {
                Button {
                    Task {
                        if page == .application {
                            await model.refreshAllUpdateStatuses(forceRefresh: true)
                        } else {
                            await model.refreshServices()
                        }
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(PanelActionStyle(role: .quiet, iconOnly: true))
                .help(page == .application ? "刷新更新状态" : "刷新连接状态")
                .accessibilityLabel(page == .application ? "刷新更新状态" : "刷新连接状态")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 17)
        .padding(.top, 14)
        .padding(.bottom, 11)
    }

    @ViewBuilder
    private var settingsContent: some View {
        if page == .conversion {
            BasketConversionSettingsView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 10) {
                    switch page {
                    case .connection:
                        weChatSection
                    case .inbox:
                        inboxSettingsSection
                    case .sending:
                        sendSettingsSection
                        advancedSendSection
                    case .baskets:
                        shelfSettingsSection
                    case .monitoring:
                        folderWatchSettingsSection
                    case .integrations:
                        mcpIntegrationSection
                        localAPISection
                        editorIntegrationsSection
                    case .application:
                        appBehaviorSection
                        updatesSection
                        feedbackSection
                        quitSection
                    case .conversion:
                        EmptyView()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 1)
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(CompactScrollViewConfigurator())
            .id(page)
        }
    }

    private var weChatSection: some View {
        compactCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    statusDot(weChatStatusColor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("微信登录")
                            .font(.system(size: 12, weight: .semibold))
                        Text(weChatSubtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 6)
                    if model.isLoggingIn || model.loginQRCodeContent != nil || model.needsVerificationCode {
                        Button("取消") {
                            model.cancelWeChatLogin()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    } else {
                        Button(model.weChatStatus.isOnline ? "重新登录" : "扫码登录") {
                            model.beginWeChatLogin()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }

                if model.loginStep != nil || model.isLoggingIn || !model.weChatStatus.isOnline {
                    Divider().opacity(0.35)
                }

                if let loginStep = model.loginStep {
                    VStack(alignment: .leading, spacing: 5) {
                        loginStepRow(
                            number: 1,
                            title: "使用微信扫码并确认",
                            step: .scanAndConfirm,
                            current: loginStep
                        )
                        loginStepRow(
                            number: 2,
                            title: "在 ClawBot 发送任意消息，完成会话绑定",
                            step: .bindConversation,
                            current: loginStep
                        )
                        loginStepRow(
                            number: 3,
                            title: "会话绑定完成",
                            step: .connected,
                            current: loginStep
                        )
                    }
                    .padding(9)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.primary.opacity(0.035))
                    )
                    .transition(.opacity.combined(with: .offset(y: -4)))
                }

                if let content = model.loginQRCodeContent,
                   let image = qrCodeImage(content) {
                    VStack(spacing: 8) {
                        Image(nsImage: image)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 132, height: 132)
                            .padding(8)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .opacity.combined(with: .scale(scale: 0.92))
                            )

                        Text(model.loginMessage)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)

                        if model.needsVerificationCode {
                            HStack(spacing: 6) {
                                TextField("配对码", text: $model.verificationCode)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11))
                                    .frame(width: 100)
                                    .onSubmit { model.submitVerificationCode() }
                                Button("确认") {
                                    model.submitVerificationCode()
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(Brand.action)
                                .controlSize(.mini)
                                .disabled(
                                    model.verificationCode
                                        .trimmingCharacters(in: .whitespacesAndNewlines)
                                        .isEmpty
                                )
                            }
                        } else if model.isLoggingIn {
                            ProgressView()
                                .controlSize(.mini)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .transition(.opacity.combined(with: .offset(y: 4)))
                } else if model.isLoggingIn {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text(model.loginMessage.isEmpty ? "正在生成二维码…" : model.loginMessage)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    .transition(.opacity)
                } else if !model.weChatStatus.isOnline {
                    if AppSettings.requiresIndependentWeChatLogin {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Brand.warning)
                                .padding(.top, 1)
                            Text("旧版 OpenClaw 登录已停用，请重新扫码。自动投递已暂停，请核对账号后再开启。")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Brand.warning.opacity(0.1))
                        )
                        .transition(.opacity)
                    } else {
                        Text("登录后可从菜单栏拖放文件发送到微信。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .transition(.opacity)
                    }
                }

                if model.weChatStatus.isOnline {
                    Divider().opacity(0.35)
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "arrow.clockwise.circle")
                            .font(.system(size: 11))
                            .foregroundStyle(Brand.warning)
                        Text("微信限制发送时，App 会提示你给 ClawBot 发一条消息；收到后会自动重试。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : Brand.Motion.quick, value: model.loginStep)
            .animation(reduceMotion ? nil : Brand.Motion.quick, value: model.isLoggingIn)
            .animation(reduceMotion ? nil : Brand.Motion.quick, value: model.weChatStatus.isOnline)
        }
    }

    private var inboxSettingsSection: some View {
        compactCard {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("接收与存储")
                        .font(.system(size: 11.5, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("打开收件箱") {
                        model.showsServices = false
                        model.showsInbox = true
                    }
                    .buttonStyle(PanelActionStyle(role: .tonal))
                }
                settingRow(
                    icon: "tray.and.arrow.down",
                    title: "在本机收件",
                    subtitle: "接收发给 ClawBot 的附件。关闭后保留已收文件。",
                    isOn: Binding(
                        get: { model.inboxEnabled },
                        set: { model.setInboxEnabled($0) }
                    )
                )
                Divider().opacity(0.45)
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("新附件保存到")
                            .font(.system(size: 11.5, weight: .semibold))
                        if let location = model.inboxStorageStatus?.directory {
                            Text((location.path as NSString).abbreviatingWithTildeInPath)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(location.path)
                        }
                    }
                    Spacer(minLength: 4)
                    Button("更改…", action: chooseInboxDirectory)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    if model.inboxStorageStatus?.isCustom == true {
                        Button("用默认") { model.setInboxDirectory(nil) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                if let storage = model.inboxStorageStatus {
                    Text("已收附件占用 \(formatBytes(storage.attachmentBytes)) · " +
                         (storage.freeBytes.map { "目标磁盘剩余 \(formatBytes($0))" } ?? "保存目录不可用"))
                        .font(.system(size: 11))
                        .foregroundStyle(storage.isWarning ? Brand.warning : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Text("单件大小上限")
                        .font(.system(size: 11.5))
                    Spacer()
                    Menu(model.inboxFileLimit.title) {
                        ForEach(InboxFileLimit.allCases, id: \.self) { limit in
                            Button {
                                model.setInboxFileLimit(limit)
                            } label: {
                                if limit == model.inboxFileLimit {
                                    Label(limit.title, systemImage: "checkmark")
                                } else {
                                    Text(limit.title)
                                }
                            }
                        }
                    }
                    .accessibilityLabel("单件大小上限")
                    .accessibilityValue(model.inboxFileLimit.title)
                    .controlSize(.small)
                    .fixedSize()
                }
                Text("更改目录不会搬动旧附件。低于 5 GiB 时提醒，下载会为磁盘留出至少 2 GiB。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func chooseInboxDirectory() {
        let panel = NSOpenPanel()
        panel.title = "选择微信附件保存位置"
        panel.prompt = "选用"
        panel.message = "将在选定位置创建「WeClaw 附件」文件夹。只影响之后下载的附件，旧文件不搬动。"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.setInboxDirectory(url)
    }

    private var appBehaviorSection: some View {
        settingsGroup("启动与运行") {
            settingRow(
                icon: "power",
                title: "登录时自动启动",
                subtitle: "开机后菜单栏自动运行",
                isOn: Binding(
                    get: { model.launchAtLoginEnabled },
                    set: { model.setLaunchAtLogin($0) }
                )
            )

            if model.launchAtLoginRequiresApproval {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Brand.warning)
                    Text("已被系统阻止，请在「登录项」中允许。")
                        .font(.system(size: 11))
                        .foregroundStyle(Brand.warning)
                    Spacer(minLength: 4)
                    Button("打开") {
                        model.openLoginItemsSettings()
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                }
                .padding(.vertical, 4)
            }


        }
    }

    private var sendSettingsSection: some View {
        settingsGroup("发送偏好") {
            HStack(spacing: 8) {
                Image(systemName: "clock")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.primary.opacity(0.05)))
                VStack(alignment: .leading, spacing: 1) {
                    Text("默认发送方式")
                        .font(.system(size: 11.5, weight: .medium))
                    Text(defaultSendBehaviorSubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Picker("默认发送方式", selection: Binding(
                    get: { model.sendDefaultBehavior },
                    set: { model.setSendDefaultBehavior($0) }
                )) {
                    ForEach(SendDefaultBehavior.allCases) { behavior in
                        Text(behavior.title).tag(behavior)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .frame(width: 94)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 2)

            if model.sendDefaultBehavior == .fixedDelay {
                HStack(spacing: 8) {
                    Image(systemName: "timer")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.primary.opacity(0.05)))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("固定延时")
                            .font(.system(size: 11.5, weight: .medium))
                        Text("仅影响主界面点击选择与文件篮")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Menu {
                        ForEach(ScheduledSendPreset.allCases) { preset in
                            Button(preset.compactTitle) {
                                model.setSendDefaultDelaySeconds(preset.rawValue)
                            }
                        }
                        Divider()
                        Button("自定义分钟…") {
                            showsDefaultDelayPicker = true
                        }
                    } label: {
                        Text(ScheduledSendDelay.compactTitle(seconds: model.sendDefaultDelaySeconds))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Brand.accent)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.visible)
                    .fixedSize()
                }
                .padding(.top, 7)
            }

            Divider().opacity(0.35).padding(.vertical, 6)

            HStack(spacing: 8) {
                Image(systemName: "externaldrive")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.primary.opacity(0.05)))
                VStack(alignment: .leading, spacing: 1) {
                    Text("发送文件上限")
                        .font(.system(size: 11.5, weight: .medium))
                    Text("较大文件仍可能被微信服务拒绝")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Picker("发送文件上限", selection: Binding(
                    get: { model.sendSizeLimit },
                    set: { model.setSendSizeLimit($0) }
                )) {
                    ForEach(SendSizeLimit.allCases) { limit in
                        Text(limit.title).tag(limit)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .frame(width: 92)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 2)

            settingsDivider

            settingRow(
                icon: "bell",
                title: "发送结果通知",
                subtitle: "系统横幅；多文件合并为一条，不逐条刷屏",
                isOn: Binding(
                    get: { model.sendResultNotificationsEnabled },
                    set: { model.setSendResultNotificationsEnabled($0) }
                )
            )
        }
    }

    private var advancedSendSection: some View {
        settingsGroup("兼容与网络") {
            settingRow(
                icon: "film",
                title: "发送时 .mp4 显示为 .m4v",
                subtitle: "只改微信附件名，不改本地文件",
                isOn: Binding(
                    get: { model.autoRenameMP4ToM4V },
                    set: { model.setAutoRenameMP4ToM4V($0) }
                )
            )

            settingsDivider

            settingRow(
                icon: "network",
                title: "上传时使用系统代理",
                subtitle: "默认直连上传；仅在必须经代理访问时开启",
                isOn: Binding(
                    get: { model.cdnUploadUsesSystemProxy },
                    set: { model.setCDNUsesSystemProxy($0) }
                )
            )
        }
    }

    private var defaultSendBehaviorSubtitle: String {
        switch model.sendDefaultBehavior {
        case .immediate:
            "点击选择与文件篮主按钮直接发送"
        case .askEveryTime:
            "选好文件后再选择立即或延时"
        case .fixedDelay:
            "默认延时 \(ScheduledSendDelay.compactTitle(seconds: model.sendDefaultDelaySeconds))；拖入仍立即发送"
        }
    }

    private var localAPISection: some View {
        compactCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    statusDot(bridgeStatusColor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("本地接口")
                            .font(.system(size: 12, weight: .semibold))
                        Text(bridgeSubtitle)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 6)
                    Text(bridgeStatusLabel)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.primary.opacity(0.05)))
                }

                Divider().opacity(0.35).padding(.vertical, 6)

                settingRow(
                    icon: "network",
                    title: "启用本地接口",
                    subtitle: "供 Premiere、DaVinci 和本机脚本调用",
                    isOn: Binding(
                        get: { model.localAPIEnabled },
                        set: { model.setLocalAPIEnabled($0) }
                    )
                )

                Divider().opacity(0.35).padding(.vertical, 6)

                settingRow(
                    icon: "tray.and.arrow.down",
                    title: "API 文件先进入文件篮",
                    subtitle: localAPISendBehaviorSubtitle,
                    isOn: Binding(
                        get: { model.localAPISendBehavior == .fileBasket },
                        set: { enabled in
                            model.setLocalAPISendBehavior(enabled ? .fileBasket : .direct)
                        }
                    )
                )
                .disabled(!model.shelfEnabled)
                .opacity(model.shelfEnabled ? 1 : 0.55)

                Divider().opacity(0.35).padding(.vertical, 6)
                HStack(spacing: 8) {
                    Image(systemName: "terminal")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.primary.opacity(0.05)))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("终端命令 weclaw")
                            .font(.system(size: 11.5, weight: .medium))
                        Text(model.isInstallingCLI ? "正在安装…" : model.cliInstallStatus.description)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button(model.cliInstallStatus == .installed ? "重新检查" : "安装 / 重试") {
                        model.installCLI()
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.isInstallingCLI || model.cliInstallStatus == .unavailable)
                    .controlSize(.mini)
                }

                Text("菜单栏发送不依赖此接口。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
            }
        }
    }

    private var mcpIntegrationSection: some View {
        compactCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "cpu")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.primary.opacity(0.05)))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("微信 MCP")
                            .font(.system(size: 12, weight: .semibold))
                        Text("读取本机收件箱；待发送文件默认放进文件篮")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 6)
                    Button {
                        model.copyMCPConfig()
                    } label: {
                        Label("复制配置", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("复制 stdio JSON，供其它本机 Agent 手动添加")
                }

                Button {
                    model.copyMCPInstallPrompt()
                } label: {
                    Label("复制安装提示词", systemImage: "text.badge.plus")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("粘贴到目标本机 Agent 会话，代你配置 WeClaw MCP")

                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)],
                    spacing: 6
                ) {
                    ForEach(WeClawMCPHost.allCases) { host in
                        mcpHostButton(host)
                    }
                }

                if let notice = model.mcpInstallNotice {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .padding(.top, 1)
                        Text(notice)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Brand.surfaceElevated)
                    )
                }

                Divider().opacity(0.35).padding(.vertical, 2)

                settingRow(
                    icon: "paperplane",
                    title: "允许 MCP 直接发送",
                    subtitle: "关闭时只把文件放进文件篮，不会发到微信",
                    isOn: Binding(
                        get: { model.mcpAllowDirectSend },
                        set: { model.setMCPAllowDirectSend($0) }
                    )
                )
            }
        }
    }

    private func mcpHostButton(_ host: WeClawMCPHost) -> some View {
        Button {
            model.installMCP(for: host)
        } label: {
            HStack(spacing: 6) {
                Text(host.title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Brand.surfaceElevated)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Brand.hairline, lineWidth: 0.8)
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(model.isInstallingMCP)
        .help(host == .chatGPT ? "准备 ChatGPT 桌面本地插件" : "配置本机 \(host.title)")
    }

    private var folderWatchSettingsSection: some View {
        FolderWatchSettingsView(
            store: model.folderWatchStore,
            baskets: model.fileBaskets.baskets,
            monitoringEnabled: Binding(
                get: { model.folderWatchEnabled },
                set: { model.setFolderWatchEnabled($0) }
            ),
            statusText: model.folderWatchStatusText,
            shelfEnabled: model.shelfEnabled,
            unavailableRuleIDs: model.unavailableFolderWatchRuleIDs,
            addFolders: chooseFolderWatchFolders,
            update: model.updateFolderWatchRule,
            remove: model.removeFolderWatchRule
        )
    }

    private func chooseFolderWatchFolders() {
        let panel = NSOpenPanel()
        panel.title = "选择监控文件夹"
        panel.prompt = "添加监控"
        panel.message = "只会处理添加规则之后新出现的文件。"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        guard panel.runModal() == .OK else { return }
        model.addFolderWatchFolders(panel.urls)
    }

    private var localAPISendBehaviorSubtitle: String {
        guard model.shelfEnabled else { return "需先启用文件篮" }
        return model.localAPISendBehavior == .fileBasket
            ? "收到后加入最近文件篮，由你确认发送"
            : "关闭时收到文件后直接发送（默认）"
    }

    private var shelfSettingsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            compactCard {
                VStack(alignment: .leading, spacing: 0) {
                    Text("文件篮与刘海投递")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 6)

                    settingRow(
                        icon: "tray.full",
                        title: "启用文件篮",
                        subtitle: "用多个悬浮篮收集文件，再批量发送或拖出",
                        isOn: Binding(
                            get: { model.shelfEnabled },
                            set: { model.setShelfEnabled($0) }
                        )
                    )

                    Divider().opacity(0.35).padding(.vertical, 6)

                    settingRow(
                        icon: "macbook",
                        title: "刘海投递区",
                        subtitle: "文件进入内置屏幕黑色刘海区域时展开",
                        isOn: Binding(
                            get: { model.notchDropZoneEnabled },
                            set: { model.setNotchDropZoneEnabled($0) }
                        )
                    )

                    if model.notchDropZoneEnabled {
                        HStack(spacing: 8) {
                            Image(systemName: "cursorarrow.motionlines")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 22, height: 22)
                                .background(Circle().fill(Color.primary.opacity(0.05)))
                            VStack(alignment: .leading, spacing: 1) {
                                Text("投递动作")
                                    .font(.system(size: 11.5, weight: .medium))
                                Text(model.notchDropBehavior == .choose ? "在刘海内左右选择" : "进入刘海后松手即执行")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Picker("投递动作", selection: Binding(
                                get: { model.notchDropBehavior },
                                set: { model.setNotchDropBehavior($0) }
                            )) {
                                ForEach(NotchDropBehavior.allCases) { behavior in
                                    Text(behavior.title)
                                        .tag(behavior)
                                        .disabled(behavior == .fileBasket && !model.shelfEnabled)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .controlSize(.small)
                            .frame(width: 112)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 6)
                    }
                }
            }

            compactCard {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Finder 右键与快捷键")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 6)

                    finderShortcutRow(
                        icon: "paperplane",
                        title: "立即发送所选文件",
                        subtitle: "Finder 右键「服务」或使用全局快捷键",
                        shortcut: model.finderSendShortcut,
                        defaultShortcut: .finderSendDefault,
                        isEnabled: Binding(
                            get: { model.finderSendShortcutEnabled },
                            set: { model.setFinderSendShortcutEnabled($0) }
                        ),
                        isAvailable: true,
                        onChange: model.setFinderSendShortcut
                    )

                    Divider().opacity(0.35).padding(.vertical, 6)

                    finderShortcutRow(
                        icon: "tray.and.arrow.down",
                        title: "放入最近文件篮",
                        subtitle: model.shelfEnabled
                            ? "Finder 右键「服务」或使用全局快捷键"
                            : "启用文件篮后可使用",
                        shortcut: model.finderBasketShortcut,
                        defaultShortcut: .finderBasketDefault,
                        isEnabled: Binding(
                            get: { model.finderBasketShortcutEnabled },
                            set: { model.setFinderBasketShortcutEnabled($0) }
                        ),
                        isAvailable: model.shelfEnabled,
                        onChange: model.setFinderBasketShortcut
                    )

                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("快捷键支持 ⌘ / ⌥ / ⌃ 加一个按键；右键服务无需授权。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        Button("请求权限") {
                            model.requestFinderAutomationPermission()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                        Button("系统设置…") {
                            guard let url = URL(
                                string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
                            ) else { return }
                            openURL(url)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    .padding(.top, 8)
                }
            }

            if model.shelfEnabled {
                compactCard {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("唤出与窗口行为")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.bottom, 6)

                        shelfShortcutSettingRow

                        Divider().opacity(0.35).padding(.vertical, 6)

                        settingRow(
                            icon: "arrow.left.and.right",
                            title: "拖拽摇晃新建",
                            subtitle: "拖着文件左右摇晃，在鼠标附近新建文件篮",
                            isOn: Binding(
                                get: { model.shelfShakeToOpenEnabled },
                                set: { model.setShelfShakeToOpenEnabled($0) }
                            )
                        )

                        if model.shelfShakeToOpenEnabled {
                            HStack(spacing: 8) {
                                Image(systemName: "dial.medium")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 22, height: 22)
                                    .background(Circle().fill(Color.primary.opacity(0.05)))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("灵敏度")
                                        .font(.system(size: 11.5, weight: .medium))
                                    Text("越高越容易触发")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Picker("摇晃灵敏度", selection: Binding(
                                    get: { model.shelfShakeSensitivity },
                                    set: { model.setShelfShakeSensitivity($0) }
                                )) {
                                    ForEach(ShelfShakeSensitivity.allCases) { sensitivity in
                                        Text(sensitivity.title).tag(sensitivity)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.segmented)
                                .frame(width: 100)
                            }
                            .padding(.top, 6)
                        }

                        Divider().opacity(0.35).padding(.vertical, 6)

                        settingRow(
                            icon: "pin",
                            title: "新文件篮默认置顶",
                            subtitle: "之后可在每个文件篮中独立切换",
                            isOn: Binding(
                                get: { model.shelfAlwaysOnTop },
                                set: { model.setShelfAlwaysOnTop($0) }
                            )
                        )

                        Divider().opacity(0.35).padding(.vertical, 6)

                        settingRow(
                            icon: "tray",
                            title: "关闭窗口后保留",
                            subtitle: "关闭后隐藏非空篮；空篮仍会删除",
                            isOn: Binding(
                                get: { model.shelfKeepItemsOnClose },
                                set: { model.setShelfKeepItemsOnClose($0) }
                            )
                        )

                        Divider().opacity(0.35).padding(.vertical, 6)

                        settingRow(
                            icon: "arrow.clockwise",
                            title: "重启后恢复文件篮",
                            subtitle: "保存内容、名称、外观、位置与窗口状态",
                            isOn: Binding(
                                get: { model.shelfRestoreOnLaunch },
                                set: { model.setShelfRestoreOnLaunch($0) }
                            )
                        )

                        Divider().opacity(0.35).padding(.vertical, 6)

                        settingRow(
                            icon: "paperplane",
                            title: "立即发送后清空",
                            subtitle: "仅立即发送进入上传队列后清空；延时计划保留文件篮",
                            isOn: Binding(
                                get: { model.shelfClearAfterSend },
                                set: { model.setShelfClearAfterSend($0) }
                            )
                        )

                        Text("菜单栏图标仍立即发送，不会进入文件篮。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 8)
                    }
                }
            }
        }
    }

    private var shelfShortcutSettingRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "command")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.primary.opacity(0.05)))
            VStack(alignment: .leading, spacing: 1) {
                Text("全局快捷键")
                    .font(.system(size: 11.5, weight: .medium))
                Text("显示或隐藏最近使用的文件篮")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            ShelfShortcutRecorder(
                shortcut: model.shelfGlobalShortcut,
                onChange: model.setShelfGlobalShortcut
            )
            Toggle(
                "",
                isOn: Binding(
                    get: { model.shelfGlobalShortcutEnabled },
                    set: { model.setShelfGlobalShortcutEnabled($0) }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(Brand.controlAccent)
            .accessibilityLabel("启用全局快捷键")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 2)
    }

    private func finderShortcutRow(
        icon: String,
        title: String,
        subtitle: String,
        shortcut: ShelfGlobalShortcut,
        defaultShortcut: ShelfGlobalShortcut,
        isEnabled: Binding<Bool>,
        isAvailable: Bool,
        onChange: @escaping (ShelfGlobalShortcut) -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.primary.opacity(0.05)))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            ShelfShortcutRecorder(
                shortcut: shortcut,
                defaultShortcut: defaultShortcut,
                resetHelp: "恢复默认快捷键 \(defaultShortcut.displayText)",
                onChange: onChange
            )
            Toggle(
                "",
                isOn: isEnabled
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(Brand.controlAccent)
            .accessibilityLabel("启用\(title)快捷键")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 2)
        .disabled(!isAvailable)
    }

    private var updatesSection: some View {
        settingsGroup("版本与更新") {
            integrationActionRow(
                icon: "arrow.down.circle",
                title: "App 在线更新",
                subtitle: model.appUpdateSubtitle,
                buttonTitle: model.appUpdateButtonTitle,
                isWorking: model.isAppUpdateBusy,
                isDisabled: model.isCheckingAppUpdate,
                action: model.updateApp
            )

            Divider().opacity(0.35).padding(.vertical, 6)

            settingRow(
                icon: "testtube.2",
                title: "接收内测版本",
                subtitle: model.receivesBetaUpdates
                    ? "已加入内测，App 与编辑器组件会检查测试版"
                    : "开启后可更新到最新测试版，也可随时退出",
                isOn: Binding(
                    get: { model.receivesBetaUpdates },
                    set: { model.setReceivesBetaUpdates($0) }
                )
            )
            .disabled(model.isAppUpdateBusy || model.isUpdateOperationInProgress)
        }
    }

    private var editorIntegrationsSection: some View {
        settingsGroup("剪辑软件") {
            premierePluginIntegrationRow
            settingsDivider
            daVinciScriptsIntegrationRow
        }
    }

    private var feedbackSection: some View {
        compactCard {
            VStack(alignment: .leading, spacing: 0) {
                Text("帮助与反馈")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 6)

                integrationActionRow(
                    icon: "globe",
                    title: "官方网站",
                    subtitle: "查看视频教程、使用说明和正式版下载",
                    buttonTitle: "打开",
                    isWorking: false,
                    action: { openURL(Brand.websiteURL) }
                )

                Divider().opacity(0.35).padding(.vertical, 6)

                integrationActionRow(
                    icon: "bubble.left.and.bubble.right",
                    title: "产品交流与反馈",
                    subtitle: "打开飞书文档，提交问题、建议或查看更新说明",
                    buttonTitle: "打开",
                    isWorking: false,
                    action: { openURL(Brand.feedbackURL) }
                )
                settingsDivider
                HStack {
                    Text("项目与联系方式")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    SocialLinksView(appVersion: model.appVersion, includesWebsite: false)
                }
            }
        }
    }

    private var quitSection: some View {
        HStack {
            Spacer()
            Button("退出 WeClaw Send") { model.quit() }
                .buttonStyle(PanelActionStyle(role: .quiet))
        }
    }

    private var footer: some View {
        Text("v\(model.appVersion)")
            .font(.system(size: 9.5))
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .padding(.horizontal, 4)
            .help("版本 \(model.appVersion)")
            .onTapGesture(count: 2) {
                guard NSEvent.modifierFlags.contains(.option) else { return }
                model.exportDiagnostics()
            }
    }

    private var settingsDivider: some View {
        Divider().opacity(0.4).padding(.vertical, 6)
    }

    private func settingsGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        compactCard {
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 8)
                content()
            }
        }
    }

    private func settingRow(
        icon: String,
        title: String,
        subtitle: String,
        isOn: Binding<Bool>
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.primary.opacity(0.05)))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(Brand.controlAccent)
                .accessibilityLabel(title)
                .accessibilityHint(subtitle)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 2)
    }

    private func integrationActionRow(
        icon: String,
        title: String,
        subtitle: String,
        buttonTitle: String,
        isWorking: Bool,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.primary.opacity(0.05)))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if isWorking {
                ProgressView()
                    .controlSize(.mini)
                    .padding(.top, 4)
            } else {
                Button(buttonTitle, action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(model.isUpdateOperationInProgress || isDisabled)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var premierePluginIntegrationRow: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "film")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.primary.opacity(0.05)))
            VStack(alignment: .leading, spacing: 1) {
                Text("Premiere Pro 插件")
                    .font(.system(size: 11.5, weight: .medium))
                Text(model.premierePluginSubtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if model.isPremierePluginBusy {
                ProgressView()
                    .controlSize(.mini)
                    .padding(.top, 4)
            } else {
                HStack(spacing: 6) {
                    if model.canUninstallPremierePlugin {
                        Button("卸载") {
                            model.uninstallPremierePlugin()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(model.isUpdateOperationInProgress)
                    }
                    Button(model.premierePluginButtonTitle) {
                        model.installPremierePlugin()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(model.isUpdateOperationInProgress || model.isPremierePluginActionDisabled)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var daVinciScriptsIntegrationRow: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.primary.opacity(0.05)))
            VStack(alignment: .leading, spacing: 1) {
                Text("DaVinci Resolve 脚本")
                    .font(.system(size: 11.5, weight: .medium))
                Text(model.daVinciScriptsSubtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if model.isDaVinciScriptsBusy {
                ProgressView()
                    .controlSize(.mini)
                    .padding(.top, 4)
            } else {
                HStack(spacing: 6) {
                    if model.canRevealDaVinciScripts {
                        Button("显示路径") {
                            model.revealDaVinciScripts()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(model.isUpdateOperationInProgress)
                    }
                    if model.canUninstallDaVinciScripts {
                        Button("卸载") {
                            model.uninstallDaVinciScripts()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(model.isUpdateOperationInProgress)
                    }
                    Button(model.daVinciScriptsButtonTitle) {
                        model.installDaVinciScripts()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(model.isUpdateOperationInProgress || model.isDaVinciScriptsActionDisabled)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func statusDot(_ color: Color) -> some View {
        ZStack {
            Circle()
                .fill(color.opacity(0.15))
                .frame(width: 22, height: 22)
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
        }
    }

    private func compactCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Brand.radiusCard, style: .continuous)
                    .fill(Brand.surface)
            )
    }

    private var bridgeStatusLabel: String {
        if !model.localAPIEnabled { return "已关闭" }
        switch model.bridgeStatus {
        case .checking: return "启动中"
        case .online: return "运行中"
        case .offline: return "失败"
        }
    }

    private var bridgeSubtitle: String {
        if !model.localAPIEnabled { return "已关闭" }
        switch model.bridgeStatus {
        case .checking: return "正在启动"
        case .online: return "127.0.0.1:18790"
        case .offline: return "启动失败"
        }
    }

    private var bridgeStatusColor: Color {
        if !model.localAPIEnabled { return .secondary }
        switch model.bridgeStatus {
        case .checking: return .secondary
        case .online: return Brand.success
        case .offline: return Brand.danger
        }
    }

    private var weChatSubtitle: String {
        if case .checking = model.weChatStatus {
            return model.loginMessage.isEmpty ? "正在检查连接" : model.loginMessage
        }
        if case let .online(account) = model.weChatStatus {
            if let account, !account.isEmpty {
                return "扫码登录 · 已连接 · \(account)"
            }
            return "已连接"
        }
        return "未登录"
    }

    private var weChatStatusColor: Color {
        switch model.weChatStatus {
        case .checking: Brand.warning
        case .online: Brand.success
        case .offline: Brand.danger
        }
    }

    private func loginStepRow(
        number: Int,
        title: String,
        step: WeChatLoginStep,
        current: WeChatLoginStep
    ) -> some View {
        let isComplete = current == .connected || step.rawValue < current.rawValue
        let isActive = step == current && current != .connected
        return HStack(spacing: 7) {
            ZStack {
                Circle()
                    .fill(isComplete || isActive ? Brand.accent : Color.primary.opacity(0.08))
                    .frame(width: 17, height: 17)
                if isComplete {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                } else {
                    Text(String(number))
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(isActive ? .white : .secondary)
                }
            }
            Text(title)
                .font(.system(size: 10.5, weight: isActive ? .medium : .regular))
                .foregroundStyle(isComplete || isActive ? .primary : .tertiary)
            Spacer(minLength: 0)
        }
    }

    private func qrCodeImage(_ content: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(content.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = Self.qrContext.createCGImage(scaled, from: scaled.extent) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
    }
}
