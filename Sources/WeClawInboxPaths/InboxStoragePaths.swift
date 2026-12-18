import Foundation

/// Shared by the app and the stdio MCP client. The index stays in Application Support.
public struct InboxStoragePaths: Sendable {
    public struct Destination: Equatable, Sendable {
        public let id: UUID?
        public let directory: URL
    }

    private struct Locations: Codable {
        var selected: UUID?
        var folders: [UUID: String] = [:]
    }

    public enum Failure: LocalizedError {
        case unavailable, lowSpace

        public var errorDescription: String? {
            switch self {
            case .unavailable: "保存目录不可用。请接回磁盘，或到「设置 → 收件箱」更换目录。"
            case .lowSpace: "保存磁盘空间不足，已暂停下载；释放空间或更换目录后会继续。"
            }
        }
    }

    public static let gib: Int64 = 1_073_741_824
    public static let warningBytes = 5 * gib
    public static let reserveBytes = 2 * gib
    public let root: URL

    public init(root: URL? = nil) {
        self.root = (root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "WeClawSend/WeChat Inbox", directoryHint: .isDirectory))
            .resolvingSymlinksInPath().standardizedFileURL
    }

    private var manifest: URL { root.appending(path: "locations.json") }

    private func read() throws -> Locations {
        let fm = FileManager.default
        guard manifest.resolvingSymlinksInPath().path == manifest.path else { throw Failure.unavailable }
        guard fm.fileExists(atPath: manifest.path) else { return Locations() }
        guard let values = try? manifest.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let bytes = values.fileSize, bytes < 1_048_576
        else { throw Failure.unavailable }
        guard let data = try? Data(contentsOf: manifest),
              let locations = try? JSONDecoder().decode(Locations.self, from: data)
        else { throw Failure.unavailable }
        return locations
    }

    private func write(_ locations: Locations) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(locations).write(to: manifest, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: manifest.path)
    }

    /// Selects a dedicated child folder; previous locations stay registered for old attachments.
    public func select(parent: URL) throws {
        let fm = FileManager.default
        let parent = parent.resolvingSymlinksInPath().standardizedFileURL
        let chosen = parent.appending(path: "WeClaw 附件", directoryHint: .isDirectory)
        guard parent.path != root.path, !parent.path.hasPrefix(root.path + "/"),
              chosen.resolvingSymlinksInPath().path == chosen.path,
              (try? parent.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        else { throw Failure.unavailable }
        var list = try read()
        let id = list.folders.first { $0.value == chosen.path }?.key ?? UUID()
        if !fm.fileExists(atPath: chosen.path) {
            try fm.createDirectory(at: chosen, withIntermediateDirectories: false,
                                   attributes: [.posixPermissions: 0o700])
        }
        guard (try? chosen.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
              fm.isWritableFile(atPath: chosen.path) else { throw Failure.unavailable }
        list.folders[id] = chosen.path
        list.selected = id
        try write(list)
    }

    public func reset() throws {
        var list = try read()
        list.selected = nil
        try write(list)
    }

    public func current() throws -> Destination {
        let list = try read()
        return try destination(list.selected, in: list)
    }

    private func destination(_ id: UUID?, in list: Locations) throws -> Destination {
        guard let id else { return Destination(id: nil, directory: root) }
        guard let path = list.folders[id], path.hasPrefix("/") else { throw Failure.unavailable }
        return Destination(id: id, directory: URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL)
    }

    public static func validItemID(_ id: String) -> Bool {
        id.utf8.count == 64 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    public func attachmentURL(id: String, name: String, storageID: UUID?) -> URL? {
        guard Self.validItemID(id), !name.isEmpty, !name.hasPrefix("."),
              !name.contains("/"), !name.contains("\\"), !name.utf8.contains(0) else { return nil }
        let destination: Destination
        if let storageID {
            guard let list = try? read(), let stored = try? self.destination(storageID, in: list) else { return nil }
            destination = stored
        } else {
            destination = Destination(id: nil, directory: root)
        }
        return destination.directory.appending(path: id, directoryHint: .isDirectory)
            .appending(path: "Files", directoryHint: .isDirectory).appending(path: name)
    }

    public func existingAttachment(id: String, name: String, storageID: UUID?) -> URL? {
        guard let file = attachmentURL(id: id, name: name, storageID: storageID),
              file.resolvingSymlinksInPath().path == file.path,
              (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
        return file
    }

    public func freeBytes(in destination: Destination) -> Int64? {
        let fm = FileManager.default
        let folder = destination.directory
        guard folder.resolvingSymlinksInPath().path == folder.path else { return nil }
        var probe = folder
        if destination.id == nil {
            // A new default inbox may not have been created yet.
            while !fm.fileExists(atPath: probe.path), probe.path != "/" {
                probe.deleteLastPathComponent()
            }
        }
        guard (try? probe.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
              fm.isWritableFile(atPath: probe.path),
              let values = try? fm.attributesOfFileSystem(forPath: probe.path)
        else { return nil }
        return (values[.systemFreeSize] as? NSNumber)?.int64Value
    }

    public static func canStart(freeBytes: Int64, workingBytes: Int64) -> Bool {
        freeBytes >= reserveBytes && freeBytes - reserveBytes >= workingBytes
    }

    public func requireSpace(in destination: Destination, workingBytes: Int64) throws {
        guard let free = freeBytes(in: destination) else { throw Failure.unavailable }
        guard Self.canStart(freeBytes: free, workingBytes: workingBytes) else { throw Failure.lowSpace }
    }
}
