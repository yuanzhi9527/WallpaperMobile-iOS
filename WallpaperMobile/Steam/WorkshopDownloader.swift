import Foundation

/// `project.json` shipped inside every Wallpaper Engine workshop item.
struct WorkshopProject {
    var type: String = ""
    var file: String = ""
    var title: String = ""
    var preview: String = ""

    static func parse(_ data: Data) -> WorkshopProject? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var project = WorkshopProject()
        project.type = (object["type"] as? String) ?? ""
        project.file = (object["file"] as? String) ?? ""
        project.title = (object["title"] as? String) ?? ""
        project.preview = (object["preview"] as? String) ?? ""
        return project
    }
}

enum DownloadError: LocalizedError {
    case noManifest
    case unsupported(String)
    case missingProject
    case missingPayload(String)
    case notEnoughSpace
    case integrity
    case cancelled

    var errorDescription: String? {
        switch self {
        case .noManifest: return "该作品未提供 Steam 内容清单，暂不支持直接下载。"
        case .unsupported(let detail): return detail
        case .missingProject: return "作品描述引用的文件不在 Steam 清单中：project.json"
        case .missingPayload(let name): return "作品描述引用的文件不在 Steam 清单中：\(name)"
        case .notEnoughSpace: return "手机剩余空间不足，无法下载并解析壁纸资源。"
        case .integrity: return "资源完整性校验失败，临时文件已清理，请重试。"
        case .cancelled: return "下载已取消，可重试继续。"
        }
    }
}

