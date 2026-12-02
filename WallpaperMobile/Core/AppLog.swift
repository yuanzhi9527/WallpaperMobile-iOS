import Foundation
import UIKit

/// In-app diagnostic log.
///
/// Why this exists: the interesting failures (Keychain unavailable, Steam logon
/// rejected, socket dropped mid-download, depot chunk rejected) only reproduce on
/// a device, where `NSLog` output is invisible. This keeps a bounded in-memory
/// ring buffer *and* mirrors it to a rotating file, so the user can read or copy
/// the log after the fact.
///
/// Thread-safety: `LogSink` is lock-protected and can be called from any actor or
/// queue. The SwiftUI layer reads snapshots; it never touches the buffer directly.
enum LogLevel: String, CaseIterable {
    case debug = "调试"
    case info = "信息"
    case warn = "警告"
    case error = "错误"

    var label: String { rawValue }

    var symbol: String {
        switch self {
        case .debug: return "·"
        case .info: return "i"
        case .warn: return "!"
        case .error: return "×"
        }
    }
}

struct LogEntry: Identifiable, Hashable {
    let id: UInt64
    let date: Date
    let level: LogLevel
    let category: String
    let message: String

    var line: String {
        let formatter = LogEntry.timeFormatter
        return "\(formatter.string(from: date)) [\(level.label)] \(category): \(message)"
    }

    static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()
}

/// Lock-protected sink shared by every subsystem.
final class LogSink: @unchecked Sendable {
    static let shared = LogSink()

    private let lock = NSLock()
    private var buffer: [LogEntry] = []
    private var nextID: UInt64 = 1
    private let capacity = 3_000

    private var fileHandle: FileHandle?
    private var fileSize: UInt64 = 0
    private let fileLimit: UInt64 = 1_500_000

    private init() {}

    // MARK: Write

    func append(level: LogLevel, category: String, message: String) {
        lock.lock()
        defer { lock.unlock() }

        let entry = LogEntry(id: nextID, date: Date(), level: level,
                             category: category, message: message)
        nextID &+= 1
        buffer.append(entry)
        if buffer.count > capacity {
            buffer.removeFirst(buffer.count - capacity)
        }
        writeLocked(entry)
    }

    // MARK: Read

    func snapshot(level: LogLevel? = nil, search: String = "") -> [LogEntry] {
        lock.lock()
        defer { lock.unlock() }
        var result = buffer
        if let level {
            result = result.filter { $0.level == level }
        }
        if !search.isEmpty {
            let needle = search.lowercased()
            result = result.filter {
                $0.message.lowercased().contains(needle)
                    || $0.category.lowercased().contains(needle)
            }
        }
        return result
    }

    func text(level: LogLevel? = nil) -> String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        var header = """
        WallpaperMobile 诊断日志
        时间：\(Date())
        版本：\(short)（构建 \(build)）
        系统：\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)
        机型：\(UIDevice.current.model)
        ----------------------------------------
        """
        header += "\n"
        return header + snapshot(level: level).map(\.line).joined(separator: "\n")
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        buffer.removeAll()
        closeFileLocked()
        if let url = Self.fileURL {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: File mirror

    private static var directory: URL {
        // Documents (not Application Support) so the log is reachable from the
        // Files app and from desktop tools such as 爱思助手 / iMazing, which is
        // how a bug report gets to us in full instead of as screenshots.
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("logs", isDirectory: true)
    }

    static var fileURL: URL? {
        let url = directory.appendingPathComponent("app.log", isDirectory: false)
        return url
    }

    private func writeLocked(_ entry: LogEntry) {
        guard let url = Self.fileURL else { return }
        if fileHandle == nil {
            let manager = FileManager.default
            try? manager.createDirectory(at: Self.directory, withIntermediateDirectories: true)
            if !manager.fileExists(atPath: url.path) {
                manager.createFile(atPath: url.path, contents: nil)
            }
            fileHandle = try? FileHandle(forWritingTo: url)
            fileSize = (try? fileHandle?.seekToEnd()) ?? 0
        }
        guard let handle = fileHandle, let data = (entry.line + "\n").data(using: .utf8) else { return }
        if fileSize + UInt64(data.count) > fileLimit {
            closeFileLocked()
            try? FileManager.default.removeItem(at: url)
            fileHandle = nil
            fileSize = 0
            return writeLocked(entry)
        }
        do {
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
            fileSize += UInt64(data.count)
        } catch {
            // Logging must never throw into a caller.
        }
    }

    private func closeFileLocked() {
        try? fileHandle?.close()
        fileHandle = nil
    }
}

/// Tiny façade so call sites stay readable: `Log.info("Steam", "...")`.
enum Log {
    static func debug(_ category: String, _ message: @autoclosure () -> String) {
        LogSink.shared.append(level: .debug, category: category, message: message())
    }

    static func info(_ category: String, _ message: @autoclosure () -> String) {
        LogSink.shared.append(level: .info, category: category, message: message())
    }

    static func warn(_ category: String, _ message: @autoclosure () -> String) {
        LogSink.shared.append(level: .warn, category: category, message: message())
    }

    static func error(_ category: String, _ message: @autoclosure () -> String) {
        LogSink.shared.append(level: .error, category: category, message: message())
    }
}