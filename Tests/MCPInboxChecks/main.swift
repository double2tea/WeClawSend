import Foundation

@main
struct MCPInboxChecks {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: UUID().uuidString).resolvingSymlinksInPath()
        defer { try? fm.removeItem(at: root) }
        func fixture(id: String, saved: Bool, name: String = "音效.wav", storageID: UUID? = nil) throws -> URL {
            let parent = root.appending(path: id)
            let file = parent.appending(path: "Files/音效.wav")
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("sound".utf8).write(to: file)
            var record: [String: Any] = [
                "id": id, "name": name, "saved": saved, "kind": 4, "date": 100.0,
                "reference": ["key": "never-expose"]
            ]
            if let storageID { record["storageID"] = storageID.uuidString }
            try JSONSerialization.data(withJSONObject: record).write(to: parent.appending(path: "item.json"))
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
        let parent = root.deletingLastPathComponent().appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: parent) }
        try fm.createDirectory(at: parent, withIntermediateDirectories: false)
        try inbox.paths.select(parent: parent)
        let target = try inbox.paths.current()
        precondition(target.directory.lastPathComponent == "WeClaw 附件" && target.id != nil)
        let customID = String(repeating: "e", count: 64)
        let staleID = String(repeating: "f", count: 64)
        let staleDefaultFile = try fixture(id: customID, saved: true, storageID: target.id)
        let customFile = inbox.paths.attachmentURL(id: customID, name: "音效.wav", storageID: target.id)!
        precondition(inbox.get(customID) == nil) // no fallback to an unrelated legacy copy
        precondition(fm.fileExists(atPath: staleDefaultFile.path))
        try fm.createDirectory(at: customFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("custom sound".utf8).write(to: customFile)
        _ = try fixture(id: staleID, saved: true, storageID: UUID())
        precondition(inbox.get(staleID) == nil)
        precondition(inbox.get(customID)?.1 == customFile.path)
        precondition(inbox.get(good)?.1 == file.path)
        try inbox.paths.reset()
        let reset = try inbox.paths.current()
        precondition(reset.id == nil)
        precondition(inbox.get(customID)?.1 == customFile.path)
        try inbox.paths.select(parent: parent)
        let reselected = try inbox.paths.current()
        precondition(reselected.id == target.id)
        try fm.removeItem(at: target.directory)
        precondition(inbox.paths.freeBytes(in: target) == nil)
        precondition(inbox.get(customID) == nil)
        precondition(!InboxStoragePaths.canStart(freeBytes: 2 * InboxStoragePaths.gib, workingBytes: 1))
        precondition(InboxStoragePaths.canStart(freeBytes: 3 * InboxStoragePaths.gib, workingBytes: InboxStoragePaths.gib))
        print("MCP inbox checks passed")
    }
}
