import Foundation

/// Steam depot manifest (v5): a sequence of `[u32 magic][u32 length][protobuf]`
/// sections terminated by an end-of-manifest magic. Ported from
/// JavaSteam's `DepotManifest` + DepotDownloader's well-known layout.
struct DepotManifest {
    struct File {
        var name: String
        var size: UInt64
        var flags: UInt32
        var hash: Data            // SHA-1 of the whole file (20 bytes)
        var chunks: [Chunk]
        var linkTarget: String
    }

    struct Chunk: Equatable {
        var id: Data              // 20-byte chunk id (sha)
        var checksum: UInt32      // Adler-32 of the uncompressed chunk
        var offset: UInt64
        var compressedLength: UInt32
        var uncompressedLength: UInt32
    }

    var depotID: UInt32 = 0
    var manifestID: UInt64 = 0
    var filenamesEncrypted = false
    var totalUncompressedSize: UInt64 = 0
    var files: [File] = []

    enum ManifestError: LocalizedError {
        case truncated
        case badMagic(UInt32)
        case missingSections
        case filenameDecryption

        var errorDescription: String? {
            switch self {
            case .truncated: return "Steam 返回的清单不完整。"
            case .badMagic: return "Steam 清单格式无法识别。"
            case .missingSections: return "Steam 清单缺少必要字段。"
            case .filenameDecryption: return "清单文件名解密失败。"
            }
        }
    }

    private enum Magic {
        static let payload: UInt32 = 0x71F6_17D0
        static let metadata: UInt32 = 0x1F48_12BE
        static let signature: UInt32 = 0x1B81_B817
        static let end: UInt32 = 0x32C4_15AB
    }

    static func parse(_ data: Data) throws -> DepotManifest {
        let bytes = [UInt8](data)
        var offset = 0
        var manifest = DepotManifest()
        var payload: Data?
        var metadata: Data?
        var sawSignature = false

        func readUInt32() throws -> UInt32 {
            guard offset + 4 <= bytes.count else { throw ManifestError.truncated }
            let value = UInt32(bytes[offset]) << 24 | UInt32(bytes[offset + 1]) << 16
                | UInt32(bytes[offset + 2]) << 8 | UInt32(bytes[offset + 3])
            offset += 4
            return value
        }

        while offset < bytes.count {
            let magic = try readUInt32()
            if magic == Magic.end { break }
            switch magic {
            case Magic.payload, Magic.metadata, Magic.signature:
                let length = Int(try readUInt32())
                guard length >= 0, offset + length <= bytes.count else { throw ManifestError.truncated }
                let section = Data(bytes[offset..<(offset + length)])
                offset += length
                if magic == Magic.payload { payload = section }
                if magic == Magic.metadata { metadata = section }
                if magic == Magic.signature { sawSignature = true }
            default:
                // v4 binary manifests are not produced for Wallpaper Engine
                // content any more; surface a clear error instead of guessing.
                throw ManifestError.badMagic(magic)
            }
        }

        guard let payload, let metadata, sawSignature else { throw ManifestError.missingSections }

        let meta = ProtoReader(metadata)
        manifest.depotID = UInt32(truncatingIfNeeded: meta.uint(1) ?? 0)
        manifest.manifestID = meta.uint(2) ?? 0
        manifest.filenamesEncrypted = meta.bool(4)
        manifest.totalUncompressedSize = meta.uint(5) ?? 0

        let body = ProtoReader(payload)
        var files: [File] = []
        for mapping in body.messages(1) {
            var file = File(
                name: mapping.string(1) ?? "",
                size: mapping.uint(2) ?? 0,
                flags: UInt32(truncatingIfNeeded: mapping.uint(3) ?? 0),
                hash: mapping.data(5) ?? Data(),
                chunks: [],
                linkTarget: mapping.string(7) ?? ""
            )
            file.chunks = mapping.messages(6).map { chunk in
                Chunk(id: chunk.data(1) ?? Data(),
                      checksum: UInt32(truncatingIfNeeded: chunk.uint(2) ?? 0),
                      offset: chunk.uint(3) ?? 0,
                      compressedLength: UInt32(truncatingIfNeeded: chunk.uint(5) ?? 0),
                      uncompressedLength: UInt32(truncatingIfNeeded: chunk.uint(4) ?? 0))
            }
            files.append(file)
        }
        manifest.files = files
        return manifest
    }

