import CoreFoundation
import Foundation
import Security
#if canImport(WeClawInboxPaths)
import WeClawInboxPaths
#endif

struct MCPHTTPResponse: Sendable {
    let status: Int
    var headers: [String: String] = [:]
    var body = Data()
}

/// Native-only Streamable HTTP 2025 transport. It serves JSON synchronously from one
/// POST response (no server notification stream) and never exposes a LAN address.
final class MCPHTTPServer: @unchecked Sendable {
    static let supportedVersions = ["2025-11-25", "2025-06-18", "2025-03-26"]
    private static let maxBodyBytes = 131_072
    private static let maxSessions = 64
    private struct Session {
        let version: String
        var initialized = false
        var lastSeen = ContinuousClock.now
    }

    private let lock = NSLock()
    private var token: String?
    private var generation = UUID()
    private var sessions: [String: Session] = [:]
    private let inboxRoot: URL?

    init(inboxRoot: URL? = nil) {
        self.inboxRoot = inboxRoot
    }

    func setToken(_ value: String?) {
        lock.withLock {
            guard token != value else { return }
            token = value
            generation = UUID()
            sessions.removeAll()
        }
    }

    func handle(
        method: String, headers: [String: [String]], body: Data, port: UInt16,
        coordinator: SendCoordinator, sendHandler: LocalAPISendHandler?
    ) async -> MCPHTTPResponse {
        func header(_ name: String) -> String? { headers[name]?.first }
        guard lock.withLock({ token != nil }) else { return .init(status: 404) }
        let authorizedHosts = ["127.0.0.1:\(port)", "localhost:\(port)"]
        guard let host = header("host")?.lowercased(), authorizedHosts.contains(host),
              headers["host"]?.count == 1,
              // Reject all browser origins, including opaque sandboxed "null".
              headers["origin"] == nil, headers["sec-fetch-site"] == nil else {
            return .init(status: 403)
        }
        guard let requestGeneration = lock.withLock({ () -> UUID? in
            guard let token, headers["authorization"]?.count == 1,
                  let auth = header("authorization"),
                  Self.constantTimeEquals(auth, "Bearer \(token)") else { return nil }
            return generation
        }) else {
            return .init(status: 401, headers: ["WWW-Authenticate": "Bearer realm=\"WeClaw local MCP\""])
        }
        guard ["mcp-session-id", "mcp-protocol-version", "content-type", "content-length"].allSatisfy({
            (headers[$0]?.count ?? 0) <= 1
        }), headers["transfer-encoding"] == nil else { return .init(status: 400) }

        let version = header("mcp-protocol-version")
        if let version, !Self.supportedVersions.contains(version) { return .init(status: 400) }
        let sessionID = header("mcp-session-id")
        if method == "DELETE" {
            guard let sessionID else { return .init(status: 400) }
            return lock.withLock {
                guard requestGeneration == generation, let session = sessions[sessionID],
                      Self.isAlive(session) else { return .init(status: 404) }
                guard version == nil || version == session.version else { return .init(status: 400) }
                sessions.removeValue(forKey: sessionID)
                return .init(status: 204)
            }
        }
        guard method == "POST" else { return .init(status: 405, headers: ["Allow": "POST, DELETE"]) }

        let contentType = header("content-type")?.split(separator: ";", maxSplits: 1).first?
            .trimmingCharacters(in: .whitespaces).lowercased()
        guard contentType == "application/json" else { return .init(status: 415) }
        let accept = (headers["accept"] ?? []).flatMap { $0.split(separator: ",") }.compactMap { part -> String? in
            let fields = part.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            if let q = fields.dropFirst().first(where: { $0.hasPrefix("q=") }),
               (Double(q.dropFirst(2)) ?? 0) <= 0 { return nil }
            return fields.first
        }
        guard accept.contains("application/json"), accept.contains("text/event-stream") else {
            return .init(status: 406)
        }
        guard body.count <= Self.maxBodyBytes else { return .init(status: 413) }
        guard let packet = try? JSONSerialization.jsonObject(with: body, options: .fragmentsAllowed) else {
            return Self.rpcError(status: 400, code: -32700, message: "Parse error")
        }
        guard let message = packet as? [String: Any], message["jsonrpc"] as? String == "2.0",
              let rpcMethod = message["method"] as? String else {
            return Self.rpcError(status: 400, code: -32600, message: "Invalid request")
        }
        let id = message["id"]
        if let id, !Self.validRPCID(id) {
            return Self.rpcError(status: 400, code: -32600, message: "Invalid request ID")
        }
        if let params = message["params"], !(params is [String: Any]) {
            return Self.rpcError(status: 400, id: id, code: -32602, message: "Invalid params")
        }
        let params = message["params"] as? [String: Any] ?? [:]
        if rpcMethod == "initialize" {
            guard sessionID == nil, let id, let requested = params["protocolVersion"] as? String,
                  params["capabilities"] is [String: Any],
                  let client = params["clientInfo"] as? [String: Any],
                  client["name"] is String, client["version"] is String else {
                return Self.rpcError(status: 400, id: id, code: -32602, message: "Invalid initialize request")
            }
            let negotiated = Self.supportedVersions.contains(requested) ? requested : Self.supportedVersions[0]
            let createdID = UUID().uuidString.lowercased()
            guard lock.withLock({
                guard requestGeneration == generation else { return false }
                sessions = sessions.filter { Self.isAlive($0.value) }
                if let oldest = sessions.min(by: { $0.value.lastSeen < $1.value.lastSeen }),
                   sessions.count >= Self.maxSessions {
                    sessions.removeValue(forKey: oldest.key)
                }
                sessions[createdID] = Session(version: negotiated)
                return true
            }) else { return .init(status: 401) }
            var response = Self.rpcResult(id, value: [
                "protocolVersion": negotiated,
                "capabilities": ["tools": [:]],
                "serverInfo": ["name": "weclaw", "version": "0.1.0"],
                "instructions": "Local WeClaw Send only. Confirm the exact file before direct sending. If the outcome is unclear, check the app instead of repeating it."
            ])
            response.headers["Mcp-Session-Id"] = createdID
            return response
        }
        guard let sessionID else { return .init(status: 400) }
        let sessionState = lock.withLock { () -> Int in
            guard requestGeneration == generation, var session = sessions[sessionID],
                  Self.isAlive(session) else { return 404 }
            guard version == nil || version == session.version else { return 400 }
            if rpcMethod == "notifications/initialized" && id == nil { session.initialized = true }
            session.lastSeen = .now
            sessions[sessionID] = session
            return session.initialized || rpcMethod == "ping" ? 200 : 409
        }
        if sessionState == 409 {
            return Self.rpcError(status: 400, id: id, code: -32002, message: "Server not initialized")
        }
        guard sessionState == 200 else { return .init(status: sessionState) }
        guard let id else { return .init(status: 202) } // Never run tools submitted as notifications.

        switch rpcMethod {
        case "ping": return Self.rpcResult(id, value: [:])
        case "tools/list": return Self.rpcResult(id, value: ["tools": MCPToolCatalog.tools])
        case "tools/call":
            guard let name = params["name"] as? String,
                  params["arguments"] == nil || params["arguments"] is [String: Any] else {
                return Self.rpcError(status: 200, id: id, code: -32602, message: "Invalid tool params")
            }
            let args = params["arguments"] as? [String: Any] ?? [:]
            do {
                let result = try await call(name, args: args, coordinator: coordinator, sendHandler: sendHandler)
                return Self.toolResult(id, value: result)
            } catch {
                return Self.toolResult(id, value: ["error": error.localizedDescription], failed: true)
            }
        case "resources/list", "resources/templates/list", "prompts/list":
            let key = rpcMethod == "resources/templates/list" ? "resourceTemplates" : String(rpcMethod.split(separator: "/")[0])
            return Self.rpcResult(id, value: [key: []])
        default:
            return Self.rpcError(status: 200, id: id, code: -32601, message: "Method not found")
        }
    }

