import Foundation
import Security

/// On-disk layout. Everything lives under Application Support so the files are
/// private (Android's `filesDir` equivalent) and never show up in the Files app.
enum AppPaths {
    static let folderName = "WallpaperMobile"

    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let url = base.appendingPathComponent(folderName, isDirectory: true)
        ensure(url)
        return url
    }

    static var videos: URL { sub("videos") }
    static var transfers: URL { sub("transfers") }
    static var originals: URL { sub("originals") }
    static var wallpapers: URL { sub("wallpaper") }
    static var userTextures: URL { sub("user-textures") }
    static var engineAssets: URL { sub("engine-assets") }

    static var cache: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let url = base.appendingPathComponent(folderName, isDirectory: true)
        ensure(url)
        return url
    }

    static var previewMedia: URL { cacheSub("preview-media") }
    static var previews: URL { cacheSub("previews") }

    static func videoURL(id: String) -> URL { videos.appendingPathComponent("\(id).video") }
    static func partialURL(id: String) -> URL { transfers.appendingPathComponent("\(id).partial") }
    static func originalURL(id: String) -> URL { originals.appendingPathComponent("\(id).pkg") }
    static func wallpaperURL(file: String) -> URL { wallpapers.appendingPathComponent(file) }

    static func sub(_ name: String) -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        ensure(url)
        return url
    }

    static func cacheSub(_ name: String) -> URL {
        let url = cache.appendingPathComponent(name, isDirectory: true)
        ensure(url)
        return url
    }

    static func ensure(_ url: URL) {
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    static func freeSpace() -> Int64 {
        let values = try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    static func size(of url: URL) -> UInt64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return UInt64(values?.fileSize ?? 0)
    }

    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// Removes every wallpaper copy that is no longer referenced by an active
    /// or pending configuration (`WallpaperStore.cleanup`).
    static func cleanWallpapers(keeping files: Set<String>) {
        let contents = (try? FileManager.default.contentsOfDirectory(at: wallpapers, includingPropertiesForKeys: nil)) ?? []
        for url in contents where !files.contains(url.lastPathComponent) {
            guard url.lastPathComponent.range(of: "^[0-9a-f]{32}\\.video$", options: .regularExpression) != nil else { continue }
            remove(url)
        }
    }
}

/// Atomic JSON persistence for models and settings. Writes go through a
/// temporary file so a crash never truncates the library index.
enum JSONFile {
    static func read<T: Decodable>(_ type: T.Type, at url: URL) -> T? {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(T.self, from: data)
    }

    static func write<T: Encodable>(_ value: T, to url: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(value) else { return }
        AppPaths.ensure(url.deletingLastPathComponent())
        let tmp = url.appendingPathExtension("tmp")
        do {
            try data.write(to: tmp, options: .atomic)
            _ = try? FileManager.default.replaceItemAt(url, withItemAt: tmp)
        } catch {
            try? data.write(to: url, options: .atomic)
        }
    }
}

/// Small preferences that do not belong to a model.
@propertyWrapper
struct Defaulted<Value> {
    let key: String
    let defaultValue: Value
    let store: UserDefaults

    init(_ key: String, default defaultValue: Value, store: UserDefaults = .standard) {
        self.key = key
        self.defaultValue = defaultValue
        self.store = store
    }

    var wrappedValue: Value {
        get { (store.object(forKey: key) as? Value) ?? defaultValue }
        set { store.set(newValue, forKey: key) }
    }
}

enum Preferences {
    static let store = UserDefaults.standard

    static var libraryCategory: Int {
        get { store.integer(forKey: "library.category") }
        set { store.set(newValue, forKey: "library.category") }
    }

    static var playbackSpeed: Double {
        get { store.object(forKey: "player.speed") as? Double ?? 1 }
        set { store.set(newValue, forKey: "player.speed") }
    }

    static var batteryStatic: Bool {
        get { store.object(forKey: "general.batteryStatic") as? Bool ?? true }
        set { store.set(newValue, forKey: "general.batteryStatic") }
    }

    static var hasSeenIntro: Bool {
        get { store.bool(forKey: "general.seenIntro") }
        set { store.set(newValue, forKey: "general.seenIntro") }
    }

    static var lastAccountName: String {
        get { store.string(forKey: "steam.accountName") ?? "" }
        set { store.set(newValue, forKey: "steam.accountName") }
    }
}

/// Keychain-backed credential storage (the iOS replacement for Android's
/// Keystore blob). The refresh token is the only secret we keep.
enum KeychainStore {
    private static let service = "dev.workshopvideo.steam"

    static func save(_ value: String, account: String) {
        guard let data = value.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(attributes as CFDictionary, nil)
    }

    static func read(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func deleteAll() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// Stable per-install identifier used as Steam's `machine_id`, plus the
/// `machine_name` sent during logon.
enum DeviceIdentity {
    private static let machineKey = "device.machineId"

    static var machineID: Data {
        if let stored = UserDefaults.standard.data(forKey: machineKey), stored.count == 16 {
            return stored
        }
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let data = Data(bytes)
        UserDefaults.standard.set(data, forKey: machineKey)
        return data
    }

    static var machineName: String {
        #if os(iOS)
        return "WallpaperMobile / iOS"
        #else
        return "WallpaperMobile"
        #endif
    }
}