import Foundation

public enum MCPToolCatalog {
    public static var tools: [[String: Any]] {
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

}
