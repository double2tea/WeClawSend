import CryptoKit
import Foundation
#if canImport(WeClawInboxPaths)
import WeClawInboxPaths
#endif

struct InboundMessage: Decodable {
    let fromUserID: String?
    let messageType: Int?
    let messageID: String?
    let sequence: Int64?
    let createTimeMilliseconds: Int64?
    let contextToken: String?
    let items: [InboundAttachment]?

    enum CodingKeys: String, CodingKey {
        case fromUserID = "from_user_id", messageType = "message_type", messageID = "message_id"
        case sequence = "seq", createTimeMilliseconds = "create_time_ms"
        case contextToken = "context_token", items = "item_list"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fromUserID = try c.decodeIfPresent(String.self, forKey: .fromUserID)
        messageType = try c.decodeIfPresent(Int.self, forKey: .messageType)
        messageID = (try? c.decode(String.self, forKey: .messageID))
            ?? (try? c.decode(UInt64.self, forKey: .messageID)).map { String($0) }
        sequence = try? c.decode(Int64.self, forKey: .sequence)
        createTimeMilliseconds = try? c.decode(Int64.self, forKey: .createTimeMilliseconds)
        contextToken = try c.decodeIfPresent(String.self, forKey: .contextToken)
        // A malformed item must not discard other attachments in the same page.
        items = (try? c.decode([LossyAttachment].self, forKey: .items))?.map(\.value)
    }

    func isNewer(than other: Self) -> Bool {
        if sequence != other.sequence { return (sequence ?? .min) > (other.sequence ?? .min) }
        return (createTimeMilliseconds ?? .min) >= (other.createTimeMilliseconds ?? .min)
    }
}

private struct LossyAttachment: Decodable {
    let value: InboundAttachment
    init(from decoder: Decoder) throws {
        value = (try? InboundAttachment(from: decoder)) ?? .init()
    }
}

struct InboundAttachment: Decodable {
    var type: Int? = nil
    var itemID: String? = nil
    var image: Media? = nil
    var voice: Media? = nil
    var file: Media? = nil
    var video: Media? = nil

    enum CodingKeys: String, CodingKey {
        case type, itemID = "msg_id", image = "image_item", voice = "voice_item"
        case file = "file_item", video = "video_item"
    }

    struct Media: Decodable {
        let media: Reference?
        let hexKey: String?
        let fileName: String?
        let md5: String?
        let length: String?
        let encoding: Int?
        enum CodingKeys: String, CodingKey {
            case media, hexKey = "aeskey", fileName = "file_name", md5, length = "len", encoding = "encode_type"
        }
    }

    struct Reference: Codable, Equatable, Sendable {
        let fullURL: String?
        let query: String?
        let key: String?
        enum CodingKeys: String, CodingKey {
            case fullURL = "full_url", query = "encrypt_query_param", key = "aes_key"
        }

        func downloadURL() throws -> URL {
            if let fullURL, !fullURL.isEmpty {
                guard let url = URL(string: fullURL), let host = url.host?.lowercased(),
                      (host == "cdn.weixin.qq.com" || host.hasSuffix(".cdn.weixin.qq.com")),
                      url.scheme == "https", url.user == nil, url.password == nil,
                      url.port == nil || url.port == 443 else { throw InboxFailure.invalidMedia }
                return url
            }
            guard let query, !query.isEmpty else { throw InboxFailure.invalidMedia }
            var parts = URLComponents(string: "https://novac2c.cdn.weixin.qq.com/c2c/download")!
            parts.queryItems = [.init(name: "encrypted_query_param", value: query)]
            return parts.url!
        }

        func encryptionKey(hex: String?) throws -> Data {
            if let hex, !hex.isEmpty, let key = Self.hexKey(hex) { return key }
            if let key, let bytes = Data(base64Encoded: key) {
                if bytes.count == 16 { return bytes }
                if let string = String(data: bytes, encoding: .utf8), let key = Self.hexKey(string) { return key }
            }
            throw InboxFailure.invalidMedia
        }

        private static func hexKey(_ string: String) -> Data? {
            let chars = Array(string.utf8)
            guard chars.count == 32 else { return nil }
            var result = Data()
            for i in stride(from: 0, to: chars.count, by: 2) {
                guard let byte = UInt8(String(decoding: chars[i...i+1], as: UTF8.self), radix: 16) else { return nil }
                result.append(byte)
            }
            return result
        }
    }
}