    private struct ToolError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private func call(
        _ name: String, args: [String: Any], coordinator: SendCoordinator, sendHandler: LocalAPISendHandler?
    ) async throws -> [String: Any] {
        let inbox = MCPInbox(root: inboxRoot)
        switch name {
        case "weclaw_status":
            guard args.isEmpty else { throw ToolError(message: "不支持的工具参数") }
            let snapshot = await coordinator.snapshot()
            let formatter = ISO8601DateFormatter()
            return try Self.object(HealthResponse(
                queueDepth: snapshot.queueDepth, weChatConnected: snapshot.weChatConnected,
                maxSendBytes: SendCoordinator.maxSendBytes,
                lastSendAt: snapshot.lastSendAt.map(formatter.string(from:)),
                scheduledSendCount: snapshot.scheduledSendCount,
                nextScheduledAt: snapshot.nextScheduledAt.map(formatter.string(from:))
            ))
        case "weclaw_inbox_list":
            guard Set(args.keys).isSubset(of: ["limit", "offset"]) else {
                throw ToolError(message: "不支持的工具参数")
            }
            let limit = try Self.bounded(args["limit"], default: 20, range: 1...100)
            let offset = try Self.bounded(args["offset"], default: 0, range: 0...100_000)
            let entries = inbox.items()
            return [
                "items": entries.dropFirst(offset).prefix(limit).map(\.publicFields),
                "next_offset": offset + limit < entries.count ? (offset + limit) as Any : NSNull(),
                "total": entries.count
            ]
        case "weclaw_receive":
            guard Set(args.keys) == ["id"], let id = args["id"] as? String,
                  let (entry, path) = inbox.get(id) else {
                throw ToolError(message: "找不到该已保存的附件")
            }
            return entry.publicFields.merging(["local_path": path]) { _, value in value }
        case "weclaw_send":
            guard Set(args.keys).isSubset(of: ["file_path", "mode"]),
                  let path = args["file_path"] as? String, path.hasPrefix("/"),
                  path.utf8.count <= 8192, !path.utf8.contains(0),
                  let mode = MCPSendMode(rawValue: args["mode"] as? String ?? (args["mode"] == nil ? "basket" : "")) else {
                throw ToolError(message: "请提供本机文件的绝对路径，模式只能是 basket 或 direct")
            }
            guard let sendHandler else { throw ToolError(message: "MCP 发送需要 WeClaw Send App") }
            let result = try await sendHandler(SendRequest(
                filePath: URL(fileURLWithPath: path).standardizedFileURL.path,
                fileName: nil, mcpMode: mode
            ))
            switch result {
            case let .sent(value): return try Self.object(value)
            case let .addedToBasket(value): return try Self.object(value)
            }
        default: throw ToolError(message: "未知工具")
        }
    }

