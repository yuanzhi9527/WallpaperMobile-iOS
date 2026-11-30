import Foundation

// MARK: - Workshop taxonomy

/// `WallpaperContent.Kind` — how the downloaded payload behaves on device.
enum ItemKind: String, Codable, CaseIterable {
    case video
    case image
    case scene
    case animated

    var isSceneLike: Bool { self == .scene || self == .animated || self == .image }

    var badge: String? {
        switch self {
        case .scene: return "分层场景"
        case .animated: return "动画图片"
        case .image: return "图片"
        case .video: return nil
        }
    }
}

/// The four `filetype` tags the workshop serves for this app id.
enum WorkshopType: String, Codable, CaseIterable {
    case video = "Video"
    case scene = "Scene"
    case web = "Web"
    case application = "Application"

    /// Android hides `Application` from the type filter but still counts it.
    static var selectable: [WorkshopType] { [.scene, .video, .web] }
}

/// A workshop item as returned by `PublishedFile.QueryFiles` /
/// `GetDetails`. Field names follow the protobuf so the mapping stays obvious.
struct WorkshopItem: Identifiable, Codable, Hashable {
    var id: UInt64
    var title: String = ""
    var previewURL: String = ""
    var descriptionText: String = ""
    var shortDescription: String = ""
    var tags: [String] = []
    var score: Double = 0
    var votesUp: Int = 0
    var votesDown: Int = 0
    var fileSize: UInt64 = 0
    var timeCreated: Date?
    var timeUpdated: Date?
    var creator: UInt64 = 0
    var type: String = ""
    var kind: ItemKind?
    var fileURL: String = ""
    var contentHandle: UInt64 = 0
    var banned: Bool = false
    var visibility: Int = 0
    var subscriptions: Int = 0
    var views: Int = 0

    var workshopType: WorkshopType? { WorkshopType(rawValue: type) }

    /// `Web` and `Application` need runtimes iOS does not ship, exactly like
    /// the Android build refuses them.
    var isSupported: Bool {
        guard let workshopType else { return true }
        return workshopType == .video || workshopType == .scene
    }

    var unsupportedReason: String? {
        isSupported ? nil : "这个作品需要网页或应用运行环境，手机暂不支持。"
    }

    var ratingText: String {
        votesUp + votesDown < 10 ? "★ -" : String(format: "★ %.1f", score)
    }

    var voteCount: Int { votesUp + votesDown }

    var displaySize: String { Formatting.bytes(fileSize) }

    var createdText: String {
        guard let timeCreated else { return "" }
        return Formatting.date(timeCreated)
    }

    /// Tag-derived kind when the API does not give us a `filetype` hint.
    var inferredKind: ItemKind {
        if let kind { return kind }
        if tags.contains("Video") { return .video }
        if tags.contains("Scene") { return .scene }
        return .video
    }
}

// MARK: - Favourites

struct FavoriteItem: Codable, Identifiable, Hashable {
    var id: UInt64 { itemId }
    var itemId: UInt64
    var title: String = ""
    var previewURL: String = ""
    var descriptionText: String = ""
    var video: Bool = false
    var type: String = ""
    var size: UInt64 = 0
    var created: Date?
    var score: Double = 0
    var votesUp: Int = 0
    var votesDown: Int = 0
    var favoritedAt: Date = Date()

    enum CodingKeys: String, CodingKey {
        case itemId, title, previewUrl, descriptionText, video, type, size, created, score, votesUp, votesDown, favoriteAt
    }

    init(item: WorkshopItem, now: Date = Date()) {
        itemId = item.id
        title = item.title
        previewURL = item.previewURL
        descriptionText = item.shortDescription.isEmpty ? item.descriptionText : item.shortDescription
        video = item.inferredKind == .video
        type = item.type
        size = item.fileSize
        created = item.timeCreated
        score = item.score
        votesUp = item.votesUp
        votesDown = item.votesDown
        favoritedAt = now
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        itemId = (try? c.decode(UInt64.self, forKey: .itemId)) ?? 0
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        previewURL = (try? c.decodeIfPresent(String.self, forKey: .previewUrl)) ?? ""
        descriptionText = (try? c.decodeIfPresent(String.self, forKey: .descriptionText)) ?? ""
        video = (try? c.decodeIfPresent(Bool.self, forKey: .video)) ?? false
        type = (try? c.decodeIfPresent(String.self, forKey: .type)) ?? ""
        size = (try? c.decodeIfPresent(UInt64.self, forKey: .size)) ?? 0
        created = (try? c.decodeIfPresent(Date.self, forKey: .created)) ?? nil
        score = (try? c.decodeIfPresent(Double.self, forKey: .score)) ?? 0
        votesUp = (try? c.decodeIfPresent(Int.self, forKey: .votesUp)) ?? 0
        votesDown = (try? c.decodeIfPresent(Int.self, forKey: .votesDown)) ?? 0
        favoritedAt = (try? c.decodeIfPresent(Date.self, forKey: .favoriteAt)) ?? Date()
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(itemId, forKey: .itemId)
        try c.encode(contentHandle, forKey: .contentHandle)
        try c.encode(title, forKey: .title)
        try c.encode(previewURL, forKey: .previewUrl)
        try c.encode(descriptionText, forKey: .descriptionText)
        try c.encode(video, forKey: .video)
        try c.encode(type, forKey: .type)
        try c.encode(size, forKey: .size)
        try c.encodeIfPresent(created, forKey: .created)
        try c.encode(score, forKey: .score)
        try c.encode(votesUp, forKey: .votesUp)
        try c.encode(votesDown, forKey: .votesDown)
        try c.encode(favoritedAt, forKey: .favoriteAt)
    }
}