enum InboxFailure: LocalizedError {
    case invalidMedia, tooLarge, fileLimit(Int), download(Int), integrity

    var errorDescription: String? {
        switch self {
        case .invalidMedia: "微信没有提供可用的附件信息"
        case .tooLarge: "附件超过本机收件上限"
        case let .fileLimit(mib): "附件超过本机收件上限（\(mib) MiB）"
        case .download(401), .download(403), .download(404), .download(410):
            "微信附件已不可下载，请让对方重新发送"
        case let .download(code): "微信附件下载失败（HTTP \(code)）"
        case .integrity: "文件大小或校验不匹配，请重新发送"
        }
    }
}

struct WeChatInboxItem: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let account: String
    var name: String
    let kind: Int
    let date: Date
    var reference: InboundAttachment.Reference?
    var hexKey: String?
    let expectedSize: Int?
    let expectedMD5: String?
    var saved = false
    var failure: String? = nil
    // Optional on disk so older versions and existing records remain readable.
    var retryCount: Int? = nil
    var retryAfter: Date? = nil
    var storageID: UUID? = nil
    var trashedAt: Date? = nil
    var announcesArrival: Bool? = nil

    func isReadyToDownload(for account: String?, now: Date = .now) -> Bool {
        self.account == account && !saved && failure == nil && reference != nil
            && (retryAfter.map { $0 <= now } ?? true)
    }

    mutating func recordDownloadFailure(_ error: Error, now: Date = .now) {
        let transient: Bool
        switch error {
        case let InboxFailure.download(code):
            transient = [408, 425, 429].contains(code) || (500...599).contains(code)
        case let error as URLError:
            transient = [.timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
                         .networkConnectionLost, .notConnectedToInternet,
                         .resourceUnavailable, .dataNotAllowed].contains(error.code)
        default:
            transient = false
        }
        let delays: [TimeInterval] = [5, 20, 60]
        let attempt = max(0, retryCount ?? 0)
        if transient, attempt < delays.count {
            retryCount = attempt + 1
            retryAfter = now.addingTimeInterval(delays[attempt])
            failure = nil
        } else {
            retryAfter = nil
            failure = (error as? InboxFailure)?.localizedDescription
                ?? (transient ? "网络仍不可用，连接恢复后可手动重试" : "无法保存附件，请重试")
        }
    }

    mutating func resetDownloadRetry() {
        failure = nil
        retryCount = nil
        retryAfter = nil
    }

    var kindLabel: String {
        switch kind {
        case 2: "图片"
        case 3: "语音"
        case 5: "视频"
        default: "文件"
        }
    }
}

/// The inbox can organize media sent as a generic file without changing its WeChat/MCP wire kind.
enum InboxDisplayCategory: String, CaseIterable {
    case file = "文件", image = "图片", video = "视频", audio = "音频", voice = "语音"

    init(_ item: WeChatInboxItem) {
        switch item.kind {
        case 2: self = .image
        case 3: self = .voice
        case 5: self = .video
        default:
            switch FilePreviewKind(fileName: item.name) {
            case .image: self = .image
            case .video: self = .video
            case .audio: self = .audio
            default: self = .file
            }
        }
    }

    var symbol: String {
        switch self {
        case .file: "doc"
        case .image: "photo"
        case .video: "film"
        case .audio: "music.note"
        case .voice: "waveform"
        }
    }
}

struct WeChatInboxDay: Identifiable {
    var id: Date { date }
    let date: Date
    let items: [WeChatInboxItem]

    static func groups(_ items: [WeChatInboxItem], calendar: Calendar = .current) -> [Self] {
        Dictionary(grouping: items) { calendar.startOfDay(for: $0.date) }
            .map { date, items in
                Self(date: date, items: items.sorted {
                    $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date
                })
            }
            .sorted { $0.date > $1.date }
    }

    func title(now: Date = .now, calendar: Calendar = .current) -> String {
        let today = calendar.startOfDay(for: now)
        if date == today { return "今天" }
        if date == calendar.date(byAdding: .day, value: -1, to: today) { return "昨天" }
        return date.formatted(.dateTime.year().month().day())
    }
}

private final class InboxNoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

enum InboxFileLimit: Int, CaseIterable, Sendable {
    case mib128 = 128, mib256 = 256, mib512 = 512, mib1024 = 1024

