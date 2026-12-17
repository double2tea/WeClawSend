import Foundation

@main
struct MCPInboxChecks {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: UUID().uuidString).resolvingSymlinksInPath()
        defer { try? fm.removeItem(at: root) }
        func fixture(id: String, saved: Bool, name: String = "音效.wav") throws -> URL {
            let parent = root.appending(path: id)
            let file = parent.appending(path: "Files/音效.wav")
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("sound".utf8).write(to: file)
            try JSONSerialization.data(withJSONObject: [
                "id": id, "name": name, "saved": saved, "kind": 4, "date": 100.0,
                "reference": ["key": "never-expose"]
            ]).write(to: parent.appending(path: "item.json"))
            return file
        }
        let good = String(repeating: "a", count: 64)
        let pending = String(repeating: "b", count: 64)
        let bad = String(repeating: "c", count: 64)
        let link = String(repeating: "d", count: 64)
        let file = try fixture(id: good, saved: true)
        _ = try fixture(id: pending, saved: false)
        _ = try fixture(id: bad, saved: true, name: "../../other.wav")
        let symbolic = try fixture(id: link, saved: true)
        try fm.removeItem(at: symbolic)
        try fm.createSymbolicLink(at: symbolic, withDestinationURL: file)
        let inbox = MCPInbox(root: root)
        precondition(inbox.items().map(\.id) == [good])
        precondition(inbox.get(good)?.1 == file.path)
        precondition(inbox.get(good)?.0.publicFields["reference"] == nil)
        precondition(inbox.get("../") == nil)
        print("MCP inbox checks passed")
    }
}