    /// File names are base64 of `AES-ECB(iv) || AES-CBC(name, iv)`, where the
    /// key is the depot decryption key.
    func decryptFilenames(key: Data) throws -> DepotManifest {
        guard filenamesEncrypted else { return self }
        guard key.count == 16 || key.count == 32 else { throw ManifestError.filenameDecryption }
        var copy = self
        for index in copy.files.indices {
            let file = copy.files[index]
            guard let decrypted = Self.decryptName(file.name, key: key) else {
                throw ManifestError.filenameDecryption
            }
            copy.files[index].name = decrypted
            if !file.linkTarget.isEmpty, let link = Self.decryptName(file.linkTarget, key: key) {
                copy.files[index].linkTarget = link
            }
        }
        copy.filenamesEncrypted = false
        return copy
    }

    private static func decryptName(_ encoded: String, key: Data) -> String? {
        guard let raw = Data(base64Encoded: encoded, options: []), raw.count > 16 else { return nil }
        let ivEncrypted = raw.prefix(16)
        let rest = raw.dropFirst(16)
        guard let iv = SteamCrypto.aesECBDecrypt(Data(ivEncrypted), key: key) else { return nil }
        guard let plain = SteamCrypto.aesCBCDecrypt(Data(rest), key: key, iv: iv) else { return nil }
        var bytes = [UInt8](plain)
        while bytes.last == 0 { bytes.removeLast() }
        return String(bytes: bytes, encoding: .utf8)
    }

    /// Finds a file by normalized relative path (`/` separators).
    func file(named name: String) -> File? {
        let normalized = name.replacingOccurrences(of: "\\", with: "/")
        return files.first { $0.name.replacingOccurrences(of: "\\", with: "/") == normalized }
    }

    var totalSize: UInt64 { files.reduce(0) { $0 + $1.size } }
}

/// ZIP wrapper used when Steam serves the manifest as a single-entry archive.
enum ZipPayload {
    /// Extracts the first local file entry (stored or deflated) from `data`.
    static func firstEntry(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count > 30, bytes[0] == 0x50, bytes[1] == 0x4B, bytes[2] == 0x03, bytes[3] == 0x04 else {
            return nil
        }
        func u16(_ index: Int) -> Int { Int(bytes[index]) | Int(bytes[index + 1]) << 8 }
        func u32(_ index: Int) -> Int {
            Int(bytes[index]) | Int(bytes[index + 1]) << 8 | Int(bytes[index + 2]) << 16 | Int(bytes[index + 3]) << 24
        }
        let method = u16(8)
        let compressedSize = u32(18)
        let uncompressedSize = u32(22)
        let nameLength = u16(26)
        let extraLength = u16(28)
        let start = 30 + nameLength + extraLength
        guard start <= bytes.count else { return nil }

        var size = compressedSize
        if size == 0 {
            // Streaming archives use a data descriptor; fall back to the
            // central directory's size when present.
            size = bytes.count - start - 16
        }
        guard size > 0, start + size <= bytes.count else { return nil }
        let payload = Data(bytes[start..<(start + size)])

        switch method {
        case 0:
            return payload
        case 8:
            if uncompressedSize > 0, let inflated = Codecs.inflateRaw(payload, expectedSize: uncompressedSize) {
                return inflated
            }
            // Unknown uncompressed size: grow until inflate succeeds.
            var guess = max(64 * 1024, size * 4)
            while guess <= 64 * 1024 * 1024 {
                if let inflated = Codecs.inflateRaw(payload, expectedSize: guess) {
                    return inflated
                }
                guess *= 2
            }
            return nil
        default:
            return nil
        }
    }
}