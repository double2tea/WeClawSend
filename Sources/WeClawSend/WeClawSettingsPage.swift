enum WeClawSettingsPage: String, CaseIterable, Identifiable {
    case connection, inbox, sending, baskets, conversion, monitoring, integrations, application

    var id: Self { self }

    enum Group: String, CaseIterable, Identifiable {
        case messaging = "微信"
        case workflow = "工作流"
        case system = "管理"

        var id: Self { self }
        var pages: [WeClawSettingsPage] {
            switch self {
            case .messaging: [.connection, .inbox, .sending]
            case .workflow: [.baskets, .conversion, .monitoring]
            case .system: [.integrations, .application]
            }
        }
    }

    var title: String {
        switch self {
        case .connection: "连接"
        case .inbox: "收件箱"
        case .sending: "发送"
        case .baskets: "文件篮"
        case .conversion: "转换"
        case .monitoring: "监控"
        case .integrations: "集成"
        case .application: "应用"
        }
    }

    var subtitle: String {
        switch self {
        case .connection: "登录微信并绑定 ClawBot"
        case .inbox: "接收附件、选择保存位置和管理空间"
        case .sending: "发送时间、通知与文件上限"
        case .baskets: "收集文件、投递和快捷键"
        case .conversion: "预设、输出目录与格式"
        case .monitoring: "从指定文件夹自动接收新文件"
        case .integrations: "MCP、本地接口与编辑器插件"
        case .application: "启动、更新与帮助"
        }
    }

    var systemImage: String {
        switch self {
        case .connection: "person.crop.circle"
        case .inbox: "tray"
        case .sending: "paperplane"
        case .baskets: "rectangle.stack"
        case .conversion: "arrow.triangle.2.circlepath"
        case .monitoring: "folder.badge.gearshape"
        case .integrations: "puzzlepiece.extension"
        case .application: "gearshape"
        }
    }
}
