import Foundation

/// Sort choices exposed by the filter sheet. The numeric `apiValue` is the
/// `query_type` the Android client sends — note `WorkshopQuery` translates
/// 10/11/12 to 11/12/9 because the ISteamUGC and PublishedFile enums diverge
/// after 8.
enum SortOption: String, Codable, CaseIterable, Identifiable {
    case trendYear, trendMonth, trendWeek, trendDay
    case newest, topRated, mostVoted, mostSubscribed, relevance

    var id: String { rawValue }

    var apiValue: Int {
        switch self {
        case .trendYear, .trendMonth, .trendWeek, .trendDay: return 3
        case .newest: return 1
        case .topRated: return 0
        case .mostVoted: return 10
        case .mostSubscribed: return 12
        case .relevance: return 11
        }
    }

    /// Translated to the PublishedFile query enum, as in `WorkshopQuery.request`.
    var wireValue: Int {
        switch apiValue {
        case 10: return 11
        case 11: return 12
        case 12: return 9
        default: return apiValue
        }
    }

    var days: Int {
        switch self {
        case .trendMonth: return 30
        case .trendWeek: return 7
        case .trendDay: return 1
        default: return 365
        }
    }

    var title: String {
        switch self {
        case .trendYear: return "今年热门"
        case .trendMonth: return "本月热门"
        case .trendWeek: return "本周热门"
        case .trendDay: return "今日热门"
        case .newest: return "最新发布"
        case .topRated: return "评分最高"
        case .mostVoted: return "投票最多"
        case .mostSubscribed: return "订阅最多"
        case .relevance: return "与关键词最相关"
        }
    }

    /// The four shortcuts shown above the grid.
    static var quickChips: [SortOption] { [.trendYear, .trendDay, .topRated, .mostSubscribed] }

    static func fromAPI(_ value: Int) -> SortOption? {
        SortOption.allCases.first { $0.apiValue == value }
    }
}

enum QueryError: LocalizedError {
    case pageOutOfRange
    case invalidPageInput(maximum: Int)
    case textTooLong
    case invalidDays
    case invalidSort
    case tooManyTags
    case overlappingTags
    case invalidDateRange

    var errorDescription: String? {
        switch self {
        case .pageOutOfRange: return "页码超出范围。"
        case .invalidPageInput(let max): return "请输入 1–\(max) 范围内的整数页码。"
        case .textTooLong: return "搜索词过长，请精简后再试。"
        case .invalidDays: return "时间范围无效。"
        case .invalidSort: return "排序方式无效。"
        case .tooManyTags: return "筛选标签过多，请减少后再试。"
        case .overlappingTags: return "同一个标签不能同时要求包含和排除。"
        case .invalidDateRange: return "发布日期的范围无效。"
        }
    }
}

/// Platform independent query description; `SteamServices` turns it into
/// `CPublishedFile_QueryFiles_Request` bytes.
struct WorkshopQuery: Equatable {
    static let appID: UInt32 = 431_960
    static let pageSize: UInt32 = 30

    var text: String = ""
    var sort: SortOption = .trendYear
    var page: Int = 1
    var required: [String] = []
    var excluded: [String] = []
    var exact: Bool = false
    var titleOnly: Bool = false
    var fromDay: String = ""
    var toDay: String = ""
    /// When true the date window comes from `fromDay`/`toDay` instead of the
    /// sort's rolling window.
    var useCustomDates: Bool = false

    var searchText: String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if exact && !trimmed.contains("\"") {
            return "\"\(trimmed)\""
        }
        return trimmed
    }

    var days: Int { useCustomDates ? 0 : sort.days }

    /// Inclusive epoch-second window, matching the Android edge handling
    /// (`end = day(to) + 86399`).
    var createdRange: (start: Int64, end: Int64)? {
        guard useCustomDates else { return nil }
        let start = DateWindows.epochSeconds(fromDay: fromDay) ?? 0
        let end = DateWindows.epochSeconds(fromDay: toDay).map { $0 + 86_399 } ?? Int64(Date().timeIntervalSince1970)
        return (start, end)
    }

    func validate() throws {
        guard page >= 1 else { throw QueryError.pageOutOfRange }
        guard text.count <= 200 else { throw QueryError.textTooLong }
        guard (1...365).contains(days) || useCustomDates else { throw QueryError.invalidDays }
        guard [0, 1, 3, 10, 11, 12].contains(sort.apiValue) else { throw QueryError.invalidSort }
        let total = required.count + excluded.count
        guard total <= 100 else { throw QueryError.tooManyTags }
        guard Set(required).isDisjoint(with: Set(excluded)) else { throw QueryError.overlappingTags }
        guard DateWindows.isValidDay(fromDay), DateWindows.isValidDay(toDay) else {
            throw QueryError.invalidDateRange
        }
        if useCustomDates, let range = createdRange, range.start > range.end {
            throw QueryError.invalidDateRange
        }
    }

    /// Local title filter applied after the response arrives (`titleOnly`).
    func acceptsTitle(_ title: String) -> Bool {
        guard titleOnly else { return true }
        let needle = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\"", with: "")
            .lowercased()
        guard !needle.isEmpty else { return true }
        return title.lowercased().contains(needle)
    }

    var isFiltered: Bool { !required.isEmpty || !excluded.isEmpty || useCustomDates }

    /// Cache key that ignores transient state (`page` is appended by callers).
    var cacheKey: String {
        [text, sort.rawValue, required.joined(separator: ","), excluded.joined(separator: ","),
         exact ? "1" : "0", titleOnly ? "1" : "0", fromDay, toDay, useCustomDates ? "1" : "0"]
            .joined(separator: "|")
    }
}

enum WorkshopPages {
    static func count(total: UInt32) -> Int {
        guard total > 0 else { return 1 }
        return max(1, Int((Double(total) / Double(WorkshopQuery.pageSize)).rounded(.up)))
    }

    static func target(from input: String, total: UInt32) throws -> Int {
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        let pages = count(total: total)
        guard !trimmed.isEmpty, trimmed.allSatisfy({ $0.isNumber }), let value = Int(trimmed),
              value >= 1, value <= pages else {
            throw QueryError.invalidPageInput(maximum: pages)
        }
        return value
    }

    /// Direct item links: `.../filedetails/?id=123456789` or a bare 6–12 digit id.
    static func directItemID(from input: String) -> UInt64? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.count >= 6, trimmed.count <= 12, trimmed.allSatisfy({ $0.isNumber }) {
            return UInt64(trimmed)
        }
        guard let range = trimmed.range(of: #"(?:filedetails/?\?(?:[^\s]*&)?id=|^)(\d{6,12})(?:\D|$)"#,
                                       options: .regularExpression) else { return nil }
        let match = String(trimmed[range])
        let digits = match.filter(\.isNumber)
        return UInt64(digits)
    }
}