import Foundation

/// HTTPS transport for Steam content servers plus depot chunk decoding.
///
/// URL shapes (verbatim from `core/SteamCdn.java`):
///   manifest: /depot/<depot>/manifest/<manifest>/5[/<request code>]
///   chunk:    /depot/<depot>/chunk/<chunk id hex>[?token]
struct SteamCDN {
    enum CDNError: LocalizedError {
        case http(Int)
        case empty
        case tooLarge
        case chunkDecode(String)
        case checksum
        case manifestMismatch

        var errorDescription: String? {
            switch self {
            case .http(let code): return "Steam 内容服务器返回 HTTP \(code)"
            case .empty: return "Steam 返回空响应。"
            case .tooLarge: return "Steam 响应超出大小限制。"
            case .chunkDecode(let detail): return "资源块解码失败：\(detail)"
            case .checksum: return "资源块校验失败"
            case .manifestMismatch: return "Steam 返回的清单与请求不一致。"
            }
        }

        var needsToken: Bool {
            if case .http(let code) = self { return code == 401 || code == 403 }
            return false
        }
    }

    let session: URLSession

    init(session: URLSession = SteamCDN.makeSession()) {
        self.session = session
    }

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }

    static func url(host: String, path: String, token: String?) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.port = 443
        components.percentEncodedPath = "/" + path
        if let token, !token.isEmpty {
            components.percentEncodedQuery = token.hasPrefix("?") ? String(token.dropFirst()) : token
        }
        return components.url
    }

    static func manifestPath(depotID: UInt32, manifestID: UInt64, code: UInt64) -> String {
        var path = "depot/\(depotID)/manifest/\(manifestID)/5"
        if code != 0 { path += "/\(code)" }
        return path
    }

    static func chunkPath(depotID: UInt32, chunkID: Data) -> String {
        "depot/\(depotID)/chunk/\(Codecs.hex(chunkID))"
    }

    func fetch(url: URL, limit: Int) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("WallpaperMobile/0.5.22 (iOS)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CDNError.empty
        }
        guard (200...299).contains(http.statusCode) else {
            throw CDNError.http(http.statusCode)
        }
        guard !data.isEmpty else { throw CDNError.empty }
        guard data.count <= limit else { throw CDNError.tooLarge }
        return data
    }

    /// Downloads and decrypts a depot manifest. `key` is the depot key
    /// requested through `SteamApps.depotDecryptionKey`.
    func manifest(depotID: UInt32, manifestID: UInt64, code: UInt64,
                  server: ContentServerDirectory.Server, key: Data, token: String?) async throws -> DepotManifest {
        guard let url = Self.url(host: server.host,
                                 path: Self.manifestPath(depotID: depotID, manifestID: manifestID, code: code),
                                 token: token) else {
            throw CDNError.empty
        }
        let body = try await fetch(url: url, limit: 32 * 1024 * 1024)
        let raw = body.starts(with: [0x50, 0x4B]) ? (ZipPayload.firstEntry(body) ?? body) : body
        let manifest = try DepotManifest.parse(raw)
        guard manifest.depotID == depotID, manifest.manifestID == manifestID else {
            throw CDNError.manifestMismatch
        }
        if manifest.filenamesEncrypted {
            return try manifest.decryptFilenames(key: key)
        }
        return manifest
    }

    func chunk(depotID: UInt32, chunk: DepotManifest.Chunk, server: ContentServerDirectory.Server,
               token: String?, key: Data) async throws -> Data {
        guard chunk.compressedLength > 0, chunk.compressedLength <= 20 * 1024 * 1024,
              chunk.uncompressedLength > 0, chunk.uncompressedLength <= 16 * 1024 * 1024 else {
            throw CDNError.chunkDecode("数据块长度无效")
        }
        guard let url = Self.url(host: server.host,
                                 path: Self.chunkPath(depotID: depotID, chunkID: chunk.id),
                                 token: token) else {
            throw CDNError.empty
        }
        let encrypted = try await fetch(url: url, limit: Int(chunk.compressedLength))
        guard encrypted.count == Int(chunk.compressedLength) else {
            throw CDNError.chunkDecode("Steam 数据块长度不一致")
        }
        let plain = try DepotChunkDecoder.decode(encrypted, chunk: chunk, key: key)
        guard Codecs.adler32(plain) == chunk.checksum else { throw CDNError.checksum }
        return plain
    }
}

/// Reverses Steam's chunk envelope:
/// `AES-ECB(iv) || AES-CBC(payload)` where the payload starts with `VSZa`
/// (zstd), `VZa` (LZMA1) or `PK\x03\x04` (zip).
enum DepotChunkDecoder {
    static func decode(_ encrypted: Data, chunk: DepotManifest.Chunk, key: Data) throws -> Data {
        guard encrypted.count > 16 else {
            throw SteamCDN.CDNError.chunkDecode("数据块过短")
        }
        let ivPart = encrypted.prefix(16)
        let body = encrypted.dropFirst(16)
        guard let iv = SteamCrypto.aesECBDecrypt(Data(ivPart), key: key) else {
            throw SteamCDN.CDNError.chunkDecode("无法解密数据块 IV")
        }
        guard let plain = SteamCrypto.aesCBCDecrypt(Data(body), key: key, iv: iv) else {
            throw SteamCDN.CDNError.chunkDecode("无法解密数据块")
        }
        let expected = Int(chunk.uncompressedLength)

        if plain.starts(with: Array("VSZa".utf8)) {
            guard plain.count > 20 else { throw SteamCDN.CDNError.chunkDecode("zstd 头不完整") }
            let compressed = plain.subdata(in: 8..<(plain.count - 12))
            guard let out = Codecs.zstd(compressed, expectedSize: expected) else {
                throw SteamCDN.CDNError.chunkDecode("zstd 解压失败")
            }
            return out
        }

        if plain.starts(with: Array("VZa".utf8)) {
            guard plain.count > 17 else { throw SteamCDN.CDNError.chunkDecode("LZMA 头不完整") }
            // 7-byte header ('V','Z','a', timestamp), 5 props bytes, footer 10.
            let props = plain.subdata(in: 7..<12)
            let compressed = plain.subdata(in: 12..<(plain.count - 10))
            guard let out = Codecs.lzma(props: props, compressed, expectedSize: expected) else {
                throw SteamCDN.CDNError.chunkDecode("LZMA 解压失败")
            }
            return out
        }

        if plain.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
            guard let out = ZipPayload.firstEntry(plain), out.count == expected else {
                throw SteamCDN.CDNError.chunkDecode("ZIP 解压失败")
            }
            return out
        }

        throw SteamCDN.CDNError.chunkDecode("未知的压缩格式")
    }
}