// MARK: - Download jobs / library entries

/// One record is both a download task and a library entry, mirroring the
/// Android `jobs[]` model. `id` keys the file on disk, `itemId` keys Steam.
enum DownloadState: String, Codable {
    case queued, preparing, downloading, saving, saved
    case paused, error, pausing, canceling

    var isTerminal: Bool { self == .saved }
    var isRunning: Bool { self == .preparing || self == .downloading || self == .saving || self == .pausing || self == .canceling }
    var isStoppable: Bool { isRunning || self == .queued }
}

struct SavedItem: Codable, Identifiable, Hashable {
    var id: String
    var itemId: UInt64 = 0
    /// Steam manifest id (`hcontent_file`). Needed to resume a
    /// download after a restart without another details round-trip.
    var contentHandle: UInt64 = 0
    var title: String = ""
    var previewURL: String = ""
    var state: DownloadState = .queued
    var createdAt: Date = Date()
    var savedAt: Date?
    var type: String = ""
    var kind: ItemKind = .video
    var size: UInt64 = 0
    var done: UInt64 = 0
    var total: UInt64 = 0
    var sha1: String = ""
    var fileName: String = ""
    var message: String = ""
    var error: String = ""
    var compatible: Bool = true
    var compatibilityReason: String = ""
    var adapted: Bool = false
    var adaptationReport: String = ""
    var converter: Int = 0
    var effects: EffectOptions = .default
    var playbackPosition: Double = 0
    var cancelRequested: Bool = false
    var discardRequested: Bool = false
    var wallpaperFit: Bool = false

    var progress: Double {
        guard total > 0 else { return 0 }
        return min(1, Double(done) / Double(total))
    }

    var isVideo: Bool { kind == .video }

    var displayState: String {
        switch state {
        case .queued: return "等待下载…"
        case .preparing: return "正在准备…"
        case .downloading:
            if total > 0 {
                return "\(Formatting.bytes(done)) / \(Formatting.bytes(total)) · \(Int(progress * 100))%"
            }
            return "正在下载…"
        case .saving: return "正在保存…"
        case .saved: return "已保存"
        case .paused: return "已暂停"
        case .error: return "下载失败"
        case .pausing: return "正在暂停…"
        case .canceling: return "正在取消…"
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, itemId, contentHandle, title, previewUrl, state, createdAt, savedAt, type, kind, size, done, total,
             sha1, fileName, message, error, compatible, compatibilityReason, adapted, adaptationReport,
             converter, effects, playbackPosition, cancelRequested, discardRequested, wallpaperFit
    }

    init(id: String, itemId: UInt64, title: String, previewURL: String, kind: ItemKind, type: String) {
        self.id = id
        self.itemId = itemId
        self.title = title
        self.previewURL = previewURL
        self.kind = kind
        self.type = type
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        itemId = (try? c.decodeIfPresent(UInt64.self, forKey: .itemId)) ?? 0
        contentHandle = (try? c.decodeIfPresent(UInt64.self, forKey: .contentHandle)) ?? 0
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        previewURL = (try? c.decodeIfPresent(String.self, forKey: .previewUrl)) ?? ""
        state = (try? c.decodeIfPresent(DownloadState.self, forKey: .state)) ?? .paused
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? Date()
        savedAt = (try? c.decodeIfPresent(Date.self, forKey: .savedAt)) ?? nil
        type = (try? c.decodeIfPresent(String.self, forKey: .type)) ?? ""
        kind = (try? c.decodeIfPresent(ItemKind.self, forKey: .kind)) ?? .video
        size = (try? c.decodeIfPresent(UInt64.self, forKey: .size)) ?? 0
        done = (try? c.decodeIfPresent(UInt64.self, forKey: .done)) ?? 0
        total = (try? c.decodeIfPresent(UInt64.self, forKey: .total)) ?? 0
        sha1 = (try? c.decodeIfPresent(String.self, forKey: .sha1)) ?? ""
        fileName = (try? c.decodeIfPresent(String.self, forKey: .fileName)) ?? ""
        message = (try? c.decodeIfPresent(String.self, forKey: .message)) ?? ""
        error = (try? c.decodeIfPresent(String.self, forKey: .error)) ?? ""
        compatible = (try? c.decodeIfPresent(Bool.self, forKey: .compatible)) ?? true
        compatibilityReason = (try? c.decodeIfPresent(String.self, forKey: .compatibilityReason)) ?? ""
        adapted = (try? c.decodeIfPresent(Bool.self, forKey: .adapted)) ?? false
        adaptationReport = (try? c.decodeIfPresent(String.self, forKey: .adaptationReport)) ?? ""
        converter = (try? c.decodeIfPresent(Int.self, forKey: .converter)) ?? 0
        effects = (try? c.decodeIfPresent(EffectOptions.self, forKey: .effects)) ?? .default
        playbackPosition = (try? c.decodeIfPresent(Double.self, forKey: .playbackPosition)) ?? 0
        cancelRequested = (try? c.decodeIfPresent(Bool.self, forKey: .cancelRequested)) ?? false
        discardRequested = (try? c.decodeIfPresent(Bool.self, forKey: .discardRequested)) ?? false
        wallpaperFit = (try? c.decodeIfPresent(Bool.self, forKey: .wallpaperFit)) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(itemId, forKey: .itemId)
        try c.encode(contentHandle, forKey: .contentHandle)
        try c.encode(title, forKey: .title)
        try c.encode(previewURL, forKey: .previewUrl)
        try c.encode(state, forKey: .state)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encodeIfPresent(savedAt, forKey: .savedAt)
        try c.encode(type, forKey: .type)
        try c.encode(kind, forKey: .kind)
        try c.encode(size, forKey: .size)
        try c.encode(done, forKey: .done)
        try c.encode(total, forKey: .total)
        try c.encode(sha1, forKey: .sha1)
        try c.encode(fileName, forKey: .fileName)
        try c.encode(message, forKey: .message)
        try c.encode(error, forKey: .error)
        try c.encode(compatible, forKey: .compatible)
        try c.encode(compatibilityReason, forKey: .compatibilityReason)
        try c.encode(adapted, forKey: .adapted)
        try c.encode(adaptationReport, forKey: .adaptationReport)
        try c.encode(converter, forKey: .converter)
        try c.encode(effects, forKey: .effects)
        try c.encode(playbackPosition, forKey: .playbackPosition)
        try c.encode(cancelRequested, forKey: .cancelRequested)
        try c.encode(discardRequested, forKey: .discardRequested)
        try c.encode(wallpaperFit, forKey: .wallpaperFit)
    }
}

// MARK: - Wallpaper presentation

enum WallpaperMotion: String, Codable, CaseIterable {
    case disabled, device, scroll

