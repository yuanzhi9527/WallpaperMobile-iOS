import Foundation

/// Decodes the small vectors in `Resources/CodecVectors` at launch. This is the
/// only way to prove on-device that the vendored zstd/LZMA decoders work
/// without downloading a real (Steam-account gated) depot chunk.
enum CodecSelfTest {
    static func run() -> String? {
        guard let payloadURL = Bundle.main.url(forResource: "vector", withExtension: "bin"),
              let lzmaURL = Bundle.main.url(forResource: "vector", withExtension: "lzma"),
              let propsURL = Bundle.main.url(forResource: "vector", withExtension: "props"),
              let zstdURL = Bundle.main.url(forResource: "vector", withExtension: "zst") else {
            return "缺少编解码自检向量（不影响正常使用）"
        }

        do {
            let expected = try Data(contentsOf: payloadURL)
            let compressed = try Data(contentsOf: lzmaURL)
            let propsText = try String(contentsOf: propsURL, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let props = Codecs.bytes(hex: propsText), props.count == 5 else {
                return "LZMA 自检：properties 解析失败"
            }
            guard let inflated = Codecs.lzma(props: props, compressed, expectedSize: expected.count),
                  inflated == expected else {
                return "LZMA 自检失败：解压结果不一致"
            }

            let frame = try Data(contentsOf: zstdURL)
            let expectedZstd = Data("WallpaperMobile zstd vector\n".utf8) +
                Data("WallpaperMobile zstd vector\n".utf8)
            guard let zstd = Codecs.zstd(frame, expectedSize: expectedZstd.count), zstd == expectedZstd else {
                return "zstd 自检失败：解压结果不一致"
            }

            let digest = Codecs.adler32(expected)
            guard digest != 0 else { return "Adler-32 自检失败" }
            return nil
        } catch {
            return "编解码自检读取失败：\(error.localizedDescription)"
        }
    }
}