/// Downloads one workshop item's payload straight from Steam's CDN, resuming
/// from the existing `.partial` file chunk by chunk (Adler-32 per chunk, then
/// a whole-file SHA-1 before the file may be published).
actor WorkshopDownloader {
    struct Progress {
        var done: UInt64
        var total: UInt64
        var message: String
    }

    struct Result {
        var fileURL: URL
        var size: UInt64
        var sha1: String
        var project: WorkshopProject?
        var payloadName: String
        var kind: ItemKind
    }

    static let appID: UInt32 = WorkshopQuery.appID
    static let videoLimit: UInt64 = 128 * 1024 * 1024 * 1024
    static let packageLimit: UInt64 = 2 * 1024 * 1024 * 1024

    private let session: SteamSession
    private let cdn = SteamCDN()
    private var servers: [ContentServerDirectory.Server] = []
    private var tokens: [String: String] = [:]
    private var depotKey: Data?
    private var preferredServer: Int = 0

    init(session: SteamSession) {
        self.session = session
    }

    // MARK: Public entry point

    func download(item: WorkshopItem, kind: ItemKind, destination: URL,
                  progress: @escaping (Progress) -> Void,
                  isCancelled: @escaping () -> Bool) async throws -> Result {
        // `contentHandle` is only a cache: a job restored from disk may not
        // have one, and `QueryFiles` does not always fill `hcontent_file`.
        // Always ask GetDetails first, then fail with a real explanation.
        var manifestID = item.contentHandle
        if manifestID == 0 {
            progress(Progress(done: 0, total: 0, message: "正在读取作品清单…"))
            let details = (try? await session.details(id: item.id)) ?? item
            manifestID = details.contentHandle
        }
        guard manifestID != 0 else { throw DownloadError.noManifest }

        let manifest = try await loadManifest(manifestID: manifestID,
                                              progress: progress,
                                              isCancelled: isCancelled)
        try checkCancelled(isCancelled)

        guard let projectFile = manifest.file(named: "project.json") else {
            throw DownloadError.missingProject
        }
        let projectBytes = try await fetchFileBytes(projectFile, depotID: Self.appID,
                                                    progress: progress, isCancelled: isCancelled)
        let project = WorkshopProject.parse(projectBytes)

        guard let payload = Self.pickPayload(project: project, manifest: manifest, kind: kind) else {
            let declared = project?.file ?? ""
            throw DownloadError.missingPayload(declared.isEmpty ? "scene.pkg" : declared)
        }

        let limit = (kind == .video) ? Self.videoLimit : Self.packageLimit
        guard payload.size <= limit else {
            throw DownloadError.unsupported("作品大小超出当前格式的下载限制")
        }
        guard AppPaths.freeSpace() > Int64(payload.size) + 128 * 1024 * 1024 else {
            throw DownloadError.notEnoughSpace
        }

        try await downloadFile(payload, to: destination, progress: progress, isCancelled: isCancelled)

        progress(Progress(done: payload.size, total: payload.size, message: "正在校验完整资源…"))
        let expected = Self.hex(payload.hash)
        guard let hash = SteamCrypto.sha1Hex(fileAt: destination), hash == expected else {
            AppPaths.remove(destination)
            throw DownloadError.integrity
        }

        return Result(fileURL: destination, size: payload.size, sha1: hash, project: project,
                      payloadName: payload.name,
                      kind: Self.resolveKind(project: project, payloadName: payload.name, fallback: kind))
    }

    /// The workshop `type` tag is only a hint; `project.json` and the payload
    /// extension are authoritative (Android does the same after conversion).
    static func resolveKind(project: WorkshopProject?, payloadName: String, fallback: ItemKind) -> ItemKind {
        let extensionName = (payloadName as NSString).pathExtension.lowercased()
        switch extensionName {
        case "mp4", "webm", "mov", "m4v", "avi":
            return .video
        case "gif", "webp", "apng":
            return .animated
        case "png", "jpg", "jpeg", "bmp", "tga":
            return .image
        case "pkg", "pkgs":
            return .scene
        default:
            break
        }
        switch (project?.type ?? "").lowercased() {
        case "video": return .video
        case "scene": return .scene
        case "web", "application": return fallback
        default: return fallback
        }
    }

    // MARK: Manifest

    private func loadManifest(manifestID: UInt64,
                              progress: @escaping (Progress) -> Void,
                              isCancelled: @escaping () -> Bool) async throws -> DepotManifest {
        progress(Progress(done: 0, total: 0, message: "请求作品下载权限…"))
        let key = try await session.depotDecryptionKey(depotID: Self.appID)
        depotKey = key

        progress(Progress(done: 0, total: 0, message: "请求作品清单授权…"))
        let code = try await session.manifestRequestCode(depotID: Self.appID, manifestID: manifestID)
        guard code != 0 else {
            throw DownloadError.unsupported("Steam 没有授权此作品清单。请检查购买资格和作品可见性。")
        }

        progress(Progress(done: 0, total: 0, message: "获取 Steam 内容服务器…"))
        if servers.isEmpty {
            servers = try await session.contentServers()
        }
        guard !servers.isEmpty else {
            throw DownloadError.unsupported("没有可用的 HTTPS 内容服务器，请稍后重试。")
        }

        var failures: [String] = []
        for offset in 0..<servers.count {
            try checkCancelled(isCancelled)
            let index = (preferredServer + offset) % servers.count
            let server = servers[index]
            progress(Progress(done: 0, total: 0, message: "下载作品清单（\(offset + 1)/\(servers.count)）…"))
            do {
                var manifest: DepotManifest
                do {
                    manifest = try await cdn.manifest(depotID: Self.appID, manifestID: manifestID, code: code,
                                                       server: server, key: key, token: tokens[server.host])
                } catch let error as SteamCDN.CDNError where error.needsToken {
                    tokens.removeValue(forKey: server.host)
                    let token = try? await session.cdnAuthToken(depotID: Self.appID, host: server.host)
                    if let token { tokens[server.host] = token }
                    manifest = try await cdn.manifest(depotID: Self.appID, manifestID: manifestID, code: code,
                                                       server: server, key: key, token: token)
                }
                preferredServer = index
                return manifest
            } catch {
                failures.append("\(server.host)：\((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)")
            }
        }
        throw DownloadError.unsupported("作品清单下载失败（已尝试 \(servers.count) 个节点）。\n" + failures.joined(separator: "\n"))
    }

    // MARK: Payload selection

    static func pickPayload(project: WorkshopProject?, manifest: DepotManifest, kind: ItemKind) -> DepotManifest.File? {
        let declared = project?.file ?? ""
        if !declared.isEmpty {
            if let match = manifest.file(named: declared) { return match }
            // Desktop scenes name `scene.json`, which lives inside scene.pkg.
            if declared == "scene.json", let pkg = manifest.file(named: "scene.pkg") { return pkg }
            if kind == .scene, let pkg = manifest.file(named: "scene.pkg") { return pkg }
        }
        let mediaExtensions = ["mp4", "webm", "mov", "m4v", "png", "jpg", "jpeg", "gif", "webp", "pkg", "json"]
        let candidates = manifest.files.filter { file in
            let ext = (file.name as NSString).pathExtension.lowercased()
            return file.name != "project.json" && mediaExtensions.contains(ext)
        }
        return candidates.sorted { $0.size < $1.size }.first
    }

    // MARK: File transfer

    private func fetchFileBytes(_ file: DepotManifest.File, depotID: UInt32,
                                progress: @escaping (Progress) -> Void,
                                isCancelled: @escaping () -> Bool) async throws -> Data {
        guard file.size <= 2 * 1024 * 1024 else { throw DownloadError.unsupported("project.json 超出大小限制") }
        var result = Data()
        for chunk in file.chunks.sorted(by: { $0.offset < $1.offset }) {
            try checkCancelled(isCancelled)
            let plain = try await readChunk(chunk, depotID: depotID, isCancelled: isCancelled)
            result.append(plain)
        }
        guard Data(SteamCrypto.sha1(result)) == file.hash else { throw DownloadError.integrity }
        return result
    }

    private func downloadFile(_ file: DepotManifest.File, to url: URL,
                              progress: @escaping (Progress) -> Void,
                              isCancelled: @escaping () -> Bool) async throws {
        AppPaths.ensure(url.deletingLastPathComponent())
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        guard let handle = try? FileHandle(forUpdating: url) else {
            throw DownloadError.unsupported("无法写入下载临时文件")
        }
        defer { try? handle.close() }

        let existingSize = (try? handle.seekToEnd()) ?? 0
        var done: UInt64 = 0
        let chunks = file.chunks.sorted { $0.offset < $1.offset }

        for chunk in chunks {
            try checkCancelled(isCancelled)
            let end = chunk.offset + UInt64(chunk.uncompressedLength)
            if existingSize >= end {
                if let cached = try? Self.read(file: handle, offset: chunk.offset, length: Int(chunk.uncompressedLength)),
                   Codecs.adler32(cached) == chunk.checksum {
                    done += UInt64(chunk.uncompressedLength)
                    progress(Progress(done: done, total: file.size, message: "下载资源中…"))
                    continue
                }
            }
            let plain = try await readChunk(chunk, depotID: Self.appID, isCancelled: isCancelled)
            try? handle.seek(toOffset: chunk.offset)
            try? handle.write(contentsOf: plain)
            done += UInt64(chunk.uncompressedLength)
            progress(Progress(done: min(done, file.size), total: file.size, message: "下载资源中…"))
        }

        try? handle.truncate(atOffset: file.size)
        try? handle.synchronize()
    }

    private static func read(file: FileHandle, offset: UInt64, length: Int) throws -> Data {
        try file.seek(toOffset: offset)
        return try file.read(upToCount: length) ?? Data()
    }

    private func readChunk(_ chunk: DepotManifest.Chunk, depotID: UInt32,
                           isCancelled: @escaping () -> Bool) async throws -> Data {
        guard let key = depotKey else { throw DownloadError.noManifest }
        guard !servers.isEmpty else { throw DownloadError.unsupported("没有可用的内容服务器") }
        let attempts = min(6, max(1, servers.count * 2))
        var lastError: Error = SteamCDN.CDNError.empty

        for attempt in 0..<attempts {
            try checkCancelled(isCancelled)
            let index = (preferredServer + attempt) % servers.count
            let server = servers[index]
            do {
                do {
                    let data = try await cdn.chunk(depotID: depotID, chunk: chunk, server: server,
                                                   token: tokens[server.host], key: key)
                    preferredServer = index
                    return data
                } catch let error as SteamCDN.CDNError where error.needsToken {
                    tokens.removeValue(forKey: server.host)
                    let token = try? await session.cdnAuthToken(depotID: depotID, host: server.host)
                    if let token { tokens[server.host] = token }
                    let data = try await cdn.chunk(depotID: depotID, chunk: chunk, server: server,
                                                   token: token, key: key)
                    preferredServer = index
                    return data
                }
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private func checkCancelled(_ isCancelled: () -> Bool) throws {
        if isCancelled() { throw DownloadError.cancelled }
    }

    private static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Online streaming

    /// Everything the resource loader needs to serve a byte range without
    /// downloading the whole workshop item first.
    struct StreamHandle {
        var file: DepotManifest.File
        var size: UInt64
        /// UTI of the container, e.g. `public.mpeg-4`.
        var contentType: String
    }

    private static let streamCacheLimit = 48 * 1024 * 1024

    /// Resolves the manifest and picks the playable payload file.
    func openStream(item: WorkshopItem, kind: ItemKind) async throws -> StreamHandle {
        var manifestID = item.contentHandle
        if manifestID == 0 {
            let details = (try? await session.details(id: item.id)) ?? item
            manifestID = details.contentHandle
        }
        guard manifestID != 0 else { throw DownloadError.noManifest }

        let manifest = try await loadManifest(manifestID: manifestID,
                                              progress: { _ in },
                                              isCancelled: { false })
        var project: WorkshopProject?
        if let projectFile = manifest.file(named: "project.json") {
            project = (try? await fetchFileBytes(projectFile, depotID: Self.appID,
                                                progress: { _ in }, isCancelled: { false }))
                .flatMap(WorkshopProject.parse)
        }
        guard let payload = Self.pickPayload(project: project, manifest: manifest, kind: kind) else {
            throw DownloadError.missingPayload(project?.file ?? "video")
        }
        let type = Self.contentType(for: payload.name)
        guard !type.isEmpty else {
            throw DownloadError.unsupported("这个作品的视频是 WebM 等 iOS 不支持的格式，请先下载再导出。")
        }
        return StreamHandle(file: payload, size: payload.size, contentType: type)
    }

    /// Reads `length` bytes at `offset`, pulling only the chunks that cover it.
    func streamData(_ handle: StreamHandle, offset: UInt64, length: Int) async throws -> Data {
        guard length > 0, offset < handle.size else { return Data() }
        var result = Data()
        result.reserveCapacity(length)

        for part in Self.slices(chunks: handle.file.chunks, offset: offset, length: length) {
            let plain = try await cachedChunk(part.chunk)
            guard Int(part.to) <= plain.count, part.from < part.to else {
                throw DownloadError.integrity
            }
            result.append(plain[Int(part.from)..<Int(part.to)])
        }
        return result
    }

    /// One contiguous piece of a decoded chunk that overlaps the requested range.
    struct ChunkSlice: Equatable {
        var chunk: DepotManifest.Chunk
        /// Inclusive start inside the *decoded* chunk.
        var from: UInt64
        /// Exclusive end inside the *decoded* chunk.
        var to: UInt64
    }

    /// Maps a file byte range onto the chunks that cover it.
    ///
    /// Pure function (no I/O) so the arithmetic is unit-testable: an off-by-one
    /// here shows up as a corrupted video, which is hard to debug on device.
    static func slices(chunks: [DepotManifest.Chunk], offset: UInt64, length: Int) -> [ChunkSlice] {
        guard length > 0 else { return [] }
        let end = offset + UInt64(length)
        var result: [ChunkSlice] = []
        for chunk in chunks.sorted(by: { $0.offset < $1.offset }) {
            let chunkStart = chunk.offset
            let chunkEnd = chunk.offset + UInt64(chunk.uncompressedLength)
            if chunkEnd <= offset { continue }
            if chunkStart >= end { break }
            let from = max(offset, chunkStart) - chunkStart
            let to = min(end, chunkEnd) - chunkStart
            if from < to {
                result.append(ChunkSlice(chunk: chunk, from: from, to: to))
            }
        }
        return result
    }

    private func cachedChunk(_ chunk: DepotManifest.Chunk) async throws -> Data {
        if let hit = streamChunks[chunk.id] { return hit }
        let data = try await readChunk(chunk, depotID: Self.appID, isCancelled: { false })
        if streamCacheBytes + data.count <= Self.streamCacheLimit {
            streamChunks[chunk.id] = data
            streamCacheBytes += data.count
        }
        return data
    }

    /// UTI of the container for the given file name.
    /// "" means the system player cannot demux it (WebM/AVI).
    static func contentType(for name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "mp4", "m4v": return "public.mpeg-4"
        case "mov": return "com.apple.quicktime-movie"
        default: return ""
        }
    }

    private var streamChunks: [Data: Data] = [:]
    private var streamCacheBytes = 0
}