    static let defaultLimit = Self.mib512
    var bytes: Int { rawValue * 1024 * 1024 }
    var title: String { self == .mib1024 ? "1 GiB" : "\(rawValue) MiB" }
}

struct InboxStorageStatus: Equatable, Sendable {
    let directory: URL
    let isCustom: Bool
    let attachmentBytes: Int64
    let freeBytes: Int64?
    var isWarning: Bool { (freeBytes ?? 0) < InboxStoragePaths.warningBytes }
}

/// Read state is based on stable item IDs, not the remote message timestamp;
/// retries, app relaunch and out-of-order deliveries don't generate new alerts.
struct InboxReadState {
    private(set) var viewedIDs: Set<String> = []

    mutating func markViewed(_ items: [WeChatInboxItem]) -> Bool {
        let previousCount = viewedIDs.count
        viewedIDs.formUnion(items.lazy.filter { $0.announcesArrival == true }.map(\.id))
        return viewedIDs.count != previousCount
    }

    func unreadCount(_ items: [WeChatInboxItem]) -> Int {
        items.count { $0.announcesArrival == true && !viewedIDs.contains($0.id) }
    }
}

struct WeChatInboxStore: Sendable {
    let paths: InboxStoragePaths
    var root: URL { paths.root }

    init(root: URL? = nil) { paths = InboxStoragePaths(root: root) }

    private func directory(_ id: String) -> URL { root.appending(path: id, directoryHint: .isDirectory) }
    private func metadata(_ id: String) -> URL { directory(id).appending(path: "item.json") }

    func fileURL(_ item: WeChatInboxItem) -> URL {
        // Used only to construct paths for fresh, validated records and fixtures.
        directory(item.id).appending(path: "Files", directoryHint: .isDirectory).appending(path: item.name)
    }

    func availableFileURL(_ item: WeChatInboxItem) -> URL? {
        guard item.saved, Self.safeName(item.name, fallback: "") == item.name else { return nil }
        return paths.existingAttachment(id: item.id, name: item.name, storageID: item.storageID)
    }

    func storageStatus(items: [WeChatInboxItem]) -> InboxStorageStatus {
        let selected = try? paths.current()
        let bytes = items.lazy.compactMap(availableFileURL).reduce(Int64(0)) { total, url in
            let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            return total + Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        }
        return InboxStorageStatus(directory: selected?.directory ?? root, isCustom: selected?.id != nil,
                                  attachmentBytes: bytes, freeBytes: selected.flatMap { paths.freeBytes(in: $0) })
    }

    static func safeName(_ raw: String?, fallback: String) -> String {
        let base = raw?.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last.map(String.init) ?? ""
        let clean = String(base.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !clean.hasPrefix("."), clean.utf8.count <= 240 else { return fallback }
        return clean
    }

    func stage(_ message: InboundMessage, account: String) throws {
        for (index, item) in (message.items ?? []).enumerated() {
            let media: InboundAttachment.Media?
            let suffix: String
            switch item.type {
            case 2: media = item.image; suffix = "image"
            case 3:
                media = item.voice
                suffix = [1: "pcm", 2: "adpcm", 4: "spx", 5: "amr", 6: "silk", 7: "mp3", 8: "spx"][media?.encoding ?? 0] ?? "audio"
            case 4: media = item.file; suffix = "bin"
            case 5: media = item.video; suffix = "video"
            default: continue
            }
            // Keep one durable record per item before acknowledging the poll cursor.
            let identity = message.messageID ?? "\(message.sequence ?? 0):\(message.createTimeMilliseconds ?? 0):\(item.itemID ?? ""):\(media?.media?.query ?? media?.media?.fullURL ?? "")"
            let id = SHA256.hash(data: Data([account, message.fromUserID ?? "", identity, String(index)].joined(separator: "\u{001F}").utf8))
                .map { String(format: "%02x", $0) }.joined()
            guard !FileManager.default.fileExists(atPath: metadata(id).path) else { continue }
            let date = message.createTimeMilliseconds.map { Date(timeIntervalSince1970: Double($0) / 1000) } ?? .now
            var record = WeChatInboxItem(
                id: id, account: account, name: Self.safeName(media?.fileName, fallback: "微信-\(id.prefix(8)).\(suffix)"),
                kind: item.type ?? 4, date: date, reference: media?.media, hexKey: media?.hexKey,
                expectedSize: media?.length.flatMap(Int.init), expectedMD5: media?.md5
            )
            // Legacy records intentionally stay silent after the update.
            record.announcesArrival = true
            if media?.media == nil { record.failure = InboxFailure.invalidMedia.localizedDescription }
            try write(record)
        }
    }

    func item(id: String) -> WeChatInboxItem? {
        guard InboxStoragePaths.validItemID(id),
              let data = try? Data(contentsOf: metadata(id)),
              let item = try? JSONDecoder().decode(WeChatInboxItem.self, from: data),
              item.id == id, Self.safeName(item.name, fallback: "") == item.name, !item.name.isEmpty
        else { return nil }
        return item
    }

    func items() -> [WeChatInboxItem] {
        ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
            .compactMap { item(id: $0.lastPathComponent) }
            .filter { $0.trashedAt == nil || availableFileURL($0) != nil }
            .sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
    }

    func write(_ item: WeChatInboxItem) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory(item.id), withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(item).write(to: metadata(item.id), options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: metadata(item.id).path)
    }

