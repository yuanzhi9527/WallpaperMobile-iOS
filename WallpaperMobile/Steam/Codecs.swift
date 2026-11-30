import Foundation

/// Bridges the vendored C decoders and adds the small checksums Steam relies on.
enum Codecs {
    // MARK: Compressed payloads

    static func gunzip(_ data: Data, expectedSize: Int) -> Data? {
        guard expectedSize > 0, expectedSize <= 64 * 1024 * 1024 else { return nil }
        var output = Data(count: expectedSize)
        let written: Int = output.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                guard let srcBase = src.baseAddress, let dstBase = dst.baseAddress else { return -1 }
                return Int(wm_gunzip(srcBase, data.count, dstBase, expectedSize))
            }
        }
        guard written > 0 else { return nil }
        return output.prefix(written)
    }

    static func inflateRaw(_ data: Data, expectedSize: Int) -> Data? {
        guard expectedSize > 0, expectedSize <= 64 * 1024 * 1024 else { return nil }
        var output = Data(count: expectedSize)
        let written: Int = output.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                guard let srcBase = src.baseAddress, let dstBase = dst.baseAddress else { return -1 }
                return Int(wm_inflate_raw(srcBase, data.count, dstBase, expectedSize))
            }
        }
        guard written > 0 else { return nil }
        return output.prefix(written)
    }

    static func zstd(_ data: Data, expectedSize: Int) -> Data? {
        guard expectedSize > 0, expectedSize <= 64 * 1024 * 1024 else { return nil }
        var output = Data(count: expectedSize)
        let written: Int = output.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                guard let srcBase = src.baseAddress, let dstBase = dst.baseAddress else { return -1 }
                return Int(wm_zstd_decompress(srcBase, data.count, dstBase, expectedSize))
            }
        }
        guard written > 0 else { return nil }
        return output.prefix(written)
    }

    /// Raw LZMA1 stream; `props` is the 5-byte LZMA properties block.
    static func lzma(props: Data, _ data: Data, expectedSize: Int) -> Data? {
        guard expectedSize > 0, expectedSize <= 64 * 1024 * 1024, props.count == 5 else { return nil }
        var output = Data(count: expectedSize)
        let written: Int = output.withUnsafeMutableBytes { dst in
            props.withUnsafeBytes { propsBytes in
                data.withUnsafeBytes { src in
                    guard let propsBase = propsBytes.baseAddress,
                          let srcBase = src.baseAddress,
                          let dstBase = dst.baseAddress else { return -1 }
                    return Int(wm_lzma_decompress(propsBase.assumingMemoryBound(to: UInt8.self),
                                                  srcBase, data.count, dstBase, expectedSize))
                }
            }
        }
        guard written > 0 else { return nil }
        return output.prefix(written)
    }

    // MARK: Checksums

    /// Adler-32 as used by Steam for both manifest chunks and file listings.
    static func adler32(_ data: Data) -> UInt32 {
        var a: UInt32 = 1
        var b: UInt32 = 0
        let modulus: UInt32 = 65_521
        var index = 0
        let bytes = [UInt8](data)
        while index < bytes.count {
            let block = min(5_552, bytes.count - index)
            for offset in 0..<block {
                a += UInt32(bytes[index + offset])
                b += a
            }
            a %= modulus
            b %= modulus
            index += block
        }
        return (b << 16) | a
    }

    static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    static func bytes(hex: String) -> Data? {
        var result = Data()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            result.append(byte)
            index = next
        }
        return result
    }
}