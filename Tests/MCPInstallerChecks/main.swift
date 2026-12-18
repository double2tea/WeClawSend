import Foundation

@main
struct MCPInstallerChecks {
    static func main() throws {
        let fm = FileManager.default
        let exportedHome = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0, isDirectory: true) }
        let home = (exportedHome ?? fm.temporaryDirectory.appending(path: "weclaw-mcp-test-\(UUID())"))
            .resolvingSymlinksInPath().standardizedFileURL
        defer { if exportedHome == nil { try? fm.removeItem(at: home) } }
        let app = home.appending(path: "Applications/WeClaw Send.app")
        let cli = app.appending(path: "Contents/MacOS/weclaw")
        try fm.createDirectory(at: cli.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard fm.createFile(atPath: cli.path, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o700]) else {
            fatalError("Failed to prepare CLI fixture")
        }
        precondition(WeClawMCPHost.allCases.map(\.title) == ["ChatGPT 桌面版", "Claude", "WorkBuddy", "Antigravity"])
        let snippet = try JSONSerialization.jsonObject(
            with: Data(AgentMCPInstaller.configSnippet(app: app).utf8)
        ) as! [String: [String: [String: Any]]]
        precondition(snippet["mcpServers"]?["weclaw"]?["command"] as? String == cli.path)
        precondition(snippet["mcpServers"]?["weclaw"]?["args"] as? [String] == ["mcp"])

        let original = Data(#"{"setting":123,"mcpServers":{"other":{"command":"sample"}}}"#.utf8)
        for host in [WeClawMCPHost.claude, .workBuddy, .antigravity] {
            let settings = home.appending(path: host.configPath!)
            let parent = settings.deletingLastPathComponent()
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            try original.write(to: settings)
            _ = try AgentMCPInstaller.install(host, home: home, app: app)
            let merged = try Data(contentsOf: settings)
            let json = try JSONSerialization.jsonObject(with: merged) as! [String: Any]
            let servers = json["mcpServers"] as! [String: [String: Any]]
            precondition(json["setting"] as? Int == 123)
            precondition(servers["other"]?["command"] as? String == "sample")
            precondition(servers["weclaw"]?["command"] as? String == cli.path)
            precondition(servers["weclaw"]?["args"] as? [String] == ["mcp"])
            if host == .workBuddy { precondition(servers["weclaw"]?["type"] as? String == "stdio") }
            let already = try AgentMCPInstaller.install(host, home: home, app: app)
            precondition(already.contains("已安装") && already.contains("未修改"))
            let unchanged = try Data(contentsOf: settings)
            precondition(unchanged == merged)
            let backups = try fm.contentsOfDirectory(atPath: parent.path).filter {
                $0.hasPrefix(settings.lastPathComponent + ".weclaw-backup-")
            }
            precondition(backups.count == 1)
            let backup = parent.appending(path: backups[0])
            let backupBytes = try Data(contentsOf: backup)
            precondition(backupBytes == original)
            let mode = (try fm.attributesOfItem(atPath: backup.path))[.posixPermissions] as? Int
            precondition(mode == 0o600)
            var customised = json
            var customServers = servers
            customServers["weclaw"]?["env"] = ["CUSTOM": "KEEP"]
            customised["mcpServers"] = customServers
            let customData = try JSONSerialization.data(withJSONObject: customised)
            try customData.write(to: settings)
            let customNotice = try AgentMCPInstaller.install(host, home: home, app: app)
            precondition(customNotice.contains("已安装"))
            let keptCustom = try Data(contentsOf: settings)
            precondition(keptCustom == customData)
            customServers["weclaw"]?["disabled"] = true
            customised["mcpServers"] = customServers
            let disabledData = try JSONSerialization.data(withJSONObject: customised)
            try disabledData.write(to: settings)
            do {
                _ = try AgentMCPInstaller.install(host, home: home, app: app)
                preconditionFailure("enabled a server without asking")
            } catch AgentInstallError.disabled {}
            let keptDisabled = try Data(contentsOf: settings)
            precondition(keptDisabled == disabledData)
            let collision = Data(#"{"mcpServers":{"weclaw":{"command":"do-not-touch"}}}"#.utf8)
            try collision.write(to: settings)
            do { _ = try AgentMCPInstaller.install(host, home: home, app: app); preconditionFailure("overwrote config") }
            catch AgentInstallError.conflict {}
            let retained = try Data(contentsOf: settings)
            precondition(retained == collision)
            try fm.removeItem(at: settings)
            try fm.createSymbolicLink(at: settings, withDestinationURL: backup)
            do { _ = try AgentMCPInstaller.install(host, home: home, app: app); preconditionFailure("followed link") }
            catch AgentInstallError.symlink {}
        }

        let bundled = URL(fileURLWithPath: "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex")
        if fm.isExecutableFile(atPath: bundled.path) {
            let config = home.appending(path: ".codex/config.toml")
            try fm.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
            let originalTOML = Data("# keep this comment\nmodel = \"test\"\n[mcp_servers.other]\ncommand = \"/usr/bin/true\"\n".utf8)
            try originalTOML.write(to: config)
            let note = try AgentMCPInstaller.install(.chatGPT, home: home, app: app, codexCLI: bundled)
            precondition(note.contains("MCP 服务器"))
            let merged = try String(contentsOf: config, encoding: .utf8)
            precondition(merged.contains("# keep this comment") && merged.contains("[mcp_servers.other]"))
            precondition(merged.contains("[mcp_servers.weclaw]") && merged.contains(cli.path))
            let already = try AgentMCPInstaller.install(.chatGPT, home: home, app: app, codexCLI: bundled)
            precondition(already.contains("已安装") && already.contains("未修改"))
            let retainedTOML = try String(contentsOf: config, encoding: .utf8)
            precondition(retainedTOML == merged)
            let backups = try fm.contentsOfDirectory(atPath: config.deletingLastPathComponent().path)
                .filter { $0.hasPrefix("config.toml.weclaw-backup-") }
            precondition(backups.count == 1)
            let conflict = Data("[mcp_servers.weclaw]\ncommand = \"/usr/bin/true\"\n".utf8)
            try conflict.write(to: config)
            do {
                _ = try AgentMCPInstaller.install(.chatGPT, home: home, app: app, codexCLI: bundled)
                preconditionFailure("Overwrote a native MCP conflict")
            } catch AgentInstallError.conflict {}
            let persisted = try Data(contentsOf: config)
            precondition(persisted == conflict)
        }
        precondition(!fm.fileExists(atPath: home.appending(path: ".agents/plugins/marketplace.json").path))
        precondition(!fm.fileExists(atPath: home.appending(path: ".t3").path))
        let prompt = AgentMCPInstaller.installationPrompt(app: app)
        precondition(prompt.contains(AgentMCPInstaller.configSnippet(app: app)))
        precondition(prompt.contains("tools/list") && prompt.contains("不发送微信消息"))
        print("Four-agent installer checks passed")
    }
}
