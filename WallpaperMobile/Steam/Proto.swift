import Foundation

/// Minimal protobuf writer/reader. The Steam client protocol is protobuf-over-
/// websockets with a fixed envelope, so a few hundred lines are enough and we
/// avoid a code-generation dependency in the Xcode project.
struct ProtoWriter {
    private(set) var data = Data()

    mutating func uint(_ field: Int, _ value: UInt64) {
        data.append(Self.varint(UInt64(field) << 3))
        data.append(Self.varint(value))
    }

    mutating func int(_ field: Int, _ value: Int) {
        uint(field, UInt64(bitPattern: Int64(value)))
    }

    mutating func int(_ field: Int, _ value: Int32) {
        int(field, Int(value))
    }

    mutating func bool(_ field: Int, _ value: Bool) {
        uint(field, value ? 1 : 0)
    }

    mutating func fixed64(_ field: Int, _ value: UInt64) {
        data.append(Self.varint(UInt64(field) << 3 | 1))
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }

    mutating func fixed32(_ field: Int, _ value: UInt32) {
        data.append(Self.varint(UInt64(field) << 3 | 5))
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }

    mutating func float(_ field: Int, _ value: Float) {
        fixed32(field, value.bitPattern)
    }

    mutating func string(_ field: Int, _ value: String) {
        guard let encoded = value.data(using: .utf8) else { return }
        bytes(field, encoded)
    }

    mutating func bytes(_ field: Int, _ value: Data) {
        data.append(Self.varint(UInt64(field) << 3 | 2))
        data.append(Self.varint(UInt64(value.count)))
        data.append(value)
    }

    mutating func message(_ field: Int, _ body: Data) {
        bytes(field, body)
    }

    static func varint(_ value: UInt64) -> Data {
        var v = value
        var out = Data()
        while true {
            let byte = UInt8(v & 0x7F)
            v >>= 7
            if v == 0 {
                out.append(byte)
                return out
            }
            out.append(byte | 0x80)
        }
    }
}

enum ProtoValue {
    case varint(UInt64)
    case fixed64(UInt64)
    case fixed32(UInt32)
    case bytes(Data)

    var uintValue: UInt64? {
        switch self {
        case .varint(let v): return v
        case .fixed64(let v): return v
        case .fixed32(let v): return UInt64(v)
        case .bytes: return nil
        }
    }

    var dataValue: Data? {
        if case .bytes(let d) = self { return d }
        return nil
    }
}

struct ProtoReader {
    private var fields: [Int: [ProtoValue]] = [:]
    /// Raw bytes this message was parsed from. Needed to parse a
    /// nested message whose field number is only known at runtime.
    private(set) var raw: Data = Data()

    init(_ data: Data) {
        raw = data
        var index = data.startIndex
        let end = data.endIndex
        while index < end {
            guard let (key, next) = Self.readVarint(data, index) else { return }
            index = next
            let field = Int(key >> 3)
            let wire = Int(key & 7)
            let value: ProtoValue
            switch wire {
            case 0:
                guard let (v, next) = Self.readVarint(data, index) else { return }
                index = next
                value = .varint(v)
            case 1:
                guard index + 8 <= end else { return }
                let raw = data[index..<(index + 8)]
                var v: UInt64 = 0
                for (offset, byte) in raw.enumerated() {
                    v |= UInt64(byte) << (8 * UInt64(offset))
                }
                index += 8
                value = .fixed64(v)
            case 2:
                guard let (len, next) = Self.readVarint(data, index) else { return }
                index = next
                let count = Int(len)
                guard count >= 0, index + count <= end else { return }
                value = .bytes(data[index..<(index + count)])
                index += count
            case 5:
                guard index + 4 <= end else { return }
                let raw = data[index..<(index + 4)]
                var v: UInt32 = 0
                for (offset, byte) in raw.enumerated() {
                    v |= UInt32(byte) << (8 * UInt32(offset))
                }
                index += 4
                value = .fixed32(v)
            default:
                return
            }
            fields[field, default: []].append(value)
        }
    }

    /// One length-delimited field that decodes to printable ASCII.
    struct TextField {
        var field: Int
        var value: String
        var length: Int
    }

    /// Every length-delimited field whose payload is short, printable and
    /// whitespace-free -- i.e. something that could be a token.
    static func textFields(_ data: Data) -> [TextField] {
        var result: [TextField] = []
        var index = data.startIndex
        let end = data.endIndex
        while index < end {
            guard let (key, afterKey) = readVarint(data, index) else { break }
            index = afterKey
            let field = Int(key >> 3)
            let wire = Int(key & 7)
            switch wire {
            case 0:
                guard let (_, next) = readVarint(data, index) else { return result }
                index = next
            case 1:
                index += 8
            case 2:
                guard let (len, next) = readVarint(data, index) else { return result }
                index = next
                let count = Int(len)
                if count >= 16, index + count <= end,
                   let text = String(data: data[index..<(index + count)], encoding: .utf8),
                   text.allSatisfy({ $0.isASCII && !$0.isWhitespace }) {
                    result.append(TextField(field: field, value: text, length: count))
                }
                index += count
            case 5:
                index += 4
            default:
                return result
            }
            if index > end { break }
        }
        return result
    }

