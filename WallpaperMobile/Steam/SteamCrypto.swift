import CommonCrypto
import Foundation
import Security

/// Crypto primitives that Steam's protocol needs. CryptoKit has no ECB/CBC
/// modes and no RSA, so CommonCrypto and the Security framework are used
/// directly — both are available on every iOS version we support.
enum SteamCrypto {
    // MARK: Hashing

    static func sha1(_ data: Data) -> Data {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        data.withUnsafeBytes { raw in
            _ = CC_SHA1(raw.baseAddress, CC_LONG(data.count), &digest)
        }
        return Data(digest)
    }

    static func sha1Hex(_ data: Data) -> String {
        Codecs.hex(sha1(data))
    }

    static func sha1Hex(fileAt url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var context = CC_SHA1_CTX()
        CC_SHA1_Init(&context)
        while true {
            let chunk = (try? handle.read(upToCount: 1 << 20)) ?? nil
            guard let chunk, !chunk.isEmpty else { break }
            chunk.withUnsafeBytes { raw in
                _ = CC_SHA1_Update(&context, raw.baseAddress, CC_LONG(chunk.count))
            }
        }
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        CC_SHA1_Final(&digest, &context)
        return Codecs.hex(Data(digest))
    }

    // MARK: AES

    /// AES/ECB/NoPadding.
    static func aesECBDecrypt(_ data: Data, key: Data, padding: Bool = false) -> Data? {
        crypt(data, key: key, iv: nil, operation: CCOperation(kCCDecrypt),
              options: kCCOptionECBMode | (padding ? kCCOptionPKCS7Padding : 0))
    }

    /// AES/CBC/PKCS7.
    static func aesCBCDecrypt(_ data: Data, key: Data, iv: Data) -> Data? {
        crypt(data, key: key, iv: iv, operation: CCOperation(kCCDecrypt), options: kCCOptionPKCS7Padding)
    }

    private static func crypt(_ data: Data, key: Data, iv: Data?, operation: CCOperation, options: Int) -> Data? {
        guard !data.isEmpty, key.count == kCCKeySizeAES128 || key.count == kCCKeySizeAES256 else { return nil }
        let bufferSize = data.count + kCCBlockSizeAES128
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        var moved = 0

        let status: CCCryptorStatus = key.withUnsafeBytes { keyBytes in
            data.withUnsafeBytes { dataBytes in
                if let iv {
                    return iv.withUnsafeBytes { ivBytes in
                        CCCrypt(operation, CCAlgorithm(kCCAlgorithmAES), CCOptions(options),
                                keyBytes.baseAddress, key.count,
                                ivBytes.baseAddress,
                                dataBytes.baseAddress, data.count,
                                &buffer, bufferSize, &moved)
                    }
                }
                return CCCrypt(operation, CCAlgorithm(kCCAlgorithmAES), CCOptions(options),
                               keyBytes.baseAddress, key.count, nil,
                               dataBytes.baseAddress, data.count,
                               &buffer, bufferSize, &moved)
            }
        }
        guard status == kCCSuccess else { return nil }
        return Data(buffer.prefix(moved))
    }

    // MARK: RSA

    /// Encrypts with `RSA/ECB/PKCS1Padding` using a hex modulus/exponent pair,
    /// which is what `Authentication.GetPasswordRSAPublicKey` returns.
    static func rsaEncryptPKCS1(plaintext: Data, modulusHex: String, exponentHex: String) -> Data? {
        guard let modulus = Codecs.bytes(hex: modulusHex),
              let exponent = Codecs.bytes(hex: exponentHex) else { return nil }

        var body = Data()
        body.append(derInteger(modulus))
        body.append(derInteger(exponent))
        var sequence = Data([0x30])
        sequence.append(contentsOf: derLength(body.count))
        sequence.append(body)

        var error: Unmanaged<CFError>?
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic
        ]
        guard let key = SecKeyCreateWithData(sequence as CFData, attributes as CFDictionary, &error) else {
            return nil
        }
        guard let encrypted = SecKeyCreateEncryptedData(key, .rsaEncryptionPKCS1, plaintext as CFData, &error) else {
            return nil
        }
        return encrypted as Data
    }

    private static func derInteger(_ bytes: Data) -> Data {
        var value = bytes
        while value.count > 1, value.first == 0 {
            value.removeFirst()
        }
        if let first = value.first, first & 0x80 != 0 {
            value.insert(0, at: 0)
        }
        var out = Data([0x02])
        out.append(contentsOf: derLength(value.count))
        out.append(value)
        return out
    }

    private static func derLength(_ length: Int) -> [UInt8] {
        if length < 0x80 {
            return [UInt8(length)]
        }
        var value = length
        var bytes: [UInt8] = []
        while value > 0 {
            bytes.insert(UInt8(value & 0xFF), at: 0)
            value >>= 8
        }
        return [0x80 | UInt8(bytes.count)] + bytes
    }

    private static func derLengthSize(_ bytes: Data) -> Int {
        var value = bytes
        while value.count > 1, value.first == 0 { value.removeFirst() }
        if let first = value.first, first & 0x80 != 0 {
            return value.count + 1
        }
        return value.count
    }

    // MARK: Helpers

    static func base64WithoutPadding(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "=", with: "")
    }

    /// Random 32-bit login id used to obfuscate the client instance.
    static func randomLoginID() -> UInt32 {
        var value = UInt32(0)
        _ = SecRandomCopyBytes(kSecRandomDefault, 4, &value)
        return 0x5745_0000 | (value & 0xFFFF)
    }
}