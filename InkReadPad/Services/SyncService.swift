import Foundation
import CryptoKit

/// 和 Windows 端（InkRead 内置的 TCP HTTP 服务）对接的同步客户端。
///
/// 协议：
///   GET    /api/info              设备名 + 配对码
///   GET    /api/list              文件清单（path/size/md5/modifiedAt）+ 删除墓碑
///   GET    /api/index             folders.json
///   POST   /api/index             合并后的 folders.json
///   GET    /api/file?path=        下载
///   POST   /api/file?path=        上传（body 原始字节）
///   DELETE /api/file?path=        删除
///   GET    /api/deleted           墓碑
///   POST   /api/deleted           合并后的墓碑
///
/// 合并规则：
///   - 文件：两端都有且 md5 不同 → 修改时间新的覆盖旧的（差值 < 2 秒算冲突，本地优先并计数）
///   - 索引 folders.json：按 Id 取并集，同 Id 取 ModifiedAt 新的
///   - 删除：墓碑取并集，墓碑时间晚于条目修改时间才真正删除，避免刚建的同名项被误删
struct SyncReport {
    var downloaded = 0
    var uploaded = 0
    var deleted = 0
    var conflicts = 0
    var logs: [String] = []

    var summary: String {
        "完成：下载 \(downloaded)，上传 \(uploaded)，删除 \(deleted)"
            + (conflicts > 0 ? "，冲突 \(conflicts)（保留本机）" : "")
    }
}

enum SyncError: LocalizedError {
    case badAddress
    case badResponse(String)
    case pairCodeMismatch
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .badAddress: return "地址格式不对，应该像 192.168.1.10:8790"
        case .badResponse(let what): return "返回内容无法识别（\(what)）"
        case .pairCodeMismatch: return "配对码不正确"
        case .http(let code, let path): return "请求失败 \(code)：\(path)"
        }
    }
}

private struct RemoteFile: Decodable {
    let path: String
    let size: Int
    let md5: String
    let modifiedAt: String
}

private struct RemoteManifest: Decodable {
    let files: [RemoteFile]
    let deleted: [Tombstone]

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        files = try container.decodeIfPresent([RemoteFile].self, forKey: .files) ?? []
        deleted = try container.decodeIfPresent([Tombstone].self, forKey: .deleted) ?? []
    }

    enum CodingKeys: String, CodingKey { case files, deleted }
}

private struct RemoteInfo: Decodable {
    let name: String
    let pairCode: String
}

@MainActor
final class SyncClient {
    private let store: LibraryStore
    private let baseURL: URL
    private let code: String
    private let session: URLSession
    private var report = SyncReport()
    /// 实时日志回调（同步过程中一边跑一边追加）
    var onLog: ((String) -> Void)?

