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
        case .chatGPT: "ChatGPT 桌面版"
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
        case .chatGPT: "已添加本机 MCP。打开 ChatGPT 桌面版「设置 → MCP 服务器」，重启后在本机会话用 /mcp 查看。"
        case .claude: "已写入 Claude Desktop。完全退出并重开 Claude，再检查工具。"
        case .workBuddy: "已写入 WorkBuddy。若提示信任，请确认后新开会话。"
        case .antigravity: "已写入 Antigravity。刷新 MCP 或新开本机 Agent 会话。"
        }
    }
}

/// Only invoked by an explicit settings button. It writes neither credentials nor cloud settings.
enum AgentMCPInstaller {

    static func configSnippet(app: URL? = CLIInstaller.applicationURL()) -> String {
        let command = (app ?? URL(fileURLWithPath: "/Applications/WeClaw Send.app"))
            .appending(path: "Contents/MacOS/weclaw").path
        let config: [String: Any] = ["mcpServers": ["weclaw": ["command": command, "args": ["mcp"]]]]
        guard let data = try? encode(config) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func installationPrompt(app: URL? = CLIInstaller.applicationURL()) -> String {
        """
        请在当前 Mac 的这个 Agent 客户端配置本机 WeClaw Send MCP。只配置当前客户端，不发送微信消息，也不读取收件箱内容。

        1. 先识别你所在的客户端和本机配置能力，确认下面的 command 是已安装的可执行文件。优先使用客户端自己的「添加 MCP」功能；不能操作本机就明确说明，不要称已安装。
        2. 这是本机 stdio 配置；只合并名为 weclaw 的条目。保留其他配置，写前备份，不覆盖不同的同名条目或符号链接。如果客户端要求 type，使用 stdio。不要把本机服务暴露到网络。
        3. ChatGPT 桌面版和 Codex 用原生本机 MCP，不安装插件：优先用「设置 → MCP 服务器」添加 STDIO。也可用受信任的 Codex CLI 注册，先检查没有同名冲突。ChatGPT 网页、手机和云端 Dot 不能用这段本机配置。
        4. 刷新配置或新开本机会话，只用 initialize 和 tools/list 验证；如果客户端要求信任或批准，请留给我确认。最后告诉我实际完成了哪一步。

        \(configSnippet(app: app))
        """
    }

    static func install(
        _ host: WeClawMCPHost,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        app: URL? = CLIInstaller.applicationURL(),
        codexCLI: URL? = nil
    ) throws -> String {
        guard let app else { return "请先把 WeClaw Send 放进「应用程序」" }
        let command = app.appending(path: "Contents/MacOS/weclaw").path
        guard FileManager.default.isExecutableFile(atPath: command) else { return "当前 App 缺少 weclaw 命令" }
        let home = home.resolvingSymlinksInPath().standardizedFileURL
        let added: Bool
        if host == .chatGPT {
            guard let tool = codexCLI ?? findCodexCLI(home: home) else {
                return "没找到 Codex CLI。可在 ChatGPT 桌面版「设置 → MCP 服务器」选 STDIO，或复制安装提示词。"
            }
            added = try installChatGPTMCP(home: home, command: command, cli: tool)
        } else if let relativePath = host.configPath {
            added = try mergeServer(home.appending(path: relativePath), command: command, host: host)
        } else {
            throw AgentInstallError.invalidConfig
        }
        return added ? host.successText : "\(host.title) 已安装 WeClaw MCP，配置未修改。"
    }

    /// Returns false for an existing compatible entry. No writes or backups are made on that path.
    private static func mergeServer(_ file: URL, command: String, host: WeClawMCPHost) throws -> Bool {
        let original = try read(file)
        var config = try object(original)
        guard config["mcpServers"] == nil || config["mcpServers"] is [String: Any] else {
            throw AgentInstallError.invalidConfig
        }
        var servers = config["mcpServers"] as? [String: Any] ?? [:]
        var server: [String: Any] = ["command": command, "args": ["mcp"]]
        if host == .workBuddy { server["type"] = "stdio" }
        if let value = servers["weclaw"] {
            guard let entry = value as? [String: Any],
                  entry["command"] as? String == command,
                  entry["args"] as? [String] == ["mcp"],
                  entry["url"] == nil,
                  entry["type"] == nil || entry["type"] as? String == "stdio"
            else { throw AgentInstallError.conflict }
            guard entry["disabled"] as? Bool != true, entry["enabled"] as? Bool != false
            else { throw AgentInstallError.disabled }
            return false
        }
        servers["weclaw"] = server
        config["mcpServers"] = servers
        try write(try encode(config), to: file, original: original)
        return true
    }

    private static func findCodexCLI(home: URL) -> URL? {
        let desktopRelative = "ChatGPT.app/Contents/Resources/codex-cli/bin/codex"
        let candidates = [
            URL(fileURLWithPath: "/Applications/" + desktopRelative),
            home.appending(path: "Applications/" + desktopRelative),
            home.appending(path: ".local/bin/codex"),
            URL(fileURLWithPath: "/opt/homebrew/bin/codex"),
            URL(fileURLWithPath: "/usr/local/bin/codex")
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// Let the official CLI edit a scratch copy of TOML; apply it only if the original is unchanged.
    private static func installChatGPTMCP(home: URL, command: String, cli: URL) throws -> Bool {
        let fm = FileManager.default
        let file = home.appending(path: ".codex/config.toml")
        let original = try read(file)
        let work = fm.temporaryDirectory.appending(path: "weclaw-codex-mcp-\(UUID())", directoryHint: .isDirectory)
        try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: work) }
        let scratch = work.appending(path: "config.toml")
        if let original { try original.write(to: scratch, options: .atomic) }

        func servers() throws -> [[String: Any]] {
            let data = try runCodex(cli, in: work, arguments: ["mcp", "list", "--json"])
            guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
            else { throw AgentInstallError.cliFailed }
            return list
        }

        func isOurServer(_ server: [String: Any]) -> Bool {
            guard let transport = server["transport"] as? [String: Any] else { return false }
            return transport["type"] as? String == "stdio"
                && transport["command"] as? String == command
                && transport["args"] as? [String] == ["mcp"]
        }

        let existing = try servers().filter { $0["name"] as? String == "weclaw" }
        if !existing.isEmpty {
            guard existing.count == 1, isOurServer(existing[0]) else { throw AgentInstallError.conflict }
            guard existing[0]["enabled"] as? Bool != false else { throw AgentInstallError.disabled }
            return false
        }
        _ = try runCodex(cli, in: work, arguments: ["mcp", "add", "weclaw", "--", command, "mcp"])
        let added = try servers().first { $0["name"] as? String == "weclaw" }
        guard let added, isOurServer(added), added["enabled"] as? Bool != false,
              let updated = try read(scratch) else { throw AgentInstallError.cliFailed }
        try write(updated, to: file, original: original)
        return true
    }

    private static func runCodex(_ cli: URL, in directory: URL, arguments: [String]) throws -> Data {
        let fm = FileManager.default
        let output = directory.appending(path: UUID().uuidString)
        guard fm.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600])
        else { throw AgentInstallError.cliFailed }
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close(); try? fm.removeItem(at: output) }
        let process = Process()
        process.executableURL = cli
        process.arguments = arguments
        process.currentDirectoryURL = directory
        var environment = ProcessInfo.processInfo.environment
        environment["CODEX_HOME"] = directory.path
        process.environment = environment
        process.standardOutput = handle
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        guard finished.wait(timeout: .now() + .seconds(8)) == .success else {
            process.terminate()
            throw AgentInstallError.cliFailed
        }
        guard process.terminationStatus == 0,
              let size = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 4_194_304
        else { throw AgentInstallError.cliFailed }
        return try Data(contentsOf: output)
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
    case invalidConfig, conflict, symlink, changed, cliFailed, disabled
    var errorDescription: String? {
        switch self {
        case .invalidConfig: "无法识别现有配置；未覆盖，请在客户端手动添加。"
        case .conflict: "已有不同的同名配置；未覆盖，请在客户端检查。"
        case .symlink: "配置路径使用符号链接；未修改，请在客户端手动添加。"
        case .changed: "配置在写入期间发生变化；未覆盖，请重试。"
        case .cliFailed: "未能用 Codex CLI 注册，现有配置未修改。请从桌面版 MCP 设置添加，或复制安装提示词。"
        case .disabled: "WeClaw MCP 已安装但未启用；配置未修改，请在客户端的 MCP 设置启用。"

        }
    }
}
