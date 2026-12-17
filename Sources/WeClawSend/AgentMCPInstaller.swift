import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

enum WeClawMCPHost: String, CaseIterable, Identifiable, Sendable {
    case chatGPT, claude, workBuddy, antigravity

    var id: Self { self }

    var title: String {
        switch self {
        case .chatGPT: "ChatGPT"
        case .claude: "Claude"
        case .workBuddy: "WorkBuddy"
        case .antigravity: "Antigravity"
        }
    }

    var configPath: String? {
        switch self {
        case .chatGPT: nil
        case .claude: "Library/Application Support/Claude/claude_desktop_config.json"
        case .workBuddy: ".workbuddy/mcp.json"
        case .antigravity: ".gemini/config/mcp_config.json"
        }
    }

    var successText: String {
        switch self {
        case .chatGPT: "本地插件已准备好。重启 ChatGPT 桌面版，在「插件」的本地来源安装 WeClaw Send。"
        case .claude: "已写入 Claude Desktop。完全退出并重开 Claude，再检查工具。"
        case .workBuddy: "已写入 WorkBuddy。若提示信任，请确认后新开会话。"
        case .antigravity: "已写入 Antigravity。刷新 MCP 或新开本机 Agent 会话。"
        }
    }
}

/// Only invoked by an explicit settings button. It writes neither credentials nor cloud settings.
enum AgentMCPInstaller {
    private static let pluginName = "weclaw-send"
    private static let pluginPath = ".codex/plugins/weclaw-send"