    enum TrashFailure: LocalizedError {
        case copyUnavailable
        case inUse

        var errorDescription: String? {
            switch self {
            case .copyUnavailable: "找不到可移走的本机副本。"
            case .inUse: "文件仍被文件篮或待发任务使用，请先移除引用或取消任务。"
            }
        }
    }

    func trashAttachment(
        id: String,
        protectedURLs: [URL],
        moveToTrash: (URL) throws -> Void = {
            try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
        }
    ) throws {
        guard let original = item(id: id), let file = availableFileURL(original) else {
            throw TrashFailure.copyUnavailable
        }
        let path = file.standardizedFileURL.path
        guard !protectedURLs.contains(where: { url in
            let reference = url.standardizedFileURL.resolvingSymlinksInPath().path
            return path == reference || path.hasPrefix(reference == "/" ? "/" : reference + "/")
        }) else { throw TrashFailure.inUse }

        // Keep the metadata for deduplication. A failed move or an interruption
        // before the move still leaves the original visible; Finder Put Back
        // also makes it visible again when the original path is restored.
        var marked = original
        marked.trashedAt = .now
        try write(marked)
        do {
            try moveToTrash(file)
        } catch {
            try? write(original)
            throw error
        }
    }

    func download(
        _ item: WeChatInboxItem,
        limit: InboxFileLimit = .defaultLimit,
        onProgress: (@MainActor @Sendable (Double) -> Void)? = nil
    ) async throws -> WeChatInboxItem {
        var result = item
        let fm = FileManager.default
        guard let reference = item.reference else { throw InboxFailure.invalidMedia }
        // iLink also delivers plaintext images without a key; other kinds require a key.
        let key: Data? = if item.kind == 2, (item.hexKey ?? "").isEmpty, (reference.key ?? "").isEmpty {
            nil
        } else {
            try reference.encryptionKey(hex: item.hexKey)
        }
        if let bytes = item.expectedSize, bytes < 0 || bytes > limit.bytes { throw InboxFailure.fileLimit(limit.rawValue) }
        let url = try reference.downloadURL()
        let destination = try paths.current()
        let budget = Int64(min(item.expectedSize ?? limit.bytes, limit.bytes))
        try paths.requireSpace(in: destination, workingBytes: (budget + 16) * (key == nil ? 1 : 2))
        try Task.checkCancellation()
        // Keep new temporary files on the destination disk, not on the startup disk.
        let dir = destination.directory.appending(path: item.id, directoryHint: .isDirectory)
        guard dir.resolvingSymlinksInPath().path == dir.path else { throw InboxStoragePaths.Failure.unavailable }
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: destination.id == nil,
                                   attributes: [.posixPermissions: 0o700])
        }
        guard (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        else { throw InboxStoragePaths.Failure.unavailable }
        let sealed = dir.appending(path: "download.partial")
        let clear = dir.appending(path: "decrypted.partial")
        defer { try? fm.removeItem(at: sealed); try? fm.removeItem(at: clear) }
        try? fm.removeItem(at: sealed)
        try? fm.removeItem(at: clear)
        let session = URLSession(configuration: .ephemeral, delegate: InboxNoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.timeoutInterval = 45
        let (stream, response) = try await session.bytes(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200 else {
            throw InboxFailure.download((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        guard response.expectedContentLength <= Int64(limit.bytes + 16) else { throw InboxFailure.fileLimit(limit.rawValue) }
        guard fm.createFile(atPath: sealed.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let file = try FileHandle(forWritingTo: sealed)
        defer { try? file.close() }
        var chunk = Data()
        chunk.reserveCapacity(64 * 1024)
        var total = 0
        var nextSpaceCheck = 8 * 1024 * 1024
        // Use the HTTP payload length, not the plaintext size of an encrypted attachment.
        let length = response.expectedContentLength
        var nextReport = ContinuousClock.now + .milliseconds(240)
        for try await byte in stream {
            total += 1
            guard total <= limit.bytes + 16 else { throw InboxFailure.fileLimit(limit.rawValue) }
            chunk.append(byte)
            if chunk.count == 64 * 1024 {
                try Task.checkCancellation()
                if total >= nextSpaceCheck {
                    try paths.requireSpace(in: destination, workingBytes: Int64(chunk.count))
                    nextSpaceCheck += 8 * 1024 * 1024
                }
                try file.write(contentsOf: chunk)
                chunk.removeAll(keepingCapacity: true)
                if let onProgress, length > 0, total < length, ContinuousClock.now >= nextReport {
                    await onProgress(Double(total) / Double(length))
                    nextReport = .now + .milliseconds(200)
                }
            }
        }
        try file.write(contentsOf: chunk)
        try file.close()
        let payload: URL
        if let key {
            try paths.requireSpace(in: destination, workingBytes: Int64(total))
            let decrypted: EncryptedFileMetadata
            do {
                decrypted = try WeChatCrypto.aes128ECBDecryptFile(at: sealed, to: clear, key: key, maxBytes: limit.bytes)
            } catch InboxFailure.tooLarge {
                throw InboxFailure.fileLimit(limit.rawValue)
            }
            if let size = item.expectedSize, size != decrypted.plaintextSize { throw InboxFailure.integrity }
            if let md5 = item.expectedMD5, !md5.isEmpty, md5.lowercased() != decrypted.plaintextMD5 {
                throw InboxFailure.integrity
            }
            payload = clear
        } else {
            guard total <= limit.bytes else { throw InboxFailure.fileLimit(limit.rawValue) }
            payload = sealed
        }
        if item.kind == 2 || item.kind == 5 {
            let header = try FileHandle(forReadingFrom: payload)
            defer { try? header.close() }
            let bytes = [UInt8](try header.read(upToCount: 16) ?? Data())
            let suffix: String? = if bytes.starts(with: [0xff, 0xd8, 0xff]) { "jpg" }
                else if bytes.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) { "png" }
                else if bytes.starts(with: Array("GIF8".utf8)) { "gif" }
                else if bytes.count >= 12, bytes.starts(with: Array("RIFF".utf8)),
                        Array(bytes[8..<12]) == Array("WEBP".utf8) { "webp" }
                else if bytes.count >= 12, Array(bytes[4..<8]) == Array("ftyp".utf8) {
                    switch String(decoding: bytes[8..<12], as: UTF8.self) {
                    case "heic", "heix", "mif1": "heic"
                    case "avif", "avis": "avif"
                    case "qt  ": "mov"
                    default: item.kind == 5 ? "mp4" : nil
                    }
                }
                else { nil }
            if key == nil, suffix == nil { throw InboxFailure.invalidMedia }
            if let suffix { result.name = "微信-\(item.id.prefix(8)).\(suffix)" }
        }
        try Task.checkCancellation()
        result.storageID = destination.id
        guard let target = paths.attachmentURL(id: result.id, name: result.name, storageID: destination.id),
              target.resolvingSymlinksInPath().path == target.path else { throw InboxStoragePaths.Failure.unavailable }
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        if fm.fileExists(atPath: target.path) {
            // Do not adopt an unrelated or substituted file from a writable custom folder.
            _ = try fm.replaceItemAt(target, withItemAt: payload, backupItemName: nil,
                                     options: [.usingNewMetadataOnly])
        } else {
            try fm.moveItem(at: payload, to: target)
        }
        result.saved = true
        result.resetDownloadRetry()
        result.reference = nil
        result.hexKey = nil
        try write(result)
        return result
    }
}