    private static func isAlive(_ session: Session) -> Bool {
        session.lastSeen.duration(to: .now) < .seconds(1800)
    }

    private static func validRPCID(_ value: Any) -> Bool {
        if value is String { return true }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return false }
        return number.doubleValue.isFinite
    }

    private static func bounded(_ raw: Any?, default fallback: Int, range: ClosedRange<Int>) throws -> Int {
        guard let raw else { return fallback }
        guard let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              let value = raw as? Int, range.contains(value) else {
            throw ToolError(message: "参数超出范围")
        }
        return value
    }

    private static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private static func object<T: Encodable>(_ value: T) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any] else {
            throw ToolError(message: "无法编码本机响应")
        }
        return object
    }

    private static func toolResult(_ id: Any, value: [String: Any], failed: Bool = false) -> MCPHTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: value, options: .sortedKeys)) ?? Data()
        return rpcResult(id, value: [
            "content": [["type": "text", "text": String(decoding: data, as: UTF8.self)]],
            "isError": failed
        ])
    }

    private static func rpcResult(_ id: Any, value: [String: Any]) -> MCPHTTPResponse {
        json(200, ["jsonrpc": "2.0", "id": id, "result": value])
    }

    private static func rpcError(status: Int, id: Any? = nil, code: Int, message: String) -> MCPHTTPResponse {
        json(status, ["jsonrpc": "2.0", "id": id ?? NSNull(), "error": ["code": code, "message": message]])
    }

    private static func json(_ status: Int, _ value: [String: Any]) -> MCPHTTPResponse {
        guard let body = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else {
            return .init(status: 500)
        }
        return .init(status: status, headers: ["Content-Type": "application/json"], body: body)
    }
}

enum MCPHTTPTokenStore {
    private static let service = "com.chacha.WeClawSend.mcp-http"
    private static let account = "loopback"

    private static var match: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    struct StoreError: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { "无法读写 WeClaw 的本机钥匙串令牌（\(status)）。" }
    }

    static func token(rotate: Bool = false) throws -> String {
        if !rotate {
            var query = match
            query[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecSuccess, let data = result as? Data, data.count == 32 { return encode(data) }
            if status != errSecItemNotFound && status != errSecSuccess { throw StoreError(status: status) }
        }
        var bytes = Data(count: 32)
        let status = bytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }
        guard status == errSecSuccess else { throw StoreError(status: status) }
        var attributes = match
        attributes[kSecValueData as String] = bytes
        let add = SecItemAdd(attributes as CFDictionary, nil)
        if add == errSecDuplicateItem {
            let update = SecItemUpdate(match as CFDictionary, [kSecValueData as String: bytes] as CFDictionary)
            guard update == errSecSuccess else { throw StoreError(status: update) }
        } else if add != errSecSuccess {
            throw StoreError(status: add)
        }
        return encode(bytes)
    }

    private static func encode(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }
}