    static func configSnippet(app: URL? = CLIInstaller.applicationURL()) -> String {
        let command = (app ?? URL(fileURLWithPath: "/Applications/WeClaw Send.app"))
            .appending(path: "Contents/MacOS/weclaw").path
        let config: [String: Any] = ["mcpServers": ["weclaw": ["command": command, "args": ["mcp"]]]]
        guard let data = try? encode(config) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func install(
        _ host: WeClawMCPHost,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        app: URL? = CLIInstaller.applicationURL()
    ) throws -> String {
        guard let app else { return "请先把 WeClaw Send 放进「应用程序」" }
        let command = app.appending(path: "Contents/MacOS/weclaw").path
        guard FileManager.default.isExecutableFile(atPath: command) else { return "当前 App 缺少 weclaw 命令" }
        let home = home.resolvingSymlinksInPath().standardizedFileURL
        if host == .chatGPT {
            try prepareChatGPT(home: home, command: command)
        } else if let relativePath = host.configPath {
            try mergeServer(home.appending(path: relativePath), command: command, host: host)
        }
        return host.successText
    }

    private static func mergeServer(_ file: URL, command: String, host: WeClawMCPHost) throws {
        let original = try read(file)
        var config = try object(original)
        guard config["mcpServers"] == nil || config["mcpServers"] is [String: Any] else {
            throw AgentInstallError.invalidConfig
        }
        var servers = config["mcpServers"] as? [String: Any] ?? [:]
        var server: [String: Any] = ["command": command, "args": ["mcp"]]
        if host == .workBuddy { server["type"] = "stdio" }
        if let value = servers["weclaw"] {
            guard same(value, server) else { throw AgentInstallError.conflict }
            return
        }
        servers["weclaw"] = server
        config["mcpServers"] = servers
        try write(try encode(config), to: file, original: original)
    }

    private static func prepareChatGPT(home: URL, command: String) throws {
        let marketplace = home.appending(path: ".agents/plugins/marketplace.json")
        let original = try read(marketplace)
        var config = try object(original)
        if original == nil {
            config = ["name": "weclaw-local", "interface": ["displayName": "WeClaw 本机插件"], "plugins": []]
        }
        guard let name = config["name"] as? String, !name.isEmpty,
              var entries = config["plugins"] as? [[String: Any]]
        else { throw AgentInstallError.invalidConfig }
        let entry: [String: Any] = [
            "name": pluginName,
            "source": ["source": "local", "path": "./" + pluginPath],
            "policy": ["installation": "AVAILABLE", "authentication": "ON_INSTALL"],
            "category": "Productivity"
        ]
        let matches = entries.filter { $0["name"] as? String == pluginName }
        guard matches.isEmpty || (matches.count == 1 && same(matches[0], entry)) else {
            throw AgentInstallError.conflict
        }
        let plugin = home.appending(path: pluginPath, directoryHint: .isDirectory)
        let manifest = plugin.appending(path: "plugin.json")
        let mcp = plugin.appending(path: "mcp.json")
        let manifestContents: [String: Any] = [
            "$schema": "https://agent-plugins.org/schemas/1.0.0/plugin.schema.json",
            "name": pluginName,
            "version": "0.1.0",
            "description": "Use WeClaw Send on this Mac to view received attachments and stage WeChat sends.",
            "extensions": [
                "com.openai": ["requires_local_executor": true, "interface": ["displayName": "WeClaw Send"]]
            ]
        ]
        let mcpContents: [String: Any] = [
            "$schema": "https://agent-plugins.org/schemas/1.0.0/mcp.schema.json",
            "mcpServers": ["weclaw": ["type": "stdio", "command": command, "args": ["mcp"]]]
        ]
        let previousManifest = try read(manifest)
        let previousMCP = try read(mcp)
        if let previousManifest, try !same(object(previousManifest), manifestContents) { throw AgentInstallError.conflict }
        if let previousMCP, try !same(object(previousMCP), mcpContents) { throw AgentInstallError.conflict }
        if previousManifest == nil { try write(try encode(manifestContents), to: manifest, original: nil) }
        if previousMCP == nil { try write(try encode(mcpContents), to: mcp, original: nil) }
        if matches.isEmpty {
            entries.append(entry)
            config["plugins"] = entries
            try write(try encode(config), to: marketplace, original: original)
        }
    }

    private static func encode(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    private static func object(_ data: Data?) throws -> [String: Any] {
        guard let data else { return [:] }
        guard let value = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw AgentInstallError.invalidConfig
        }
        return value
    }

    private static func same(_ existing: Any, _ proposed: [String: Any]) -> Bool {
        guard let value = existing as? [String: Any] else { return false }
        return (try? encode(value)) == (try? encode(proposed))
    }

    private static func read(_ file: URL) throws -> Data? {
        let fm = FileManager.default
        guard file.resolvingSymlinksInPath().standardizedFileURL.path == file.standardizedFileURL.path,
              (try? fm.destinationOfSymbolicLink(atPath: file.path)) == nil
        else { throw AgentInstallError.symlink }
        guard fm.fileExists(atPath: file.path) else { return nil }
        let meta = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard meta.isRegularFile == true, let bytes = meta.fileSize, bytes <= 4_194_304
        else { throw AgentInstallError.invalidConfig }
        return try Data(contentsOf: file)
    }

    private static func write(_ data: Data, to file: URL, original: Data?) throws {
        let fm = FileManager.default
        let directory = file.deletingLastPathComponent()
        guard try read(file) == original else { throw AgentInstallError.changed }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let staged = directory.appending(path: ".weclaw-\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: staged.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { try? fm.removeItem(at: staged) }
        if let original {
            let backup = directory.appending(path: "\(file.lastPathComponent).weclaw-backup-\(UUID().uuidString)")
            guard fm.createFile(atPath: backup.path, contents: original, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            guard try read(file) == original else { throw AgentInstallError.changed }
            let status = staged.path.withCString { from in file.path.withCString { to in rename(from, to) } }
            guard status == 0 else { throw CocoaError(.fileWriteUnknown) }
        } else {
            try fm.moveItem(at: staged, to: file)
        }
    }
}

enum AgentInstallError: LocalizedError {
    case invalidConfig, conflict, symlink, changed
    var errorDescription: String? {
        switch self {
        case .invalidConfig: "无法识别现有配置；未覆盖，请在客户端手动添加。"
        case .conflict: "已有不同的同名配置；未覆盖，请在客户端检查。"
        case .symlink: "配置路径使用符号链接；未修改，请在客户端手动添加。"
        case .changed: "配置在写入期间发生变化；未覆盖，请重试。"
        }
    }
}
