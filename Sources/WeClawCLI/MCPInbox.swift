import Foundation

struct MCPInbox {
    let root: URL

    init(root: URL? = nil) {
        self.root = (root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "WeClawSend/WeChat Inbox", directoryHint: .isDirectory)).standardizedFileURL
    }

    struct Entry: Decodable {
        let id: String
        let name: String
        let kind: Int
        let date: Date
        let saved: Bool

        // Do not decode or expose pending media URLs, tokens, or keys.
        var publicFields: [String: Any] {
            ["id": id, "name": name, "kind": [2: "image", 3: "voice", 5: "video"][kind] ?? "file",
             "received_at": ISO8601DateFormatter().string(from: date)]
        }
    }

    static func validID(_ id: String) -> Bool {
        id.utf8.count == 64 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    func items() -> [Entry] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return urls.compactMap { get($0.lastPathComponent)?.0 }
            .sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
    }

    func get(_ id: String) -> (Entry, String)? {
        guard Self.validID(id) else { return nil }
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
        let file = directory.appending(path: "Files", directoryHint: .isDirectory).appending(path: item.name)
        guard file.resolvingSymlinksInPath().standardizedFileURL.path == file.path,
              (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        else { return nil }
        return (item, file.path)
    }
}
