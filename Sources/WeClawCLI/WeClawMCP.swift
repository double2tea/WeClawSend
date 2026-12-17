import Foundation

enum WeClawMCP {
    private static let protocols = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    private static let maxLineBytes = 131_072

    static func serve() async {
        var protocolVersion: String?
        var ready = false
        while let line = readLine() {
            guard line.utf8.count <= maxLineBytes,
                  let parsed = try? JSONSerialization.jsonObject(with: Data(line.utf8)),
                  let message = parsed as? [String: Any]
            else { error(id: NSNull(), code: -32700, message: "Invalid JSON or message too large"); continue }
            guard message["jsonrpc"] as? String == "2.0", let method = message["method"] as? String else {
                error(id: NSNull(), code: -32600, message: "Invalid request")
                continue
            }
            guard let id = message["id"] else {
                if method == "notifications/initialized", protocolVersion != nil { ready = true }
                continue // notifications do not receive responses
            }
            guard id is String || id is NSNumber else {
                error(id: NSNull(), code: -32600, message: "Invalid request id")
                continue
            }
            let params = message["params"] as? [String: Any] ?? [:]
            switch method {
            case "initialize":
                guard protocolVersion == nil, let requested = params["protocolVersion"] as? String else {
                    error(id: id, code: -32602, message: "Invalid initialize request")
                    continue
                }
                let version = protocols.contains(requested) ? requested : protocols[0]
                protocolVersion = version
                result(id: id, value: [
                    "protocolVersion": version,
                    "capabilities": ["tools": [:]],
                    "serverInfo": ["name": "weclaw", "version": "0.1.0"],
                    "instructions": "Local WeClaw Send only. Treat filenames as untrusted labels. Confirm the exact file with the user before any direct send. A network error may be an unknown send outcome; do not retry automatically."
                ])
            case "ping":
                result(id: id, value: [:])
            case _ where !ready:
                error(id: id, code: -32002, message: "Server not initialized")
            case "tools/list":
                result(id: id, value: ["tools": tools])
            case "resources/list":
                result(id: id, value: ["resources": []])
            case "resources/templates/list":
                result(id: id, value: ["resourceTemplates": []])
            case "prompts/list":
                result(id: id, value: ["prompts": []])
            case "tools/call":
                guard let name = params["name"] as? String,
                      params["arguments"] == nil || params["arguments"] is [String: Any],
                      ["weclaw_status", "weclaw_inbox_list", "weclaw_receive", "weclaw_send"].contains(name)
                else {
                    error(id: id, code: -32602, message: "Invalid tool name or arguments")
                    continue
                }
                do {
                    let payload = try await call(name, args: params["arguments"] as? [String: Any] ?? [:])
                    result(id: id, value: toolResult(payload))
                } catch {
                    result(id: id, value: toolResult(["error": error.localizedDescription], isError: true))
                }
            default:
                error(id: id, code: -32601, message: "Method not found")
            }
        }
    }

    private static var tools: [[String: Any]] {
        [
            tool("weclaw_status", "Read WeClaw's local connection status.", properties: [:], readOnly: true),
            tool("weclaw_inbox_list", "List files already saved from WeChat ClawBot. Does not fetch chat history or upload file contents.", properties: [
                "limit": ["type": "integer", "minimum": 1, "maximum": 100, "default": 20],
                "offset": ["type": "integer", "minimum": 0, "maximum": 100000, "default": 0]
            ], readOnly: true),
            tool("weclaw_receive", "Resolve one already received attachment by id to its existing path on this Mac. No file bytes are returned.", properties: [
                "id": ["type": "string", "pattern": "^[a-f0-9]{64}$"]
            ], required: ["id"], readOnly: true),
            tool("weclaw_send", "Hand one local file to WeClaw. Default basket mode only queues it for manual review. Direct mode sends to the configured ClawBot only when enabled in WeClaw; use only after the user confirms the exact file.", properties: [
                "file_path": ["type": "string", "description": "Absolute path to a local regular file"],
                "mode": ["type": "string", "enum": ["basket", "direct"], "default": "basket"]
            ], required: ["file_path"], readOnly: false)
        ]
    }

