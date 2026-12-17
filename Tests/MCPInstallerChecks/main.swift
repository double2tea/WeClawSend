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
        precondition(WeClawMCPHost.allCases.map(\.title) == ["ChatGPT", "Claude", "WorkBuddy", "Antigravity"])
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
            _ = try AgentMCPInstaller.install(host, home: home, app: app)
            let backups = try fm.contentsOfDirectory(atPath: parent.path).filter {
                $0.hasPrefix(settings.lastPathComponent + ".weclaw-backup-")
            }
            precondition(backups.count == 1)
            let backup = parent.appending(path: backups[0])
            let backupBytes = try Data(contentsOf: backup)
            precondition(backupBytes == original)
            let mode = (try fm.attributesOfItem(atPath: backup.path))[.posixPermissions] as? Int
            precondition(mode == 0o600)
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

        let marketFile = home.appending(path: ".agents/plugins/marketplace.json")
        let existingMarket = Data(#"{"name":"existing","interface":{"displayName":"My Plugins"},"plugins":[{"name":"my-existing","source":{"source":"local","path":"./plugins/my-existing"},"policy":{"installation":"AVAILABLE","authentication":"ON_INSTALL"},"category":"Productivity"}]}"#.utf8)
        try fm.createDirectory(at: marketFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try existingMarket.write(to: marketFile)
        let note = try AgentMCPInstaller.install(.chatGPT, home: home, app: app)
        precondition(note.contains("桌面版") && note.contains("安装"))
        _ = try AgentMCPInstaller.install(.chatGPT, home: home, app: app)
        let market = try JSONSerialization.jsonObject(with: Data(contentsOf: marketFile)) as! [String: Any]
        precondition(market["name"] as? String == "existing")
        let entries = market["plugins"] as! [[String: Any]]
        precondition(entries.map { $0["name"] as! String } == ["my-existing", "weclaw-send"])
        let registration = try JSONSerialization.jsonObject(
            with: Data(contentsOf: home.appending(path: ".codex/plugins/weclaw-send/mcp.json"))
        ) as! [String: Any]
        let registered = registration["mcpServers"] as! [String: [String: Any]]
        precondition(registered["weclaw"]?["type"] as? String == "stdio")
        precondition(registered["weclaw"]?["command"] as? String == cli.path)
        let invalid = Data("{broken".utf8)
        try invalid.write(to: marketFile)
        do { _ = try AgentMCPInstaller.install(.chatGPT, home: home, app: app); preconditionFailure("replaced invalid JSON") }
        catch AgentInstallError.invalidConfig {}
        let retainedInvalid = try Data(contentsOf: marketFile)
        precondition(retainedInvalid == invalid)
        try fm.removeItem(at: marketFile)
        _ = try AgentMCPInstaller.install(.chatGPT, home: home, app: app)
        precondition(!fm.fileExists(atPath: home.appending(path: ".t3").path))
        print("Four-agent installer checks passed")
    }
}