    /// Lists `field:type(length)` without decoding values. Used to find out
    /// which field carries a token when a response layout is uncertain.
    /// Contents are never printed: only lengths, so tokens stay out of logs.
    static func fieldSummary(_ data: Data) -> String {
        var parts: [String] = []
        var index = data.startIndex
        let end = data.endIndex
        while index < end, parts.count < 40 {
            guard let (key, afterKey) = readVarint(data, index) else { break }
            let field = Int(key >> 3)
            let wire = Int(key & 7)
            index = afterKey
            switch wire {
            case 0:
                guard let (value, next) = readVarint(data, index) else {
                    return parts.joined(separator: " ")
                }
                parts.append("\(field):varint(\(value))")
                index = next
            case 1:
                parts.append("\(field):fixed64")
                index += 8
            case 2:
                guard let (len, next) = readVarint(data, index) else {
                    return parts.joined(separator: " ")
                }
                let count = Int(len)
                index = next
                parts.append("\(field):bytes(\(count))")
                index += count
            case 5:
                parts.append("\(field):fixed32")
                index += 4
            default:
                return parts.joined(separator: " ")
            }
            if index > end { break }
        }
        return parts.joined(separator: " ")
    }

    /// Field-by-field dump with real names, for diagnosing protocol rejections.
    ///
    /// Varints are printed with their value, short printable strings as their
    /// text, everything else as its byte length. Fields named in `secrets` are
    /// always reduced to `(len=N)` so credentials never reach the log.
    static func annotated(_ data: Data, names: [Int: String] = [:],
                          secrets: Set<Int> = []) -> String {
        var parts: [String] = []
        var index = data.startIndex
        let end = data.endIndex
        while index < end, parts.count < 60 {
            guard let (key, afterKey) = readVarint(data, index) else { break }
            let field = Int(key >> 3)
            let wire = Int(key & 7)
            index = afterKey
            let label = names[field].map { "\(field):\($0)" } ?? "\(field)"
            switch wire {
            case 0:
                guard let (value, next) = readVarint(data, index) else {
                    return parts.joined(separator: " ")
                }
                parts.append("\(label)=\(value)")
                index = next
            case 1:
                parts.append("\(label)=fixed64")
                index += 8
            case 2:
                guard let (len, next) = readVarint(data, index) else {
                    return parts.joined(separator: " ")
                }
                let count = Int(len)
                index = next
                let isSecret = secrets.contains(field)
                var printed = false
                if !isSecret, count <= 48, index + count <= end {
                    let slice = data[index..<(index + count)]
                    if let text = String(data: slice, encoding: .utf8),
                       text.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 127 }) {
                        parts.append("\(label)=\"\(text)\"")
                        printed = true
                    }
                }
                if !printed { parts.append("\(label)(len=\(count))") }
                index += count
            case 5:
                parts.append("\(label)=fixed32")
                index += 4
            default:
                return parts.joined(separator: " ")
            }
            if index > end { break }
        }
        return parts.isEmpty ? "(空)" : parts.joined(separator: " ")
    }

    private static func readVarint(_ data: Data, _ start: Data.Index) -> (UInt64, Data.Index)? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        var index = start
        while index < data.endIndex {
            let byte = data[index]
            index = data.index(after: index)
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return (result, index) }
            shift += 7
            if shift > 63 { return nil }
        }
        return nil
    }

    func has(_ field: Int) -> Bool { fields[field] != nil }

    func uint(_ field: Int) -> UInt64? { fields[field]?.last?.uintValue }

    func int(_ field: Int) -> Int? { uint(field).map { Int(bitPattern: UInt($0)) } }

    func int32(_ field: Int) -> Int32? { uint(field).map { Int32(bitPattern: UInt32(truncatingIfNeeded: $0)) } }

    func bool(_ field: Int) -> Bool { (uint(field) ?? 0) != 0 }

    func fixed64(_ field: Int) -> UInt64? {
        guard let last = fields[field]?.last else { return nil }
        if case .fixed64(let v) = last { return v }
        return last.uintValue
    }

    func float(_ field: Int) -> Float? {
        guard let last = fields[field]?.last else { return nil }
        if case .fixed32(let raw) = last { return Float(bitPattern: raw) }
        return nil
    }

    func allUInts(_ field: Int) -> [UInt64] { fields[field]?.compactMap(\.uintValue) ?? [] }

    func data(_ field: Int) -> Data? { fields[field]?.last?.dataValue }

    func allData(_ field: Int) -> [Data] { fields[field]?.compactMap(\.dataValue) ?? [] }

    func string(_ field: Int) -> String? {
        guard let d = data(field) else { return nil }
        return String(data: d, encoding: .utf8)
    }

    func strings(_ field: Int) -> [String] {
        allData(field).compactMap { String(data: $0, encoding: .utf8) }
    }

    func message(_ field: Int) -> ProtoReader? {
        guard let d = data(field) else { return nil }
        return ProtoReader(d)
    }

    func messages(_ field: Int) -> [ProtoReader] {
        allData(field).map { ProtoReader($0) }
    }
}