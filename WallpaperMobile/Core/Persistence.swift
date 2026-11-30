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

/// Credential storage for the Steam refresh token.
///
/// The Keychain is the intended home, but re-signed (Sideloadly / free Apple ID)
/// builds frequently lack `keychain-access-groups`, so `SecItemAdd` returns
/// `errSecMissingEntitlement` and the token silently disappears on relaunch —
/// which is exactly "退出重进后登录状态消失". We therefore:
///
///   * key the item on a **fixed** account ("refreshToken") instead of the Steam
///     account name, so a missing/renamed account can never orphan the token,
///   * check every `OSStatus` and log it,
///   * fall back to a file in Application Support protected with
///     `NSFileProtectionCompleteUntilFirstUserAuthentication` when the Keychain
///     is unusable.
enum KeychainStore {
    private static let service = "dev.workshopvideo.steam"
    /// Steam account names change/rename; the token must not be keyed on it.
    private static let itemKey = "refreshToken"

    private static var fallbackURL: URL {
        AppPaths.root.appendingPathComponent("credentials.token", isDirectory: false)
    }

    private static var lastStatus: OSStatus = errSecSuccess
    /// Exposed so Settings can explain why "记住登录" does not stick.
    static var lastErrorDescription: String {
        guard lastStatus != errSecSuccess else { return "" }
        if let message = SecCopyErrorMessageString(lastStatus, nil) as String? {
            return "钥匙串不可用（\(lastStatus)：\(message)），已改用受保护文件保存。"
        }
        return "钥匙串不可用（\(lastStatus)），已改用受保护文件保存。"
    }

    static func save(_ value: String, account: String) {
        guard let data = value.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: itemKey
        ]
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        // A non-synchronising item keeps working when iCloud Keychain is off.
        attributes[kSecAttrSynchronizable as String] = false
        let status = SecItemAdd(attributes as CFDictionary, nil)
        lastStatus = status
        if status == errSecSuccess {
            try? FileManager.default.removeItem(at: fallbackURL)
            NSLog("[WallpaperMobile] token stored in keychain for %@", account)
            return
        }
        NSLog("[WallpaperMobile] keychain save failed (%d), using file fallback", status)
        writeFallback(data)
    }

    static func read(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: itemKey,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        lastStatus = status == errSecItemNotFound ? errSecSuccess : status
        if status == errSecSuccess, let data = item as? Data,
           let token = String(data: data, encoding: .utf8), !token.isEmpty {
            return token
        }
        if let data = try? Data(contentsOf: fallbackURL),
           let token = String(data: data, encoding: .utf8), !token.isEmpty {
            NSLog("[WallpaperMobile] token restored from file fallback (%@)", account)
            return token
        }
        return nil
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: itemKey
        ]
        SecItemDelete(query as CFDictionary)
        try? FileManager.default.removeItem(at: fallbackURL)
    }

    static func deleteAll() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        SecItemDelete(query as CFDictionary)
        try? FileManager.default.removeItem(at: fallbackURL)
    }

    /// True when the token would survive a relaunch.
    static var hasStoredToken: Bool {
        read(account: Preferences.lastAccountName) != nil
    }

    private static func writeFallback(_ data: Data) {
        let url = fallbackURL
        AppPaths.ensure(url.deletingLastPathComponent())
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var resource = URLResourceValues()
            resource.isExcludedFromBackup = true
            var mutable = url
            try? mutable.setResourceValues(resource)
        } catch {
            NSLog("[WallpaperMobile] token file fallback failed: %@", error.localizedDescription)
        }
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