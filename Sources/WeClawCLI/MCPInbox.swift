import Foundation
#if canImport(WeClawInboxPaths)
import WeClawInboxPaths
#endif

struct MCPInbox {
    let paths: InboxStoragePaths
    var root: URL { paths.root }

    init(root: URL? = nil) { paths = InboxStoragePaths(root: root) }

    struct Entry: Decodable {
        let id: String
        let name: String
        let kind: Int
        let date: Date
        let saved: Bool
        let storageID: UUID?

        // Do not decode or expose pending media URLs, tokens, or keys.
        var publicFields: [String: Any] {
            ["id": id, "name": name, "kind": [2: "image", 3: "voice", 5: "video"][kind] ?? "file",
             "received_at": ISO8601DateFormatter().string(from: date)]
        }
    }

    static func validID(_ id: String) -> Bool { InboxStoragePaths.validItemID(id) }

    func items() -> [Entry] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return urls.compactMap { get($0.lastPathComponent)?.0 }
            .sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
    }

    func get(_ id: String) -> (Entry, String)? {
        guard InboxStoragePaths.validItemID(id) else { return nil }
        let directory = root.appending(path: id, directoryHint: .isDirectory)
        let metadata = directory.appending(path: "item.json")
        guard metadata.resolvingSymlinksInPath().standardizedFileURL.path == metadata.path,
              let values = try? metadata.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true, let size = values.fileSize, size <= 65_536,
              let data = try? Data(contentsOf: metadata),
              let item = try? JSONDecoder().decode(Entry.self, from: data),
              item.saved, item.id == id, !item.name.isEmpty, !item.name.hasPrefix("."),
              !item.name.contains("/"), !item.name.contains("\\"), !item.name.utf8.contains(0)
        else { return nil }
        guard let file = paths.existingAttachment(id: item.id, name: item.name, storageID: item.storageID)
        else { return nil }
        return (item, file.path)
    }
}