    init(store: LibraryStore, address: String, code: String) throws {
        var host = address.trimmingCharacters(in: .whitespacesAndNewlines)
        host = host.replacingOccurrences(of: "http://", with: "")
        if host.hasSuffix("/") { host.removeLast() }
        guard !host.isEmpty, !code.isEmpty,
              let url = URL(string: "http://\(host)") else {
            throw SyncError.badAddress
        }
        self.store = store
        self.baseURL = url
        self.code = code

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config)
    }

    // MARK: - 主流程

    func run() async throws -> SyncReport {
        report = SyncReport()

        // 1. 握手：地址 + 配对码
        let info: RemoteInfo = try await getJSON("api/info", auth: false)
        guard info.pairCode == code else { throw SyncError.pairCodeMismatch }
        log("已连接 \(info.name)")

        // 2. 远端清单 + 索引
        let manifest: RemoteManifest = try await getJSON("api/list")
        let remoteIndex: [LibraryItem] = try await getJSON("api/index")
        log("远端：\(manifest.files.count) 个文件，\(remoteIndex.count) 个条目")

        // 3. 先合并删除墓碑：被删的条目不能靠索引并集「复活」
        try await syncTombstones(remote: manifest.deleted)
        let tombstones = Dictionary(store.tombstones().map { ($0.Id, $0) }, uniquingKeysWith: { a, b in
            a.DeletedAt > b.DeletedAt ? a : b
        })

        // 4. 合并索引并回写两端（跳过已被墓碑删除的条目）
        let mergedIndex = mergeIndex(local: store.items, remote: remoteIndex, tombstones: tombstones)
        try await postJSON("api/index", body: mergedIndex)
        if mergedIndex != store.items {
            store.replaceItems(mergedIndex)
            log("资料库索引已合并（\(mergedIndex.count) 项）")
        }

        // 5. 文件差集
        let remoteFiles: [String: RemoteFile] = manifest.files.reduce(into: [:]) { $0[$1.path] = $1 }
        let localFiles = localManifest()
        let tombstoned = Set(store.tombstones().map { $0.Id })

        var actions: [String] = []

        for (path, remote) in remoteFiles {
            if tombstoned.contains(ownerId(of: path)) { continue }
            guard let local = localFiles[path] else {
                actions.append("download:\(path)")
                continue
            }
            if local.md5 == remote.md5 { continue }

            let remoteDate = ISO8601.date(from: remote.modifiedAt) ?? Date.distantPast
            let localDate = local.modifiedAt
            if abs(remoteDate.timeIntervalSince(localDate)) < 2 {
                report.conflicts += 1
                log("冲突（两端几乎同时改）：\(path)，保留本机并覆盖远端")
                actions.append("upload:\(path)")
            } else if remoteDate > localDate {
                actions.append("download:\(path)")
            } else {
                actions.append("upload:\(path)")
            }
        }

        for (path, _) in localFiles where remoteFiles[path] == nil {
            if tombstoned.contains(ownerId(of: path)) { continue }
            actions.append("upload:\(path)")
        }

        // 6. 执行传输（顺序执行，避免同一条目 meta/strokes 交错）
        for action in actions.sorted() {
            let parts = action.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            if parts[0] == "download" {
                try await download(path: parts[1])
                report.downloaded += 1
            } else {
                try await upload(path: parts[1])
                report.uploaded += 1
            }
        }

        store.loadIndex()
        log(report.summary)
        return report
    }

    // MARK: - 索引与墓碑

    private func mergeIndex(local: [LibraryItem], remote: [LibraryItem],
                            tombstones: [String: Tombstone]) -> [LibraryItem] {
        var byId: [String: LibraryItem] = [:]

        func isDead(_ item: LibraryItem) -> Bool {
            guard let tomb = tombstones[item.Id] else { return false }
            return tomb.DeletedAt > item.ModifiedAt
        }

        for item in remote where !isDead(item) { byId[item.Id] = item }
        for item in local where !isDead(item) {
            if let existing = byId[item.Id] {
                if item.ModifiedAt > existing.ModifiedAt { byId[item.Id] = item }
            } else {
                byId[item.Id] = item
            }
        }
        return byId.values.sorted {
            $0.Name.localizedStandardCompare($1.Name) == .orderedAscending
        }
    }

    private func syncTombstones(remote: [Tombstone]) async throws {
        var byId: [String: Tombstone] = [:]
        for tomb in remote { byId[tomb.Id] = tomb }
        for tomb in store.tombstones() {
            if let existing = byId[tomb.Id], existing.DeletedAt > tomb.DeletedAt { continue }
            byId[tomb.Id] = tomb
        }
        let merged = byId.values.sorted { $0.DeletedAt < $1.DeletedAt }

        for tomb in merged {
            // 条目比墓碑新说明是删除后又新建的，保留
            let stillAlive = store.item(id: tomb.Id).map { $0.ModifiedAt >= tomb.DeletedAt } ?? false
            if stillAlive { continue }

            // 本地：删文件 + 从索引移除
            if let item = store.item(id: tomb.Id) {
                for path in paths(for: tomb.Id) {
                    try? FileManager.default.removeItem(at: store.root.appendingPathComponent(path))
                }
                store.replaceItems(store.items.filter { $0.Id != tomb.Id })
                report.deleted += 1
                log("已按对端删除「\(item.Name)」")
            } else {
                // 索引里已经没有了，清掉可能残留的文件
                for path in paths(for: tomb.Id) {
                    try? FileManager.default.removeItem(at: store.root.appendingPathComponent(path))
                }
            }

            // 远端：同样删掉它的文件（不存在时服务端直接返回 ok）
            for path in paths(for: tomb.Id) {
                _ = try? await request(method: "DELETE", path: "api/file", query: ["path": path])
            }
        }

        store.saveTombstones(merged.filter { Date().timeIntervalSince($0.DeletedAt) < 60 * 60 * 24 * 60 })
        try await postJSON("api/deleted", body: store.tombstones())
    }

    private func paths(for id: String) -> [String] {
        ["books/\(id).pdf",
         "annotations/\(id).json",
         "notes/\(id)/meta.json",
         "notes/\(id)/strokes.json"]
    }

    /// books/{id}.pdf → id；notes/{id}/strokes.json → id
    private func ownerId(of path: String) -> String {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return "" }
        if parts[0] == "notes" { return parts[1] }
        return (parts[1] as NSString).deletingPathExtension
    }

    // MARK: - 本地清单

    private struct LocalFile {
        let url: URL
        let md5: String
        let modifiedAt: Date
    }

    private func localManifest() -> [String: LocalFile] {
        let fm = FileManager.default
        var result: [String: LocalFile] = [:]

        func add(_ relative: String, _ url: URL) {
            guard let attrs = try? fm.attributesOfItem(atPath: url.path),
                  let date = attrs[.modificationDate] as? Date,
                  let md5 = Self.md5(of: url) else { return }
            result[relative] = LocalFile(url: url, md5: md5, modifiedAt: date)
        }

        if let files = try? fm.contentsOfDirectory(at: store.booksDir, includingPropertiesForKeys: nil) {
            for file in files where file.pathExtension.lowercased() == "pdf" {
                add("books/\(file.lastPathComponent)", file)
            }
        }
        if let files = try? fm.contentsOfDirectory(at: store.annotationsDir, includingPropertiesForKeys: nil) {
            for file in files where file.pathExtension.lowercased() == "json" {
                add("annotations/\(file.lastPathComponent)", file)
            }
        }
        if let dirs = try? fm.contentsOfDirectory(at: store.notesDir, includingPropertiesForKeys: nil) {
            for dir in dirs {
                let meta = dir.appendingPathComponent("meta.json")
                let strokes = dir.appendingPathComponent("strokes.json")
                if fm.fileExists(atPath: meta.path) { add("notes/\(dir.lastPathComponent)/meta.json", meta) }
                if fm.fileExists(atPath: strokes.path) { add("notes/\(dir.lastPathComponent)/strokes.json", strokes) }
            }
        }
        return result
    }

    /// 分块计算 MD5，避免把几十 MB 的 PDF 整个读进内存
    private static func md5(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        var hasher = Insecure.MD5()
        while true {
            let data = (try? handle.read(upToCount: 1 << 20)) ?? Data()
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - 传输

    private func download(path: String) async throws {
        let (temp, response) = try await session.download(for: makeRequest(method: "GET", path: "api/file", query: ["path": path]))
        try validate(response, path)
        let target = store.root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
        try FileManager.default.moveItem(at: temp, to: target)
        log("↓ \(path)")
    }

    private func upload(path: String) async throws {
        let source = store.root.appendingPathComponent(path)
        guard FileManager.default.fileExists(atPath: source.path) else { return }
        let request = makeRequest(method: "POST", path: "api/file", query: ["path": path])
        let (_, response) = try await session.upload(for: request, fromFile: source)
        try validate(response, path)
        log("↑ \(path)")
    }

    // MARK: - HTTP 基础

    private func makeRequest(method: String, path: String, query: [String: String] = [:]) -> URLRequest {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue(code, forHTTPHeaderField: "X-Pair-Code")
        return request
    }

    @discardableResult
    private func request(method: String, path: String, query: [String: String] = [:],
                         body: Data? = nil) async throws -> Data {
        var req = makeRequest(method: method, path: path, query: query)
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: req)
        try validate(response, path)
        return data
    }

    private func validate(_ response: URLResponse, _ path: String) throws {
        guard let http = response as? HTTPURLResponse else { throw SyncError.badResponse(path) }
        guard (200..<300).contains(http.statusCode) else {
            throw SyncError.http(http.statusCode, path)
        }
    }

    private func getJSON<T: Decodable>(_ path: String, auth: Bool = true) async throws -> T {
        var req = URLRequest(url: baseURL.appendingPathComponent(path))
        req.httpMethod = "GET"
        if auth { req.setValue(code, forHTTPHeaderField: "X-Pair-Code") }
        let (data, response) = try await session.data(for: req)
        try validate(response, path)
        do {
            return try AppJSON.decoder.decode(T.self, from: data)
        } catch {
            throw SyncError.badResponse("\(path)：\(error)")
        }
    }

    private func postJSON<T: Encodable>(_ path: String, body: T) async throws {
        let data = try AppJSON.encoder.encode(body)
        try await request(method: "POST", path: path, body: data)
    }

    private func log(_ text: String) {
        report.logs.append(text)
        onLog?(text)
    }
}