    var title: String {
        switch self {
        case .disabled: return "关闭"
        case .device: return "设备倾斜"
        case .scroll: return "桌面滚动"
        }
    }
}

enum WallpaperAlignment: String, Codable, CaseIterable {
    case cover, fill, free

    var title: String {
        switch self {
        case .cover: return "铺满屏幕"
        case .fill: return "完整显示"
        case .free: return "自由"
        }
    }
}

enum ComparisonMode: String, Codable, CaseIterable {
    case none, lessThan, equal, greaterThan

    var title: String {
        switch self {
        case .none: return "较少"
        case .lessThan: return "较少"
        case .equal: return "等于"
        case .greaterThan: return "较多"
        }
    }

    /// Only `equal` / `greaterThan` / `lessThan` participate in filtering.
    var isEmpty: Bool { self == .none }
}

// MARK: - Coding helpers

/// Keyed container that accepts arbitrary string keys, used by the tolerant
/// decoders so that records written by older builds never fail to load.
struct AnyCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }

    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

extension KeyedDecodingContainer where K == AnyCodingKey {
    func string(_ key: String, _ fallback: String = "") -> String {
        (try? decodeIfPresent(String.self, forKey: AnyCodingKey(key))) ?? fallback
    }

    func bool(_ key: String, _ fallback: Bool = false) -> Bool {
        (try? decodeIfPresent(Bool.self, forKey: AnyCodingKey(key))) ?? fallback
    }

    func int(_ key: String, _ fallback: Int = 0) -> Int {
        (try? decodeIfPresent(Int.self, forKey: AnyCodingKey(key))) ?? fallback
    }

    func double(_ key: String, _ fallback: Double = 0) -> Double {
        if let v = try? decodeIfPresent(Double.self, forKey: AnyCodingKey(key)) { return v }
        if let v = try? decodeIfPresent(Int.self, forKey: AnyCodingKey(key)) { return Double(v) }
        return fallback
    }

    func date(_ key: String) -> Date? {
        (try? decodeIfPresent(Date.self, forKey: AnyCodingKey(key))) ?? nil
    }

    func strings(_ key: String) -> [String] {
        (try? decodeIfPresent([String].self, forKey: AnyCodingKey(key))) ?? []
    }
}

extension KeyedEncodingContainer where K == AnyCodingKey {
    mutating func put(_ value: String, _ key: String) {
        try? encode(value, forKey: AnyCodingKey(key))
    }

    mutating func put(_ value: Bool, _ key: String) {
        try? encode(value, forKey: AnyCodingKey(key))
    }

    mutating func put(_ value: Int, _ key: String) {
        try? encode(value, forKey: AnyCodingKey(key))
    }

    mutating func put(_ value: Double, _ key: String) {
        try? encode(value, forKey: AnyCodingKey(key))
    }

    mutating func put(_ value: Date?, _ key: String) {
        if let value { try? encode(value, forKey: AnyCodingKey(key)) }
    }
}