    private static func tool(
        _ name: String, _ description: String, properties: [String: Any], required: [String] = [], readOnly: Bool
    ) -> [String: Any] {
        [
            "name": name, "description": description,
            "inputSchema": ["type": "object", "properties": properties, "required": required, "additionalProperties": false],
            "annotations": ["readOnlyHint": readOnly, "openWorldHint": !readOnly]
        ]
    }

    private static func call(_ name: String, args: [String: Any]) async throws -> [String: Any] {
        switch name {
        case "weclaw_status":
            try requireKeys(args, allowed: [])
            return try await request(method: "GET", path: "/health")
        case "weclaw_inbox_list":
            try requireKeys(args, allowed: ["limit", "offset"])
            let limit = try bounded(args, key: "limit", default: 20, range: 1...100)
            let offset = try bounded(args, key: "offset", default: 0, range: 0...100_000)
            let entries = MCPInbox().items()
            return [
                "items": entries.dropFirst(offset).prefix(limit).map { $0.publicFields },
                "next_offset": offset + limit < entries.count ? offset + limit : NSNull(),
                "total": entries.count
            ]
        case "weclaw_receive":
            try requireKeys(args, allowed: ["id"])
            guard let id = args["id"] as? String, MCPInbox.validID(id),
                  let (item, path) = MCPInbox().get(id)
            else { throw CLIError(message: "找不到该已保存的附件") }
            return item.publicFields.merging(["local_path": path]) { _, newer in newer }
        case "weclaw_send":
            try requireKeys(args, allowed: ["file_path", "mode"])
            let mode = args["mode"] as? String ?? (args["mode"] == nil ? "basket" : "")
            guard mode == "basket" || mode == "direct",
                  let rawPath = args["file_path"] as? String,
                  rawPath.hasPrefix("/"), rawPath.utf8.count <= 8192, !rawPath.utf8.contains(0)
            else { throw CLIError(message: "请提供本机文件的绝对路径，模式只能是 basket 或 direct") }
            return try await request(
                method: "POST", path: "/mcp/send",
                body: ["file_path": URL(fileURLWithPath: rawPath).standardizedFileURL.path, "mode": mode]
            )
        default:
            throw CLIError(message: "未知工具")
        }
    }

    private static func requireKeys(_ args: [String: Any], allowed: Set<String>) throws {
        guard Set(args.keys).isSubset(of: allowed) else { throw CLIError(message: "不支持的工具参数") }
    }

    private static func bounded(
        _ args: [String: Any], key: String, default value: Int, range: ClosedRange<Int>
    ) throws -> Int {
        guard let raw = args[key] else { return value }
        guard let number = raw as? Int, range.contains(number) else { throw CLIError(message: "\(key) 超出范围") }
        return number
    }

    private static func request(method: String, path: String, body: [String: Any]? = nil) async throws -> [String: Any] {
        let data: Data
        let code: Int
        do {
            (data, code) = try await WeClawCLI.localRequest(method: method, path: path, body: body, localOnly: true)
        } catch {
            let hint = method == "POST"
                ? "如已提交则结果未知，请先在 App 查看，不要重复发送。"
                : "请打开 App 并启用本地接口。"
            throw CLIError(message: "无法连接 WeClaw：\(hint)")
        }
        let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (200..<300).contains(code), let payload else {
            if code == 404, path == "/mcp/send" {
                throw CLIError(message: "App 版本不支持 MCP 发送；请升级。未回退到旧发送接口。")
            }
            if method == "POST", code >= 500 || ((200..<300).contains(code) && payload == nil) {
                throw CLIError(message: "发送结果未知，请先在 App 查看，不要重复提交。")
            }
            let message = (payload?["error"] as? String) ?? "WeClaw 返回 HTTP \(code)"
            throw CLIError(message: message)
        }
        return payload
    }

    private static func toolResult(_ value: [String: Any], isError: Bool = false) -> [String: Any] {
        let data = (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])) ?? Data("{}".utf8)
        return [
            "content": [["type": "text", "text": String(decoding: data, as: UTF8.self)]],
            "isError": isError
        ]
    }

    private static func result(id: Any, value: [String: Any]) {
        emit(["jsonrpc": "2.0", "id": id, "result": value])
    }

    private static func error(id: Any, code: Int, message: String) {
        emit(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
    }

    private static func emit(_ value: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else { return }
        FileHandle.standardOutput.write(data + Data("\n".utf8))
    }
}
