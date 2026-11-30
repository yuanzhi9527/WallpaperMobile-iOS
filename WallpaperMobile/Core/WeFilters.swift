import Foundation

/// Tag taxonomies and the "unchecked means excluded" semantics of the
/// Wallpaper Engine client, ported from `core/WeFilters.java`.
enum WeFilters {
    static let types = ["Scene", "Video", "Web"]
    static let categories = ["Wallpaper", "Preset"]
    static let ratings = ["Everyone", "Questionable", "Mature"]

    static let genres = [
        "Abstract", "Animal", "Anime", "Cartoon", "CGI", "Cyberpunk", "Fantasy", "Game",
        "Girls", "Guys", "Landscape", "Medieval", "Memes", "MMD", "Music", "Nature",
        "Pixel art", "Relaxing", "Retro", "Sci-fi", "Sports", "Technology", "Television",
        "Vehicle", "Unspecified"
    ]

    static let utilities = ["Approved", "Audio responsive", "Customizable", "Multi monitor optimized"]

    struct ResolutionGroup: Identifiable, Hashable {
        var id: String { title }
        let title: String
        let values: [String]
    }

    static let resolutionGroups: [ResolutionGroup] = [
        ResolutionGroup(title: "宽屏", values: [
            "Standard Definition", "1280 x 720", "1366 x 768", "1920 x 1080", "2560 x 1440", "3840 x 2160"
        ]),
        ResolutionGroup(title: "超宽", values: [
            "Ultrawide Standard Definition", "Ultrawide 2560 x 1080", "Ultrawide 3440 x 1440"
        ]),
        ResolutionGroup(title: "双屏", values: [
            "Dual Standard Definition", "Dual 3840 x 1080", "Dual 5120 x 1440", "Dual 7680 x 2160"
        ]),
        ResolutionGroup(title: "三屏", values: [
            "Triple Standard Definition", "Triple 4096 x 768", "Triple 5760 x 1080", "Triple 7680 x 1440",
            "Triple 11520 x 2160"
        ]),
        ResolutionGroup(title: "纵向", values: [
            "Portrait Standard Definition", "Portrait 720 x 1280", "Portrait 1080 x 1920",
            "Portrait 1440 x 2560", "Portrait 2160 x 3840"
        ]),
        ResolutionGroup(title: "其他", values: ["Other resolution", "Dynamic resolution"])
    ]

    static var allResolutions: [String] { resolutionGroups.flatMap(\.values) }

    static let allGroups: [[String]] = [types, categories, ratings, allResolutions, genres, utilities]

    static func isKnownTag(_ tag: String) -> Bool {
        allGroups.contains { $0.contains(tag) }
    }

    /// Legacy aliases seen in old saved filters.
    static func migrateAlias(_ tag: String) -> String {
        switch tag {
        case "Animals": return "Animal"
        case "Sci-Fi": return "Sci-fi"
        case "720 x 1280", "1080 x 1920", "1440 x 2560", "2160 x 3840": return "Portrait \(tag)"
        default: return tag
        }
    }

    /// PC defaults: everything checked except adult/unspecified content, which
    /// the Android client excludes on first run.
    static var defaultExcluded: [String] { ["Questionable", "Mature", "Unspecified"] }

    /// A tag is "checked" (visible in results) when it is not excluded.
    static func isChecked(_ tag: String, excluded: [String]) -> Bool {
        !excluded.contains(tag)
    }

    /// Toggling a checkbox never adds `required` tags: the PC client treats
    /// unticking as "exclude" and ticking as "no constraint".
    static func toggled(_ tag: String, checked: Bool, required: inout [String], excluded: inout [String]) {
        required.removeAll { $0 == tag }
        if checked {
            excluded.removeAll { $0 == tag }
        } else if !excluded.contains(tag) {
            excluded.append(tag)
        }
    }

    /// Removes groups that ended up entirely excluded; otherwise "select
    /// nothing" would return an empty result set instead of "no constraint".
    static func wireExcluded(required: [String], excluded: [String]) -> [String] {
        var result = excluded
        for group in allGroups {
            let fullyExcluded = !group.isEmpty && group.allSatisfy { result.contains($0) }
            guard fullyExcluded else { continue }
            result.removeAll { group.contains($0) }
            if group == genres {
                result.append("Unspecified")
                result.removeAll { $0 == "Unspecified" && required.contains("Unspecified") }
            }
        }
        return result
    }

    static func selectionCount(in group: [String], required: [String], excluded: [String]) -> Int {
        guard !group.isEmpty else { return 0 }
        return group.filter { !excluded.contains($0) }.count
    }

    static func setAll(in group: [String], checked: Bool, required: inout [String], excluded: inout [String]) {
        for tag in group {
            toggled(tag, checked: checked, required: &required, excluded: &excluded)
        }
    }
}

/// Persisted filter state. Android stores a `java.util.Properties` blob; iOS
/// starts fresh with JSON, so no legacy parser is needed — but every field and
/// default matches the Android model 1:1.
struct FilterSettings: Codable, Equatable {
    var text: String = ""
    var sort: SortOption = .trendYear
    var exact: Bool = false
    var titleOnly: Bool = false
    var fromDay: String = ""
    var toDay: String = ""
    var useCustomDates: Bool = false
    var required: [String] = []
    var excluded: [String] = WeFilters.defaultExcluded

    static let `default` = FilterSettings()

    func makeQuery(page: Int) -> WorkshopQuery {
        var query = WorkshopQuery()
        query.text = text
        query.sort = sort
        query.page = page
        query.required = required
        query.excluded = WeFilters.wireExcluded(required: required, excluded: excluded)
        query.exact = exact
        query.titleOnly = titleOnly
        query.fromDay = fromDay
        query.toDay = toDay
        query.useCustomDates = useCustomDates
        return query
    }

    /// Restores the sheet state from an applied query (used when reopening the
    /// filter panel without losing the user's previous choices).
    static func from(_ query: WorkshopQuery) -> FilterSettings {
        var settings = FilterSettings()
        settings.text = query.text
        settings.sort = query.sort
        settings.exact = query.exact
        settings.titleOnly = query.titleOnly
        settings.fromDay = query.fromDay
        settings.toDay = query.toDay
        settings.useCustomDates = query.useCustomDates
        settings.required = query.required
        settings.excluded = query.excluded
        return settings
    }

    /// Drops unknown or duplicated tags, applies legacy aliases and normalises
    /// the date fields. Mirrors `WeFilters.migrate`.
    func normalized() -> FilterSettings {
        var copy = self
        copy.text = String(text.prefix(200))
        copy.required = Self.clean(required)
        copy.excluded = Self.clean(excluded)
        // A tag cannot be both required and excluded; the query validator
        // rejects that, so saved state must never carry it. Exclusion wins
        // because in this model unticking a box is the deliberate action
        // (`check()` on Android removes `required` when you exclude a tag).
        copy.required.removeAll { copy.excluded.contains($0) }
        if !DateWindows.isValidDay(copy.fromDay) { copy.fromDay = "" }
        if !DateWindows.isValidDay(copy.toDay) { copy.toDay = "" }
        return copy
    }

    private static func clean(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for tag in tags {
            let migrated = WeFilters.migrateAlias(tag.trimmingCharacters(in: .whitespaces))
            guard !migrated.isEmpty, WeFilters.isKnownTag(migrated) else { continue }
            guard !seen.contains(migrated) else { continue }
            seen.insert(migrated)
            result.append(migrated)
        }
        return result
    }
}